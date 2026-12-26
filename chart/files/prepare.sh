#!/usr/bin/env bash
# ============================================================================
# prepare.sh - init container: the rank's derived inputs, on its own node
# ============================================================================
# Ported from upstream scripts/prepare.sh steps 3-5 and scripts/generate_assets.sh.
# It runs in the serving image and needs no network: scripts/prepare-model.sh has
# already put checkpoint/, engram-src/ and ref/ under the root mounted at /models.
# Upstream prepares both ranks on the head Spark and rsyncs rank 1's share to the
# worker; here each node's init container writes its own. Every step skips work
# already done, so a restart costs seconds (plus the AOT enumeration).
#
#   /model    = checkpoint/                the EXL3 mul1 checkpoint (read-only; checkpoint-derisked/
#                                          for model.variant derisked)
#   /engram   = data/engram-r<rank>/        engram-l{1,14}-r<rank>of2.bin (tf-dsv41-engram-pack, ~94 GiB)
#   /assets   = data/assets-ctx<CONTEXT>/   engram-token-map.bin (tf-dsv41-token-map),
#                                          rope.bin (CONTEXT + 2048 rows), sigs.json,
#                                          needs-r{0,1}.json and aot/ (sm_121 Triton cubins,
#                                          enumerated by tf-dsv41-assets aot-needs under the
#                                          pod's engine environment, compiled on the GPU)
#   /ref, /tools = ref/tensorfold, ref/tools   the build-only reference trees (read-only)
#   <state>/prepared, sessions, cache      created for the engine (data/, or data/derisked/)
#
# Env (set by the chart): the engine's variables (dsv41_engine_env, as on the ranks),
#   TENSORFOLD_NODE_RANK, TENSORFOLD_ROOT (default /models), TENSORFOLD_ENGRAM_SUB,
#   TENSORFOLD_CONTEXT, TENSORFOLD_MIN_FREE_GIB (disk floor before packing Engram),
#   TENSORFOLD_CHECKPOINT_SUB, TENSORFOLD_STATE_SUB (model.variant's folders).
set -euo pipefail

RANK="${TENSORFOLD_NODE_RANK:?TENSORFOLD_NODE_RANK must be set}"
ROOT="${TENSORFOLD_ROOT:-/models}"
ENGRAM_SUB="${TENSORFOLD_ENGRAM_SUB:-data/engram-r${RANK}}"
CONTEXT="${TENSORFOLD_CONTEXT:?TENSORFOLD_CONTEXT must be set}"
MIN_FREE_GIB="${TENSORFOLD_MIN_FREE_GIB:-110}"
CKPT_SUB="${TENSORFOLD_CHECKPOINT_SUB:-checkpoint}"   # checkpoint-derisked for model.variant derisked
STATE_SUB="${TENSORFOLD_STATE_SUB:-data}"            # the variant's engine state (prepared, sessions, cache)

ESRC="${ROOT}/engram-src"
EOUT="${ROOT}/${ENGRAM_SUB}"
A=/assets
# upstream config.sh: ENGRAM_SHARDS and ENGRAM_SHARD_SIZE (deepseek-ai/DeepSeek-V4.1-Flash-1214)
declare -A SHARD_SIZE=([model-00047-of-00048.safetensors]=101535150936 [model-00048-of-00048.safetensors]=101537926640)

log() { echo "[prepare rank=${RANK}] $(date -u +%T) $*"; }
die() { log "FATAL: $*"; exit 1; }

[[ "${RANK}" == 0 || "${RANK}" == 1 ]] || die "TENSORFOLD_NODE_RANK is 0 or 1, not ${RANK}"
[[ "${CONTEXT}" =~ ^[1-9][0-9]*$ ]] || die "TENSORFOLD_CONTEXT is a positive integer, not ${CONTEXT}"
mkdir -p "${ROOT}/${STATE_SUB}/prepared" "${ROOT}/${STATE_SUB}/sessions" "${ROOT}/${STATE_SUB}/cache/calib" "${ROOT}/${STATE_SUB}/cache/file-digests" "${A}/aot"

