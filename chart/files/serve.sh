#!/usr/bin/env bash
# ============================================================================
# serve.sh - Kubernetes entrypoint for DeepSeek-V4.1-Flash-1214 on TensorFold
# ============================================================================
# Ported from upstream start.sh (MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks).
# Rank 0 runs `tensorfold-dsv41 serve /model` (the API); rank 1 runs
# `tf-dsv41 follow /model /assets`. Both read the engine's variables from the pod's
# environment (upstream dsv41_engine_env, rendered by the chart), and the mounts
# sit at upstream's paths: /model, /engram, /assets, /prepared, /sessions, /cache.
#
# Besides the launch, this script carries upstream's memory guards (a Spark's GPU
# shares its memory with the host; a rank that takes it all freezes the node):
#   - before the launch: wait up to TENSORFOLD_MIN_AVAIL_WAIT_S for
#     TENSORFOLD_MIN_AVAIL_GIB available (MemAvailable plus parked per-CPU pages,
#     as the engine counts them, upstream scripts/memavail.sh), else exit;
#   - while it runs: memguard (upstream scripts/memguard.sh). Kill the engine when
#     MemAvailable stays under TENSORFOLD_MEMGUARD_GIB for TENSORFOLD_MEMGUARD_HOLD_S,
#     or falls under TENSORFOLD_MEMGUARD_HARD_GIB twice in a row.
# and the pair watch, upstream's FOREGROUND supervision across two pods: each rank
# serves "<its token> <the peer token it paired with>" on its link address
# (TENSORFOLD_PAIR_WATCH_PORT). Rank 1 pairs with the first rank 0 it sees and ends
# when that rank 0 restarts or is gone TENSORFOLD_PAIR_WATCH_S; rank 0 pairs with
# the first rank 1 that paired with it and ends the same way. Kubernetes then
# restarts the ended rank, and the two pair again.
#
# Env: set by the chart (see templates/_helpers.tpl). TENSORFOLD_CHECK_ALL=1
# prints the command and exits.
set -euo pipefail

RANK="${TENSORFOLD_NODE_RANK:?TENSORFOLD_NODE_RANK must be set}"
API_PORT="${TENSORFOLD_API_PORT:-8888}"
SERVED_NAME="${TENSORFOLD_SERVED_MODEL_NAME:-DeepSeek-V4.1-Flash-1214}"
CONTEXT="${TENSORFOLD_CONTEXT:-1048576}"
PARALLEL="${TENSORFOLD_PARALLEL:-4}"
MAX_TOKENS="${TENSORFOLD_MAX_TOKENS:-32768}"
THINKING="${TENSORFOLD_THINKING:-1}"
DRAFTS="${TENSORFOLD_DRAFTS:-1}"
REASONING_EFFORT="${TENSORFOLD_REASONING_EFFORT:-}"
EXTRA_ARGS="${TENSORFOLD_EXTRA_ARGS:-}"
VISION="${TENSORFOLD_VISION:-0}"
VISION_PORT="${TENSORFOLD_VISION_PORT:-18950}"
VISION_WAIT_S="${TENSORFOLD_VISION_WAIT_S:-300}"
MASTER_ADDR="${TENSORFOLD_MASTER_ADDR:-${TF_TP_MASTER:-}}"
WORKER_ADDR="${TENSORFOLD_WORKER_ADDR:-}"
WATCH_PORT="${TENSORFOLD_PAIR_WATCH_PORT:-29572}"
WATCH_S="${TENSORFOLD_PAIR_WATCH_S:-60}"
API_KEYS="${TENSORFOLD_API_KEYS:-}"
MIN_AVAIL_GIB="${TENSORFOLD_MIN_AVAIL_GIB:-110}"
MIN_AVAIL_WAIT_S="${TENSORFOLD_MIN_AVAIL_WAIT_S:-120}"
MEMGUARD_GIB="${TENSORFOLD_MEMGUARD_GIB:-2.5}"
MEMGUARD_HOLD_S="${TENSORFOLD_MEMGUARD_HOLD_S:-4}"
MEMGUARD_HARD_GIB="${TENSORFOLD_MEMGUARD_HARD_GIB:-1}"
RUN_DIR="${TENSORFOLD_RUN_DIR:-/run/tensorfold}"
DRY_RUN="${TENSORFOLD_CHECK_ALL:-}"
unset TENSORFOLD_API_KEYS

