# Settings

Upstream settings (`scripts/config.sh`, `start.sh`) and their chart values.
Defaults are upstream's unless noted.

| Upstream | Chart value | Default | Reaches the engine as |
| --- | --- | --- | --- |
| `CONTEXT` | `serving.context` | 1048576 | rank 0 `--context`; `TF_DSV41_CONTEXT`; `rope.bin` rows and `data/assets-ctx<N>/` |
| `POOL_TOKENS` | `serving.pool` | 1572864 | `TF_DSV41_POOL_TOKENS` |
| `PARALLEL` | `serving.parallelRequests` | 4 | rank 0 `--parallel`; `TF_DSV41_SLOTS` |
| `MAX_TOKENS` | `serving.maxTokens` | 262144 | `--max-tokens` (clamped to the remaining context room) |
| `THINKING` | `serving.thinking` | true | `--no-thinking` when off |
| `REASONING_EFFORT` | `serving.reasoningEffort` | high | `--reasoning-effort` |
| `THINKING_BUDGET_LOW`, `THINKING_BUDGET_MEDIUM` | `serving.thinkingBudgetLow`, `.thinkingBudgetMedium` | 0, 0 | rank 0 `--thinking-budget-low`/`--thinking-budget-medium` when non-zero (0106: per-effort reasoning token caps when a request omits `thinking_budget`) |
| `LOOP_GUARD` | `serving.loopGuard` | false | rank 0 `--loop-guard` (0106: closes a reasoning trace that repeats itself verbatim) |
| `TOOL_GRAMMAR` | `serving.toolGrammar` | false | `TENSORFOLD_TOOL_GRAMMAR` on both ranks and the init container (0 keeps `tool_choice: "auto"` unconstrained; 1 enables auto tool grammar enforcement) |
| `TEMPERATURE`, `TOP_P`, `TOP_K`, `MIN_P` | `serving.temperature`, `.topP`, `.topK`, `.minP` | "" (unset) | rank 0 `--temperature`/`--top-p`/`--top-k`/`--min-p` when set; values are checked at render time like upstream `start.sh` |
| `DRAFTS` | `serving.drafts` | true | `TF_DSV41_DRAFTS`, `_SLOT_DRAFTS`, `_SPEC_DRAFT`, `_DRAFT_GRAPHS`; rank 0 `--no-drafts` when off |
| `MODEL_DIR` (which checkpoint) | `model.variant` (+ `scripts/prepare-model.sh --variant`) | stock | `stock`: `checkpoint/`; `derisked`: `checkpoint-derisked/` (Mia-AiLab's DERISKED EXL3 v3 2.9 bpw) and its own `data/derisked/{prepared,sessions,cache}`; `TENSORFOLD_VARIANT` |
| `SERVED_NAME` | `model.servedName` | "" (`DeepSeek-V4.1-Flash-1214`, `-DERISKED` for derisked) | `--name` |
| `PORT` | `service.port` | 8888 | `--port` (`hostNetwork`: the leader node's port) |
| `HOST` | — | 0.0.0.0 | `--host` (fixed) |
| extra `./start.sh` args | `serving.extraArgs` | "" | appended to rank 0's serve command |
| `VISION` | `vision.enabled` | true | the leader pod's `vision` container; `TF_DSV41_VISION_ADDR` |
| `VISION_PORT`, `VISION_ADDR` | `vision.port` | 18950 | `--port` of the sidecar; `TF_DSV41_VISION_ADDR=127.0.0.1:<port>` |
| `VISION_MAX_IMAGES`, `VISION_MAX_ROWS` | `vision.maxImages`, `vision.maxRows` | 50, 40000 | the sidecar's `--max-images`/`--max-rows`; `TF_DSV41_VISION_MAX_IMAGES`/`_ROWS` |
| `VISION_WARMUP` | `vision.warmup` | false | the sidecar encodes a synthetic frame once at preload (`VISION_WARMUP=1`); upstream notes it has no effect while `VISION_IDLE_UNLOAD_S>0` (set `idleUnloadS: 0` to keep the warm-up) |
| `VISION_EMBED_CACHE_MIB` | `vision.embedCacheMiB` | 0 | the sidecar's `--cache-mib`: bounded CPU LRU of encoded image spans, 0-4096 (0: off) |
| `VISION_ADAPTIVE_TOKENS` | `vision.adaptiveTokens` | false | the sidecar's `--adaptive-tokens`: lowers per-image `vision_max_n_token` to fit each request's `max_rows` cap instead of `too_many_rows` |
| `VISION_MALLOC_TUNING` | `vision.mallocTuning` | true | glibc settings for the sidecar: `MALLOC_ARENA_MAX=2`, `MALLOC_MMAP_THRESHOLD_=131072`, `MALLOC_TRIM_THRESHOLD_=131072` |
| `VISION_IDLE_UNLOAD_S` | `vision.idleUnloadS` | 0 | the sidecar's `--idle-unload-s`: idle seconds before it unloads its weights (`0`: stay resident). Nonzero also sets `VISION_PRELOAD=0` so the weights stay off the host during boot. Upstream's `60` default applies only to `VISION_ON_WORKER=1`; the sidecar here runs in the leader pod (upstream's head node) |
| the sidecar's 60 s listen wait | `vision.waitSeconds` | 300 (here) | rank 0 waits for the port |
| `docker run --memory=6g` (sidecar) | `vision.resources` | `limits.memory: 6Gi` | |
| `COMM_BACKEND` | `engine.commBackend` | roce | `TF_COMM_BACKEND` |
| `GRAPHS` | `engine.graphs` | true | `TF_DSV41_GRAPHS` |
| `KV_SPLIT` | `engine.kvSplit` | 0 | `TF_DSV41_KV_SPLIT` |
| `EXPERT_TOPP`, `ADAPT_BYPASS` | `engine.expertTopp` | 0.85 | `TF_DSV41_EXPERT_TOPP`; `TF_DSV41_ADAPT_BYPASS` 0 (4 when `expertTopp` is "") unless set in `engine.env` |
| `FLOOR_GIB`, `FLOOR_HARD_GIB`, `SERVE_DIP_GIB` | `engine.floorGiB`, `.floorHardGiB`, `.serveDipGiB` | 3.5, 2.0, 2.0 | `TF_DSV41_FLOOR_GIB`, `_FLOOR_HARD_GIB`, `_SERVE_DIP_GIB` |
| `PLAN_TIMEOUT` | `engine.planTimeoutS` | 1800 | `TF_TP_PLAN_TIMEOUT` |
| `STALL_EXIT_S` | `engine.stallExitS` | 300 | `TF_DSV41_STALL_EXIT_S` |
| `SESSIONS`, `SESSION_SLOTS`, `SESSION_MARKS`, `SESSION_RAM_MIB`, `SESSION_DISK`, `SESSION_DISK_GIB`, `SESSION_RESIDENT_GIB` | `engine.sessions.enabled`, `.slots`, `.marks`, `.ramMiB`, `.disk`, `.diskGiB`, `.residentGiB` | true, 1, false, 256, true, 64, "" | `TF_DSV41_SESSIONS`, `_SESSION_SLOTS`, `_SESSION_MARKS`, `_SESSION_RAM_MIB`, `_SESSION_DISK`, `_SESSION_DISK_GIB`, `_SESSION_DISK_MIN` (1024), `_SESSION_RESIDENT_GIB` (`data/sessions` at `/sessions`; `disk: false` drops the three `_SESSION_DISK*` vars and the `/sessions` mount, keeping sessions RAM-only; marks = 0090-0092 extra prompt snapshots at the system block and a rewind point; resident = optional cap on idle session state kept in the KV pool, "" = unlimited, 0 = none idle) |
| `PREPARED_ONLY`, `PREPARED_KEY` | `engine.preparedOnly`, `.preparedKey` | false, "" | `TF_DSV41_PREPARED_ONLY=1` instead of `TF_DSV41_PREPARED_WRITE=1` (bases the engine on verified `/prepared` images + `manifest.json` without raw checkpoint shards); optional `TF_DSV41_PREPARED_KEY` (64 hex). `config.json` and `tokenizer.json` stay in `/model` (and `VISION=1` still needs `model.safetensors.index.json` + vision shards on the leader node, as upstream notes) |
| `POST_BOOT_GIB` | `engine.postBootGiB` | "" (unset) | `TF_DSV41_POST_BOOT_GIB`: reserve for memory that grows once after startup (graphs, host programs, Engram cache, held sessions); "" leaves it to the engine (default 0) |
| `PF_WS_FLOOR_GIB`, `GRAPH_FLOOR_GIB` | `engine.pfWsFloorGiB`, `.graphFloorGiB` | "" (derived: 3.0 / 3.5 at the chart defaults) | `TF_DSV41_PF_WS_FLOOR_GIB`, `_GRAPH_FLOOR_GIB`: 4K/TBO workspace floor (`max(3.0, FLOOR_HARD_GIB)`) and CUDA graph capture floor (`max(3.5, FLOOR_HARD_GIB+0.0625, PF_WS_FLOOR_GIB+0.125)`); "" derives them at render time like upstream's `resolve_runtime_floors`, a number pins it |
| `GRAPHS_MAX`, `PROGRAMS_MAX`, `DRAFT_GRAPHS_MAX` | `engine.graphsMax`, `.programsMax`, `.draftGraphsMax` | 24, 64, "" (unset) | `TF_DSV41_GRAPHS_MAX` (row/decode graph keys per cache, 0 disables), `TF_DSV41_PROGRAMS_MAX` (host program arenas per cache, 0 keeps all), `TF_DSV41_DRAFT_GRAPHS_MAX` (optional DSpark draft graph cap, "" leaves the engine default 64, 0 disables) |
| `ENGINE_NCCL_TRIM` | `engine.ncclTrim` | true | `NCCL_MAX_NCHANNELS=4`, `NCCL_BUFFSIZE=2097152`, and `NCCL_PROTO=Simple` under `COMM_BACKEND=roce` (~1.13 GiB shmem saved); explicit `NCCL_*` in `engine.env` win (`false` disables) |
| `ENGINE_MALLOC_TUNING` | `engine.mallocTuning` | true | glibc settings on both ranks (and the AOT init container): `MALLOC_ARENA_MAX=2`, `MALLOC_MMAP_THRESHOLD_=131072`, `MALLOC_TRIM_THRESHOLD_=131072` (~1.4 GiB boot heap returned to Linux) |
| `ARENA` | `engine.arena` | pack | `TF_DSV41_ARENA`: packs the permanent boot GPU buffers into one contiguous mapping (`0`/`off`/`""` disables) |
| `EX_STACKS` | `engine.exStacks` | true | `TF_DSV41_EX_STACKS=1`: reads expert `suh`/`svh` stacks in place (~0.55 GiB GPU RAM saved) |
| `STREAM_LAZY` | `engine.streamLazy` | true | `TF_DSV41_STREAM_LAZY=1`: allocates the 256 MiB 1M-context stream top-k scratch only while streaming prefills run |
| every other `dsv41_engine_env` variable (`L2PF*`, `DSPARK_*`, `MARKOV_*`, `COPY_DRAFTER`, `COPY_FIRST`, `LOOKUP*`, `PREDICTION*`, `PREFILL_PIECES`, `PREFILL_DECODE_ROWS`, `SSE_PACE`, `PF_DENSE_FP8`, `PF_MOE_FP8` (default 0), `DS_*`, `MHC_*`, `TF_TP_ROCE_*`, `NCCL_CUMEM_*`, ...) | `engine.env` (map, upstream's defaults; null drops a key) | see `values.yaml` | the same `TF_*` name, on both ranks and in the init container's AOT enumeration. Upstream's optional ones (`L2PF_DELAY_US`, `DRAFT_ALPHA`, `ROCE_CHUNKED_KB`, `TF_DSV41_DIAG`, `DEPTH`, `PREFILL_OLDEST_PCT` (0099: % of a prefill round kept for the oldest prompt), `PREFILL_SHARE` (0119: decimal above 0 and at most 1), `PREFILL_ROWS` (AOT ring size, 32-2048 in multiples of 16, checked at render time), `LOOKUP_MAX_ROWS` (→ `TF_DSV41_MAX_ROWS`), `PF_MOE_BF16_Y`/`PF_ROUTER_TC`/`PF_WS_KEEP` (0130: opt-in 1), `ENGRAM_WKV_FP8` (0132: opt-in 1), `CUDA_FUSE_DEC` (0132: engine default 1; 0 selects the Triton fallback), ...) are added here by their `TF_*` name. The 0111/0112 knobs `TF_TP_ROCE_EXT_VERBS` (0/1), `TF_TP_ROCE_INLINE` (non-negative integer), `TF_DSV41_L2PF_SKIP_IX` (0/1) and `TF_DSV41_PREFILL_SHARE` get upstream's render-time value checks; `TF_DSV41_BOOT_TRACE` passes through freely |
| fixed paths (`TF_DSV41_ASSETS`, `_ENGRAM_DIR`, `_PREPARED`, `_SESSION_DISK`, `_CALIB_DIR`, `TF_TP_KERNEL_IMAGE`) | — | upstream's | the same container paths as upstream's `docker -v` mounts; `/root/.cache/tensorfold/file-digests` is mounted from `<state>/cache/file-digests` for 0125's per-file digest cache; `/sessions` is not mounted when `engine.sessions.disk=false` |
| `SPARK_ATTIC`, `SPARK_ATTIC_MIB`, `SPARK_ATTIC_MAX_MIB` | `attic.mode`, `.mib`, `.maxMiB` | auto, auto, 2044 | optional: `serve.sh` probes the host's atticd (bertholomus/spark-attic) per rank and sets `TF_CUDA_CARVEOUT_*` when active. The socket dir (`/run/spark-attic`) and key (`/etc/spark-attic/key`) are mounted at upstream's host paths whenever `attic.mode` is not "0"; `auto` uses display carveout where atticd is ready, `1` requires it on both ranks, `0` disables it. No atticd = ordinary device memory |
| `NCCL_*` passthrough | `engine.env` or `serving.extraEnv` | — | both ranks |
| `MASTER_ADDR` (the link's head address) | `topology.fabric.masterAddr` | required | `TF_TP_MASTER` |
| `MASTER_PORT` | `topology.fabric.port` | 29571 | `TF_TP_PORT` |
| link netdev (found) | `topology.fabric.interface` | required | `NCCL_SOCKET_IFNAME` |
| RoCE devices, both rails (found) | `topology.fabric.rdmaDevice` | required | `TF_TP_ROCE_HCA`, `NCCL_IB_HCA` |
| RoCE v2 GID (found) | `topology.fabric.gidIndex` | required | `NCCL_IB_GID_INDEX` |
| `FABRIC_PEER` (the worker's link address) | `topology.fabric.workerAddr` | required | the pair watch's heartbeat address |
| `FOREGROUND` supervision | `topology.pairWatch.port`, `.seconds` | 29572, 60 | `serve.sh` on both ranks (0: off) |
| `NCCL_DEBUG` | `nccl.debug`, `nccl.debugSubsys` | "" | `NCCL_DEBUG`, `NCCL_DEBUG_SUBSYS` |
| `MIN_AVAIL_GIB`, `MIN_AVAIL_WAIT_S` | `memory.minAvailGiB`, `.minAvailWaitS` | 110, 120 | checked by `serve.sh` before the launch |
| `MEMGUARD_GIB`, `_HOLD_S`, `_HARD_GIB` | `memory.guardGiB`, `.guardHoldS`, `.guardHardGiB` | 2.0, 4, 1 | `serve.sh`'s in-container memguard |
| `API_KEY`, `API_KEY_FILE` | `auth.existingSecret`/`existingSecretKey`, `auth.apiKey(s)` | open | `--api-key-file` (rank 0) |
| `$STATE_DIR/rank-secret` | `rankSecret.existingSecret`/`existingSecretKey` | generated | `TF_RANK_SECRET_FILE` |
| `MODEL_DIR`, `WORKER_MODEL_DIR`, `HF_CACHE`, `*_ENGRAM_DIR`, `*_ASSETS_DIR`, `*_PREPARED_DIR`, `*_SESSIONS_DIR`, `*_RUNTIME_CACHE_DIR` | `weights.hostPath.leader` / `.worker` | required | one root per node: `checkpoint/`, `engram-src/`, `ref/`, `data/` |
| `ENGRAM_ID`, `ENGRAM_REVISION` | `scripts/prepare-model.sh` pins | `deepseek-ai/DeepSeek-V4.1-Flash-1214@1589ebaa` | `engram-src/`, packed into `data/engram-r<rank>/` |
| `REF_TF_REV`, `REF_RECIPE_*`, `REF_PATCHES_REV` | `scripts/prepare-model.sh` pins | upstream's | `ref/tensorfold`, `ref/tools` |
| `TF_REPO`, `TF_REF`, `ZIG_*`, `BASE_IMAGE` | `scripts/image.env` | upstream's | the image tag |
| `SECCOMP_IO_URING` | — | — | not needed: the ranks are privileged (unconfined) |
| `VISION_ON_WORKER`, `VISION_AUTO_MARGIN_GIB`, `tools/vision/stage_vision_weights.py` | not ported (SYNC.md) | | the sidecar always runs in the leader pod (upstream's head node), so upstream's worker/auto placement and weight-staging tool for a separate vision host have no counterpart; `vision.idleUnloadS` stays 0 by default |
| `NFS_*`, `HEAD_NFS_*`, `LOG_*`, `STATE_DIR`, `CONTAINER_NAME` | not ported (SYNC.md) | | |