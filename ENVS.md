# Settings

Upstream settings (`scripts/config.sh`, `start.sh`) and their chart values.
Defaults are upstream's unless noted.

| Upstream | Chart value | Default | Reaches the engine as |
| --- | --- | --- | --- |
| `CONTEXT` | `serving.context` | 1048576 | rank 0 `--context`; `TF_DSV41_CONTEXT`; `rope.bin` rows and `data/assets-ctx<N>/` |
| `POOL_TOKENS` | `serving.pool` | 1572864 | `TF_DSV41_POOL_TOKENS` |
| `PARALLEL` | `serving.parallelRequests` | 4 | rank 0 `--parallel`; `TF_DSV41_SLOTS` |
| `MAX_TOKENS` | `serving.maxTokens` | 32768 | `--max-tokens` |
| `THINKING` | `serving.thinking` | true | `--no-thinking` when off |
| `REASONING_EFFORT` | `serving.reasoningEffort` | high | `--reasoning-effort` |
| `DRAFTS` | `serving.drafts` | true | `TF_DSV41_DRAFTS`, `_SLOT_DRAFTS`, `_SPEC_DRAFT`, `_DRAFT_GRAPHS`; rank 0 `--no-drafts` when off |
| `MODEL_DIR` (which checkpoint) | `model.variant` (+ `scripts/prepare-model.sh --variant`) | stock | `stock`: `checkpoint/`; `derisked`: `checkpoint-derisked/` (Mia-AiLab's DERISKED EXL3 v3 2.9 bpw) and its own `data/derisked/{prepared,sessions,cache}`; `TENSORFOLD_VARIANT` |
| `SERVED_NAME` | `model.servedName` | "" (`DeepSeek-V4.1-Flash-1214`, `-DERISKED` for derisked) | `--name` |
| `PORT` | `service.port` | 8888 | `--port` (`hostNetwork`: the leader node's port) |
| `HOST` | — | 0.0.0.0 | `--host` (fixed) |
| extra `./start.sh` args | `serving.extraArgs` | "" | appended to rank 0's serve command |
| `VISION` | `vision.enabled` | true | the leader pod's `vision` container; `TF_DSV41_VISION_ADDR` |
| `VISION_PORT`, `VISION_ADDR` | `vision.port` | 18950 | `--port` of the sidecar; `TF_DSV41_VISION_ADDR=127.0.0.1:<port>` |
| `VISION_MAX_IMAGES`, `VISION_MAX_ROWS` | `vision.maxImages`, `vision.maxRows` | 50, 40000 | the sidecar's `--max-images`/`--max-rows`; `TF_DSV41_VISION_MAX_IMAGES`/`_ROWS` |
| the sidecar's 60 s listen wait | `vision.waitSeconds` | 300 (here) | rank 0 waits for the port |
| `docker run --memory=6g` (sidecar) | `vision.resources` | `limits.memory: 6Gi` | |
| `COMM_BACKEND` | `engine.commBackend` | roce | `TF_COMM_BACKEND` |
| `GRAPHS` | `engine.graphs` | true | `TF_DSV41_GRAPHS` |
| `KV_SPLIT` | `engine.kvSplit` | 0 | `TF_DSV41_KV_SPLIT` |
| `EXPERT_TOPP`, `ADAPT_BYPASS` | `engine.expertTopp` | 0.85 | `TF_DSV41_EXPERT_TOPP`; `TF_DSV41_ADAPT_BYPASS` 0 (4 when `expertTopp` is "") unless set in `engine.env` |
| `FLOOR_GIB`, `FLOOR_HARD_GIB`, `SERVE_DIP_GIB` | `engine.floorGiB`, `.floorHardGiB`, `.serveDipGiB` | 3.5, 2.0, 2.0 | `TF_DSV41_FLOOR_GIB`, `_FLOOR_HARD_GIB`, `_SERVE_DIP_GIB` |
| `PLAN_TIMEOUT` | `engine.planTimeoutS` | 1800 | `TF_TP_PLAN_TIMEOUT` |
| `STALL_EXIT_S` | `engine.stallExitS` | 300 | `TF_DSV41_STALL_EXIT_S` |
| `SESSIONS`, `SESSION_SLOTS`, `SESSION_MARKS`, `SESSION_RAM_MIB`, `SESSION_DISK_GIB` | `engine.sessions.enabled`, `.slots`, `.marks`, `.ramMiB`, `.diskGiB` | true, 1, false, 256, 64 | `TF_DSV41_SESSIONS`, `_SESSION_SLOTS`, `_SESSION_MARKS`, `_SESSION_RAM_MIB`, `_SESSION_DISK_GIB` (`data/sessions` at `/sessions`; marks = 0090-0092 extra prompt snapshots at the system block and a rewind point) |
| every other `dsv41_engine_env` variable (`L2PF*`, `DSPARK_*`, `MARKOV_*`, `COPY_DRAFTER`, `COPY_FIRST`, `LOOKUP*`, `PREDICTION*`, `PREFILL_PIECES`, `PREFILL_DECODE_ROWS`, `SSE_PACE`, `PF_DENSE_FP8`, `DS_*`, `MHC_*`, `TF_TP_ROCE_*`, `NCCL_CUMEM_*`, ...) | `engine.env` (map, upstream's defaults; null drops a key) | see `values.yaml` | the same `TF_*` name, on both ranks and in the init container's AOT enumeration. Upstream's optional ones (`L2PF_DELAY_US`, `DRAFT_ALPHA`, `ROCE_CHUNKED_KB`, `TF_DSV41_DIAG`, `DEPTH`, `PROGRAMS_MAX` (0080: bound host program caches; unset = every program), ...) are added here by their `TF_*` name |
| fixed paths (`TF_DSV41_ASSETS`, `_ENGRAM_DIR`, `_PREPARED`, `_SESSION_DISK`, `_CALIB_DIR`, `TF_TP_KERNEL_IMAGE`) | — | upstream's | the same container paths as upstream's `docker -v` mounts |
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
| `NFS_*`, `HEAD_NFS_*`, `LOG_*`, `STATE_DIR`, `CONTAINER_NAME` | not ported (SYNC.md) | | |