log() { echo "[tensorfold rank=${RANK}] $(date -u +%T) $*"; }
die() { log "FATAL: $*"; exit 1; }

# ── 1. inputs written by scripts/prepare-model.sh and the prepare init container ──
[[ "${RANK}" == 0 || "${RANK}" == 1 ]] || die "TENSORFOLD_NODE_RANK is 0 or 1, not ${RANK}"
[[ "${TF_TP_RANK:-}" == "${RANK}" ]] || die "TF_TP_RANK (${TF_TP_RANK:-unset}) is not this rank (${RANK})"
[[ -s /model/config.json && -s /model/model.safetensors.index.json ]] || die "no checkpoint at /model (run scripts/prepare-model.sh for this node; model.variant=${TENSORFOLD_VARIANT:-stock})"
for l in 1 14; do
  [[ -s "/engram/engram-l${l}-r${RANK}of2.bin" ]] || die "no packed Engram table /engram/engram-l${l}-r${RANK}of2.bin: did the prepare init container run?"
done
for f in engram-token-map.bin rope.bin aot/aot.json; do
  [[ -s "/assets/${f}" ]] || die "no /assets/${f}: did the prepare init container run (serving.context=${CONTEXT})?"
done
[[ -s "${TF_RANK_SECRET_FILE:-}" ]] || die "no rank secret at ${TF_RANK_SECRET_FILE:-(TF_RANK_SECRET_FILE unset)}"
[[ -n "${MASTER_ADDR}" ]] || die "TF_TP_MASTER is empty"
[[ -z "${REASONING_EFFORT}" || "${REASONING_EFFORT}" =~ ^(low|medium|high|xhigh)$ ]] || die "REASONING_EFFORT must be low, medium, high or xhigh"
mkdir -p /cache/calib "${RUN_DIR}"

# ── 2. the command (upstream start.sh's SERVE and cmd1) ──
if [[ "${RANK}" == 0 ]]; then
  CMD=(tensorfold-dsv41 serve /model --host 0.0.0.0 --port "${API_PORT}" --name "${SERVED_NAME}"
       --context "${CONTEXT}" --parallel "${PARALLEL}" --max-tokens "${MAX_TOKENS}")
  [[ "${THINKING}" != 0 ]] || CMD+=(--no-thinking)
  [[ "${DRAFTS}" != 0 ]] || CMD+=(--no-drafts)
  [[ -z "${REASONING_EFFORT}" ]] || CMD+=(--reasoning-effort "${REASONING_EFFORT}")
  if [[ -n "${API_KEYS}" ]]; then
    # --api-key-file: one key a line, owner-only. The secret holds them space-separated.
    keyfile="${RUN_DIR}/api-keys"
    (umask 077; tr -s ' \t' '\n\n' <<<"${API_KEYS}" | sed '/^$/d' >"${keyfile}")
    CMD+=(--api-key-file "${keyfile}")
    log "API key required on /v1 ($(wc -l <"${keyfile}") key(s))"
  else
    log "WARN: the API is open (no auth secret)"
  fi
  # shellcheck disable=SC2206
  EXTRA=(${EXTRA_ARGS})
  CMD+=(${EXTRA[@]+"${EXTRA[@]}"})
else
  CMD=(tf-dsv41 follow /model /assets)
fi

log "model: ${TENSORFOLD_VARIANT:-stock} (${SERVED_NAME})"
log "exec: ${CMD[*]}"
log "env: $(env | grep -E '^(TF_|TENSORFOLD_TOOL|NCCL_|HF_HUB)' | grep -v '^TF_RANK_SECRET' | LC_ALL=C sort | tr '\n' ' ')"
if [[ -n "${DRY_RUN}" ]]; then log "check-all: not launching"; exit 0; fi

