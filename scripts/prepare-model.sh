#!/usr/bin/env bash
# Host-side downloads. Run from your workstation; SSHes to each Spark and puts
# everything a rank reads from the network into <models-dir>/<name> on BOTH
# nodes (local disk: upstream keeps the checkpoint and the packed Engram tables on
# local NVMe on both Sparks, so there is no NFS mode here):
#
#   checkpoint/   Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw (EXL3 1.7.1
#                 mul1, 2.92 bpw, ~198 GiB, pinned revision): upstream's MODEL_DIR
#   checkpoint-derisked/  with --variant derisked (or both):
#                 Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw (the same
#                 quantization of Blackfrost Research's DERISKED weights, ~198 GiB,
#                 pinned revision), for the chart's model.variant: derisked
#   engram-src/   Engram's n-gram tables: shards 47 and 48 of the base model
#                 deepseek-ai/DeepSeek-V4.1-Flash-1214, its index and config
#                 (~189 GiB, pinned revision, sizes checked against the model card)
#   ref/tensorfold  the build-only Python reference tree upstream's
#                 generate_assets.sh fetches (ashhart/TensorFold @REF_TF_REV plus
#                 three reference patches from jayleaton/deepseek-v41-tensorfold-spark)
#   ref/tools     its Triton AOT and RoPE generator scripts (same repo, REF_RECIPE_REV)
#
# The derived files (this rank's packed Engram tables, ~94 GiB; the Engram token
# map, rope.bin, sigs.json and the sm_121 Triton AOT cubins) are written into
# data/ by the chart's `prepare` init container on first start, with the image's
# own tools and the node's GPU; that needs no Docker on the host. Total per node:
# ~480 GiB from here and the init container, plus what the engine writes into
# data/prepared and data/sessions (up to engine.sessions.diskGiB, 64 GiB).
#
# Usage: scripts/prepare-model.sh [options] user@host [user@host ...]
#
# Options:
#   --models-dir DIR   weights root on each node (REQUIRED, e.g. /data/models)
#   --name NAME        directory under DIR (default: DeepSeek-V4.1-Flash-1214)
#   --variant V        stock (default), derisked, or both: which checkpoint(s) to fetch
#   --verify-sha       also sha256 Engram's two shards (minutes of reading 189 GiB)
#   --dry-run          print what would run on each host and stop
#   -h, --help
#
# Env: HF_TOKEN (optional; sent to the host over stdin, never on a command line).
#
# Resumable: re-running continues a partial download and skips finished parts.
# The chart's weights.hostPath.* must point at <models-dir>/<name>.
set -euo pipefail

MODELS_DIR=""
NAME="DeepSeek-V4.1-Flash-1214"
VARIANT=stock
VERIFY_SHA=0
DRY=0
HOSTS=()

# Pins: upstream scripts/config.sh at the commit in SYNC.md (the checkpoint is
# upstream's MODEL_DIR, a local folder there; pinned here to its Hub revision).
MODEL="Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw"
MODEL_REV="d6b31baf100cc5952ca854a1111f7bbf0bf7545f"
DERISKED="Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw"
DERISKED_REV="f5258388af44e7e4bd6f4dbdb39e647887e28b1b"
ENGRAM_ID="deepseek-ai/DeepSeek-V4.1-Flash-1214"
ENGRAM_REV="1589ebaad349c28fa53ee02584ff0b48c1728522"
ENGRAM_47="model-00047-of-00048.safetensors"
ENGRAM_48="model-00048-of-00048.safetensors"
ENGRAM_47_SIZE=101535150936
ENGRAM_48_SIZE=101537926640
ENGRAM_47_SHA=d2f2b00b1913d0c508acee1c04051c648ce9dcf4e0328702fc5f0ed4d14dc7bf
ENGRAM_48_SHA=56f2a0e34e77d02ced3a9a25569283b1836dd0480faeb5c26811d9fdb70e9ead
TF_REPO="https://github.com/ashhart/TensorFold.git"
REF_TF_REV="c4646171139ee8a3c38103eaa1699dad226ec12b"
REF_RECIPE_REPO="https://github.com/jayleaton/deepseek-v41-tensorfold-spark.git"
REF_RECIPE_REV="c2ff5c723979b258dd40dbbc8177d19b2911ee45"
REF_PATCHES_REV="391d677b300d9b53e64f4265a261c0b329ea58e0"

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --models-dir) MODELS_DIR="${2:?}"; shift 2 ;;
    --name) NAME="${2:?}"; shift 2 ;;
    --variant) VARIANT="${2:?}"; shift 2 ;;
    --verify-sha) VERIFY_SHA=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) HOSTS+=("$1"); shift ;;
  esac
done