# ── 1. the checkpoint (upstream prepare.sh step 3: an EXL3 mul1 checkpoint) ──
PREPARED_ONLY="${TF_DSV41_PREPARED_ONLY:-0}"
PREPARED_KEY="${TF_DSV41_PREPARED_KEY:-}"
[[ "${PREPARED_ONLY}" =~ ^[01]$ ]] || die "TF_DSV41_PREPARED_ONLY must be 0 or 1, not ${PREPARED_ONLY}"
[[ -z "${PREPARED_KEY}" || "${PREPARED_KEY}" =~ ^[0-9a-fA-F]{64}$ ]] || die "TF_DSV41_PREPARED_KEY must be a 64-character hex digest, not ${PREPARED_KEY}"
if [[ "${PREPARED_ONLY}" == 1 ]]; then
  for f in config.json tokenizer.json; do
    [[ -s "/model/${f}" ]] || die "${CKPT_SUB}/ is missing ${f} (needed by the HTTP frontend even with PREPARED_ONLY=1)"
  done
else
  for f in config.json tokenizer.json model.safetensors.index.json; do
    [[ -s "/model/${f}" ]] || die "${CKPT_SUB}/ is missing ${f} (run scripts/prepare-model.sh$([[ "${CKPT_SUB}" == checkpoint ]] || echo " --variant derisked") for this node)"
  done
fi
[[ -f "${ROOT}/${CKPT_SUB}.ref" ]] && log "checkpoint: $(cat "${ROOT}/${CKPT_SUB}.ref") (${CKPT_SUB}/)"
python3 -I -c '
import json, sys
q = json.load(open(sys.argv[1])).get("quantization_config") or {}
assert q.get("quant_method") == "exl3", "expected exl3, got %s" % q.get("quant_method")
assert q.get("codebook") == "mul1", "expected the mul1 codebook, got %s" % q.get("codebook")
print("[prepare] EXL3 mul1 checkpoint (version=%s, avg_bits=%s)" % (q.get("version"), q.get("avg_bits")))
' /model/config.json || die "the checkpoint at /model is not EXL3 mul1"

# ── 2. this rank's packed Engram tables (upstream prepare.sh step 4) ──
want_src="$(cat "${ROOT}/engram.ref" 2>/dev/null || echo unknown)"
if [[ -s "${EOUT}/engram-l1-r${RANK}of2.bin" && -s "${EOUT}/engram-l14-r${RANK}of2.bin" &&
      "$(cat "${EOUT}/.source" 2>/dev/null)" == "${want_src}" ]]; then
  log "packed Engram tables ready: ${ENGRAM_SUB} (${want_src})"