# ── 3. memory available before the launch (upstream MIN_AVAIL_GIB, scripts/memavail.sh) ──
mem_avail_gib() {
  local pg; pg=$(getconf PAGESIZE 2>/dev/null || echo 4096)
  awk -v page="${pg}" -v zfile=/proc/zoneinfo '
    FILENAME != zfile { if ($1 == "MemTotal:") total = $2 * 1024; else if ($1 == "MemAvailable:") avail = $2 * 1024; next }
    { t = $0; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
      if (t == "pagesets") { listed = 1; next }
      if (listed && substr($0, 1, 4) != "    " && substr($0, 1, 10) != "  vm stats") { listed = 0; next }
      if (!listed) next
      n = split(t, w, /[ \t]+/)
      if (w[1] != "count:" && w[1] != "high_min:") next
      if (n < 2 || w[2] !~ /^[0-9]+$/) { bad = 1; next }
      if (w[1] == "count:") count += w[2]; else rest += w[2] }
    END { parked = 0
      if (!bad && count > 0) { resting = rest > 0 ? rest * page : 536870912; parked = count * page - resting; if (parked < 0) parked = 0 }
      a = avail + parked; if (total > 0 && a > total) a = total
      printf "%.1f\n", a / 1073741824 }' /proc/meminfo /proc/zoneinfo 2>/dev/null
}
if (( MIN_AVAIL_GIB > 0 )); then
  deadline=$((SECONDS + MIN_AVAIL_WAIT_S))
  while :; do
    have=$(mem_avail_gib)
    awk -v a="${have}" -v m="${MIN_AVAIL_GIB}" 'BEGIN { exit !(a >= m) }' && break
    if (( SECONDS >= deadline )); then
      die "only ${have} GiB available on this node, ${MIN_AVAIL_GIB} GiB needed (the weights plus the engine's reserve). Free memory (another GPU workload?) or lower memory.minAvailGiB at your own risk: a rank that takes all the memory freezes the Spark"
    fi
    log "waiting for memory: ${have} of ${MIN_AVAIL_GIB} GiB available"
    sleep 5
  done
  log "memory: ${have} GiB available (${MIN_AVAIL_GIB} needed)"
fi

# Upstream runs every rank with --ulimit stack=67108864 --ulimit memlock=-1. Kubernetes has no per-pod ulimit.
if ulimit -s 65536 2>/dev/null; then log "stack limit: $(ulimit -s) KiB"
else log "WARN: could not raise the stack limit to 64 MiB (hard limit $(ulimit -Hs))"; fi
if ulimit -l unlimited 2>/dev/null; then log "memlock limit: $(ulimit -l)"
else log "WARN: could not lift the memlock limit ($(ulimit -l) KiB): the RoCE region may not pin"; fi

# ── 4. rank 0: the vision sidecar listens first (upstream waits for its port before rank 0) ──
listening() {   # listening <port>: a TCP socket in LISTEN state on it (hostNetwork: the node's)
  local hex; hex=$(printf '%04X' "$1")
  awk -v p=":${hex}" 'NR > 1 && $4 == "0A" && substr($2, length($2) - 4) == p { found = 1 } END { exit !found }' \
    /proc/net/tcp /proc/net/tcp6 2>/dev/null
}
if [[ "${RANK}" == 0 && "${VISION}" == 1 ]]; then
  deadline=$((SECONDS + VISION_WAIT_S))
  until listening "${VISION_PORT}"; do
    (( SECONDS < deadline )) || die "the vision sidecar did not listen on 127.0.0.1:${VISION_PORT} in ${VISION_WAIT_S} s (kubectl logs ... -c vision)"
    sleep 2
  done
  log "vision sidecar listening on 127.0.0.1:${VISION_PORT}"
fi

# ── 5. pair heartbeat ──
TOKEN=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || echo "$$-${RANDOM}${RANDOM}")
STATE="${RUN_DIR}/pair"
echo "${TOKEN} -" >"${STATE}"
HEART=""
if (( WATCH_S > 0 )); then
  [[ -n "${WORKER_ADDR}" ]] || die "TENSORFOLD_WORKER_ADDR is empty with the pair watch on"
  MY_ADDR=$([[ "${RANK}" == 0 ]] && echo "${MASTER_ADDR}" || echo "${WORKER_ADDR}")
  PEER_ADDR=$([[ "${RANK}" == 0 ]] && echo "${WORKER_ADDR}" || echo "${MASTER_ADDR}")
  python3 -I - "${MY_ADDR}" "${WATCH_PORT}" "${STATE}" <<'PY' &