[[ -n "${MODELS_DIR}" ]] || { echo "error: --models-dir is required" >&2; usage >&2; exit 2; }
[[ ${#HOSTS[@]} -ge 1 ]] || { echo "error: give at least one user@host (normally both Sparks)" >&2; usage >&2; exit 2; }
[[ "${NAME}" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "error: --name is one directory name" >&2; exit 2; }
[[ "${VARIANT}" =~ ^(stock|derisked|both)$ ]] || { echo "error: --variant is stock, derisked or both" >&2; exit 2; }
ROOT="${MODELS_DIR%/}/${NAME}"
# "<repo> <revision> <folder>" per checkpoint to fetch
CKPTS=()
[[ "${VARIANT}" == derisked ]] || CKPTS+=("${MODEL} ${MODEL_REV} checkpoint")
[[ "${VARIANT}" == stock ]] || CKPTS+=("${DERISKED} ${DERISKED_REV} checkpoint-derisked")

echo "root:        ${ROOT}   (chart: weights.hostPath.leader / .worker)"
for c in "${CKPTS[@]}"; do
  read -r repo rev dir <<<"${c}"
  echo "checkpoint:  ${repo} @${rev:0:12} -> ${ROOT}/${dir}"
done
echo "engram:      ${ENGRAM_ID} @${ENGRAM_REV:0:12} (${ENGRAM_47}, ${ENGRAM_48}) -> ${ROOT}/engram-src"
echo "ref tree:    ${TF_REPO} @${REF_TF_REV:0:12} + reference patches @${REF_PATCHES_REV:0:12} -> ${ROOT}/ref/tensorfold"
echo "ref tools:   ${REF_RECIPE_REPO} @${REF_RECIPE_REV:0:12} engine/zig/tools/zig -> ${ROOT}/ref/tools"

remote_script() {
  cat <<REMOTE
set -euo pipefail
export HF_HUB_ENABLE_HF_TRANSFER=0
[ -n "\${HF_TOKEN:-}" ] || unset HF_TOKEN
H=\$(hostname)
for c in git tar python3; do command -v \$c >/dev/null || { echo "[\$H] \$c is not installed" >&2; exit 1; }; done
VENV="\$HOME/.cache/dsv41-flash-1214-tensorfold-venv"
if [ ! -x "\$VENV/bin/hf" ]; then
  mkdir -p "\$HOME/.cache"
  python3 -m venv "\$VENV"
  "\$VENV/bin/pip" -q install -U huggingface_hub
fi
HF="\$VENV/bin/hf"
sudo mkdir -p '${ROOT}'
sudo chown "\$(id -u):\$(id -g)" '${ROOT}'
mkdir -p '${ROOT}/engram-src' '${ROOT}/ref' '${ROOT}/data'
# data/ is written by the root init container; keep the inputs ours so a re-run can update them.
sudo chown -R "\$(id -u):\$(id -g)" '${ROOT}/engram-src' '${ROOT}/ref'

free=\$(df -B1 --output=avail '${ROOT}' | tail -1)
have=\$(du -sb '${ROOT}' | cut -f1)
need=\$(( (300 + 200 * ${#CKPTS[@]}) * 1024 * 1024 * 1024 ))
if [ \$(( free + have )) -lt \$need ]; then
  echo "[\$H] only \$(( free / 1073741824 )) GiB free under ${ROOT}; ~480 GiB needed, plus the engine's data/prepared and data/sessions" >&2; exit 1
fi

fetch_checkpoint() {   # <repo> <revision> <folder under the root>
  C='${ROOT}/'\$3
  mkdir -p "\$C"; sudo chown -R "\$(id -u):\$(id -g)" "\$C"
  echo "[\$H] checkpoint: \$1 @\$(echo \$2 | cut -c1-8) -> \$3/ (~198 GiB the first time; resumes)"
  "\$HF" download "\$1" --revision "\$2" --local-dir "\$C" --max-workers 16 >/dev/null
  for f in config.json tokenizer.json model.safetensors.index.json; do
    test -s "\$C/\$f" || { echo "[\$H] \$3/\$f missing" >&2; exit 1; }
  done
  python3 -I -c '
import json, sys
q = json.load(open(sys.argv[1])).get("quantization_config") or {}
assert q.get("quant_method") == "exl3" and q.get("codebook") == "mul1", "not an EXL3 mul1 checkpoint: %s" % q
' "\$C/config.json" || { echo "[\$H] \$C is not EXL3 mul1" >&2; exit 1; }
  printf '%s\\n' "\$1@\$2" > '${ROOT}/'"\$3.ref"
}
$(for c in "${CKPTS[@]}"; do echo "fetch_checkpoint ${c}"; done)

echo "[\$H] engram: ${ENGRAM_47}, ${ENGRAM_48} of ${ENGRAM_ID} @${ENGRAM_REV:0:8} (~189 GiB the first time; resumes)"
"\$HF" download '${ENGRAM_ID}' --revision '${ENGRAM_REV}' --local-dir '${ROOT}/engram-src' --max-workers 8 \\
  --include model.safetensors.index.json --include config.json --include '${ENGRAM_47}' --include '${ENGRAM_48}' >/dev/null
check() {
  f='${ROOT}/engram-src/'\$1; size=\$(stat -L -c %s "\$f" 2>/dev/null || echo 0)
  [ "\$size" = "\$2" ] || { echo "[\$H] \$f is \$size bytes, not the 1214 release's \$2: remove it and re-run" >&2; exit 1; }
  if [ '${VERIFY_SHA}' = 1 ]; then
    echo "[\$H] sha256 \$1"
    [ "\$(sha256sum "\$f" | cut -d' ' -f1)" = "\$3" ] || { echo "[\$H] \$f does not match the model card's sha256" >&2; exit 1; }
  fi
}
check '${ENGRAM_47}' '${ENGRAM_47_SIZE}' '${ENGRAM_47_SHA}'
check '${ENGRAM_48}' '${ENGRAM_48_SIZE}' '${ENGRAM_48_SHA}'
test -f '${ROOT}/engram-src/config.json' || { echo "[\$H] engram config.json missing" >&2; exit 1; }

# upstream generate_assets.sh step 2: the reference tree (TensorFold + 3 reference patches) and the generator scripts
R='${ROOT}/ref/tensorfold'
if [ "\$(cat "\$R/.rev" 2>/dev/null)" != '${REF_TF_REV}+${REF_PATCHES_REV}' ]; then
  echo "[\$H] ref tree: TensorFold @${REF_TF_REV:0:8} + reference patches @${REF_PATCHES_REV:0:8}"
  rm -rf "\$R.tmp" && git init -q "\$R.tmp"
  git -C "\$R.tmp" remote add origin '${TF_REPO}'
  git -C "\$R.tmp" fetch -q --depth 1 origin '${REF_TF_REV}'
  git -C "\$R.tmp" checkout -q --detach FETCH_HEAD
  git init -q "\$R.tmp/.rec"
  git -C "\$R.tmp/.rec" fetch -q --no-tags --depth 1 '${REF_RECIPE_REPO}' '${REF_PATCHES_REV}'
  mkdir -p "\$R.tmp/.patches"
  git -C "\$R.tmp/.rec" archive '${REF_PATCHES_REV}' patches | tar -x -C "\$R.tmp/.patches"
  for p in 0001-spark-stack-060.patch 0002-deepseek-v41-family.patch 0003-dsv41-literal-added-tokens.patch; do
    git -C "\$R.tmp" apply --whitespace=nowarn "\$R.tmp/.patches/patches/\$p"
  done
  rm -rf "\$R.tmp/.rec" "\$R.tmp/.patches" "\$R.tmp/.git"
  printf '%s\n' '${REF_TF_REV}+${REF_PATCHES_REV}' > "\$R.tmp/.rev"
  rm -rf "\$R" && mv "\$R.tmp" "\$R"
fi
test -f "\$R/src/tensorfold/families/deepseek_v41/cuda/rope.py" || { echo "[\$H] \$R is incomplete: remove it and re-run" >&2; exit 1; }
T='${ROOT}/ref/tools'
if [ "\$(cat "\$T/.rev" 2>/dev/null)" != '${REF_RECIPE_REV}' ]; then
  echo "[\$H] ref tools: Triton AOT & RoPE generators @${REF_RECIPE_REV:0:8}"
  rm -rf "\$T.tmp" && mkdir -p "\$T.tmp" && git init -q "\$T.tmp/.gitrec"
  git -C "\$T.tmp/.gitrec" fetch -q --no-tags --depth 1 '${REF_RECIPE_REPO}' '${REF_RECIPE_REV}'
  git -C "\$T.tmp/.gitrec" archive '${REF_RECIPE_REV}' engine/zig/tools/zig | tar -x --strip-components=4 -C "\$T.tmp"
  rm -rf "\$T.tmp/.gitrec"
  printf '%s\n' '${REF_RECIPE_REV}' > "\$T.tmp/.rev"
  rm -rf "\$T" && mv "\$T.tmp" "\$T"
fi
for f in triton_fill.py dsv41_rope_tables.py dsv41_triton_options.json; do
  test -f "\$T/\$f" || { echo "[\$H] \$T/\$f missing: remove \$T and re-run" >&2; exit 1; }
done

printf '%s\n' '${ENGRAM_ID}@${ENGRAM_REV}' > '${ROOT}/engram.ref'
echo "[\$H] done: \$(du -shL '${ROOT}' | cut -f1) in ${ROOT}"
REMOTE
}

if [[ "${DRY}" -eq 1 ]]; then
  for h in "${HOSTS[@]}"; do
    echo "--- would run on ${h} ---"
    remote_script
  done
  exit 0
fi

pids=()
for h in "${HOSTS[@]}"; do
  { printf '%s\n' "${HF_TOKEN:-}"; remote_script; } |
    ssh -o BatchMode=yes -o ConnectTimeout=10 "${h}" 'IFS= read -r HF_TOKEN; export HF_TOKEN; bash -s' 2>&1 |
    sed "s|^|${h}: |" &
  pids+=($!)
done

rc=0
for p in "${pids[@]}"; do wait "${p}" || rc=1; done
[[ "${rc}" -eq 0 ]] && echo "all hosts complete" || echo "one or more hosts failed (re-run to resume)" >&2
exit "${rc}"