else
  for f in config.json model.safetensors.index.json "${!SHARD_SIZE[@]}"; do
    [[ -s "${ESRC}/${f}" ]] || die "Engram's ${f} is missing from ${ESRC} (run scripts/prepare-model.sh)"
  done
  for f in "${!SHARD_SIZE[@]}"; do
    size=$(stat -L -c %s "${ESRC}/${f}")
    [[ "${size}" == "${SHARD_SIZE[${f}]}" ]] || die "${ESRC}/${f} is ${size} bytes, not ${SHARD_SIZE[${f}]}: remove it and re-run scripts/prepare-model.sh"
  done
  rm -rf "${EOUT}.new" && mkdir -p "${EOUT}.new"
  free=$(df -B1 --output=avail "${EOUT}.new" | tail -1)
  (( free > MIN_FREE_GIB * 1024 ** 3 )) ||
    die "$(( free / 1024 ** 3 )) GiB free for the packed Engram tables; they need ~94 GiB (floor ${MIN_FREE_GIB} GiB)"
  log "packing rank ${RANK}'s Engram tables from ${want_src} (~94 GiB)"
  tf-dsv41-engram-pack pack "${ESRC}" "${EOUT}.new" --rank "${RANK}" --world 2 || die "tf-dsv41-engram-pack failed; restart the pod to retry"
  for l in 1 14; do [[ -s "${EOUT}.new/engram-l${l}-r${RANK}of2.bin" ]] || die "tf-dsv41-engram-pack wrote no engram-l${l}-r${RANK}of2.bin"; done
  printf '%s\n' "${want_src}" >"${EOUT}.new/.source"
  # the old directory may be the serving container's mount point: replace its contents, keep the directory
  mkdir -p "${EOUT}"
  find "${EOUT}" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  mv "${EOUT}.new"/* "${EOUT}.new"/.source "${EOUT}/"
  rmdir "${EOUT}.new"
  log "packed Engram tables written: ${ENGRAM_SUB}"
fi

# ── 3. runtime assets (upstream scripts/generate_assets.sh) ──
[[ -f /ref/src/tensorfold/families/deepseek_v41/cuda/rope.py ]] ||
  die "no reference tree at ref/tensorfold (run scripts/prepare-model.sh)"
[[ -f /tools/triton_fill.py && -f /tools/dsv41_rope_tables.py && -f /tools/dsv41_triton_options.json ]] ||
  die "no Triton AOT tools at ref/tools (run scripts/prepare-model.sh)"
export TRITON_CACHE_DIR=/tmp/triton-cache

if [[ ! -s "${A}/engram-token-map.bin" ]]; then
  log "engram-token-map.bin from the checkpoint's tokenizer"
  tf-dsv41-token-map --tokenizer /model/tokenizer.json --config /model/config.json --output "${A}/engram-token-map.bin.part" ||
    die "tf-dsv41-token-map failed"
  mv -f "${A}/engram-token-map.bin.part" "${A}/engram-token-map.bin"
fi

rows=$(( CONTEXT + 2048 ))
want_rope=$(( 16 + 2 * rows * 64 * 4 ))
if [[ "$(stat -c %s "${A}/rope.bin" 2>/dev/null || echo 0)" != "${want_rope}" ]]; then
  log "rope.bin: ${rows} rows for serving.context=${CONTEXT}"
  PYTHONPATH=/ref/src python3 /tools/dsv41_rope_tables.py --config /model/config.json --rows "${rows}" --out "${A}/rope.bin.part" ||
    die "dsv41_rope_tables.py failed"
  mv -f "${A}/rope.bin.part" "${A}/rope.bin"
fi

if [[ ! -s "${A}/sigs.json" ]]; then
  log "Triton kernel signatures (sigs.json)"
  python3 /tools/triton_fill.py sigs --py /ref/src --out "${A}/sigs.json.part" || die "triton_fill.py sigs failed"
  mv -f "${A}/sigs.json.part" "${A}/sigs.json"
fi

# Both ranks' needs, as upstream (one assets folder for the pair): the same aot/ on both nodes.
# Enumerate both ranks at once: each is about one CPU core for minutes and under 100 MB.
NEEDS_PIDS=()
trap 'kill "${NEEDS_PIDS[@]}" 2>/dev/null || true' EXIT
for r in 0 1; do
  log "Triton AOT needs for rank ${r} (CONTEXT=${TF_DSV41_CONTEXT:-?}, POOL_TOKENS=${TF_DSV41_POOL_TOKENS:-?}, SLOTS=${TF_DSV41_SLOTS:-?}, DRAFTS=${TF_DSV41_DRAFTS:-?})"
  TF_TP_RANK="${r}" tf-dsv41-assets aot-needs "${A}/sigs.json" "${A}/needs-r${r}.json" &
  NEEDS_PIDS+=($!)
done
for r in 0 1; do wait "${NEEDS_PIDS[$r]}" || die "tf-dsv41-assets aot-needs failed for rank ${r}"; done
NEEDS_PIDS=()
trap - EXIT

for r in 0 1; do
  log "compiling missing sm_121 Triton AOT cubins for rank ${r}"
  python3 /tools/triton_fill.py compile --py /ref/src --needs "${A}/needs-r${r}.json" \
    --options /tools/dsv41_triton_options.json --arch 121 --have "${A}/aot" --out "${A}/aot" ||
    die "triton_fill.py compile failed for rank ${r}"
done

[[ -s "${A}/engram-token-map.bin" && -s "${A}/rope.bin" && -s "${A}/aot/aot.json" ]] || die "asset generation incomplete in ${A}"
log "assets ready: $(du -sh "${A}" | cut -f1) for serving.context=${CONTEXT}"
log "done"