import http.server, sys
addr, port, path = sys.argv[1], int(sys.argv[2]), sys.argv[3]
class Heart(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = open(path, "rb").read()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass
http.server.ThreadingHTTPServer.allow_reuse_address = True
http.server.ThreadingHTTPServer((addr, port), Heart).serve_forever()
PY
  HEART=$!
  log "pair watch: heartbeat ${MY_ADDR}:${WATCH_PORT} (token ${TOKEN:0:8}), peer ${PEER_ADDR}:${WATCH_PORT}"
fi

# ── 6. launch and supervise ──
"${CMD[@]}" &
ENGINE=$!
trap 'kill -TERM "${ENGINE}" 2>/dev/null || true' TERM INT
trap '[[ -z "${HEART}" ]] || kill "${HEART}" 2>/dev/null || true' EXIT

end_engine() {
  log "$1: ending this rank so the pair restarts"
  kill -TERM "${ENGINE}" 2>/dev/null || true
  sleep 15; kill -KILL "${ENGINE}" 2>/dev/null || true
}

memguard() {
  local floor_kb hard_kb hold_us a now since=0 hard_low=0
  floor_kb=$(awk -v g="${MEMGUARD_GIB}" 'BEGIN { printf "%d", g * 1048576 }')
  hard_kb=$(awk -v g="${MEMGUARD_HARD_GIB}" 'BEGIN { printf "%d", g * 1048576 }')
  hold_us=$(awk -v h="${MEMGUARD_HOLD_S}" 'BEGIN { printf "%d", h * 1000000 }')
  log "memguard: floor ${MEMGUARD_GIB} GiB for ${MEMGUARD_HOLD_S} s, hard floor ${MEMGUARD_HARD_GIB} GiB"
  while kill -0 "${ENGINE}" 2>/dev/null; do
    sleep 0.25
    a=$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo)
    now=${EPOCHREALTIME/./}
    if (( a >= floor_kb )); then
      (( since == 0 )) || log "memguard: under the floor for $(( (now - since) / 1000 )) ms and recovered: no kill"
      since=0; hard_low=0; continue
    fi
    (( since )) || since=${now}
    if (( a < hard_kb )); then hard_low=$((hard_low + 1)); else hard_low=0; fi
    if (( hard_low < 2 && now - since < hold_us )); then continue; fi
    kill -KILL "${ENGINE}" 2>/dev/null || true
    log "memguard: MemAvailable $(( a / 1024 )) MiB under the floor: killed the engine"
    ps -eo rss,pid,comm --sort=-rss 2>/dev/null | head -6 | sed 's/^/    /'
    return
  done
}
if awk -v g="${MEMGUARD_GIB}" 'BEGIN { exit !(g > 0) }'; then memguard & fi

pair_watch() {
  local url="http://${PEER_ADDR}:${WATCH_PORT}/" peer="" gone=0 body tok paired
  local other; other=$([[ "${RANK}" == 0 ]] && echo "rank 1" || echo "rank 0")
  while kill -0 "${ENGINE}" 2>/dev/null; do
    sleep 5
    if body=$(curl -fs --max-time 4 "${url}" 2>/dev/null) && read -r tok paired <<<"${body}" && [[ -n "${tok}" ]]; then
      gone=0
      if [[ -z "${peer}" ]]; then
        # rank 1 pairs with the rank 0 it finds; rank 0 with a rank 1 that paired with it (not one left from before)
        if [[ "${RANK}" == 1 || "${paired}" == "${TOKEN}" ]]; then
          peer=${tok}
          [[ "${RANK}" == 0 ]] || echo "${TOKEN} ${peer}" >"${STATE}"
          log "pair watch: paired with ${other} (token ${peer:0:8})"
        fi
      elif [[ "${tok}" != "${peer}" ]]; then
        end_engine "${other} restarted (token ${peer:0:8} -> ${tok:0:8})"; return
      fi
    elif [[ -n "${peer}" ]]; then
      gone=$((gone + 5))
      if (( gone >= WATCH_S )); then end_engine "${other} has not answered for ${WATCH_S} s"; return; fi
    fi
  done
}
if (( WATCH_S > 0 )); then pair_watch & fi

code=0
wait "${ENGINE}" || code=$?
# a TERM trap returns from wait early: wait for the engine itself
while kill -0 "${ENGINE}" 2>/dev/null; do wait "${ENGINE}" || code=$?; done
log "engine exited with status ${code}"
(( code != 0 )) || code=1   # a rank that ends on its own is never healthy here: let the pod restart
exit "${code}"
