# Upstream sync

Derived from `MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks` (git remote
`upstream`, read-only). This repository started as a copy of it; the Docker
launcher was replaced by a Helm chart.

- **Pinned upstream ref:** `main` at `1035d44` (2026-12-23, v1.6.1; 134 engine
  patches, `zig/patches-upstream/0001`-`0135`, and 2 inputs patches in
  `zig/patches-inputs/`, which upstream's Dockerfile no longer applies).
- **Engine:** upstream [ashhart/TensorFold](https://github.com/ashhart/TensorFold)
  at `TF_REF` `83b5b7f1`; Zig 0.17.0 on `nvcr.io/nvidia/pytorch:26.07-py3`. The
  pins are in `scripts/image.env`, copied from upstream `scripts/config.sh`.
- **Image:** upstream publishes none (`publish-image.sh` has no `GHCR_IMAGE`), so
- **Image:** upstream publishes none (`publish-image.sh` has no `GHCR_IMAGE`), so
  this repo builds `ghcr.io/hcflabs/dsv41-flash-1214-tensorfold:dsv41-mul1-tp2-<hash>`
  from `zig/` unchanged (`scripts/build-image.sh`, `.github/workflows/image.yml`).
  The hash is upstream's `image_hash`, so the tag equals upstream's local tag
  `tensorfold-dsv41:dsv41-mul1-tp2-<hash>` for the same pins. Upstream's v1.6.0
  Dockerfile is multi-stage BuildKit (heredoc RUNs and cache mounts; Docker
  BuildKit is required), with Zig out of the runtime image.
- **Weights and reference pins:** in `scripts/prepare-model.sh`: the checkpoint
  `Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw` at `d6b31baf` (upstream's
  `MODEL_DIR` is a local folder; this pins its Hub revision); Engram
  `deepseek-ai/DeepSeek-V4.1-Flash-1214` `1589ebaa`; the reference tree
  `REF_TF_REV` `c4646171` + `REF_PATCHES_REV` `391d677b`, the generator scripts
  `REF_RECIPE_REV` `c2ff5c72` (jayleaton/deepseek-v41-tensorfold-spark).

## What is kept from upstream, unchanged

| Path | Use |
| --- | --- |
| `zig/Dockerfile`, `zig/patches-upstream/` (and `zig/patches-inputs/`) | the image build context |
| `chart/files/vision/` | upstream `tools/vision/`, the vision sidecar's code (a ConfigMap, mounted at `/vision`; runtime files only — `jpeg_recovery.py` is the truncated-JPEG subprocess helper the image processor loads from its parent; `test_image_processor.py` and `test_vision_cache.py` are upstream's CPU regression tests and do not ship) |
| `tools/` | client-side checks (`validate.py`, `smoke.py`, `bench.py`, `toolcheck.py`, `anthropiccheck.py`, ...): point them at the Service URL. `gpu_validate.sh`, `selftest.py` and the spill/KV-shard checks drive upstream's `start.sh` and do not apply here |
| `docs/upstream/` | upstream's README (and its `hero.webp`) and CHANGELOG, for reference |
| `CREDITS.md`, `NOTICE`, `LICENSE` | |

## Port

| Upstream | Here |
| --- | --- |
| `start.sh` rank 0 / rank 1 `docker run` | `chart/files/serve.sh`, one Deployment per rank (`hostNetwork`, privileged, `/dev/infiniband`), the same mount paths (`/model`, `/engram`, `/assets`, `/prepared`, `/sessions`, `/cache`) |
| `dsv41_engine_env` (both ranks and `aot-needs`) | `engine.*` and `engine.env`, rendered once and given to both ranks and the init container; CI diffs the rendered env against `chart/ci/upstream-engine-env.txt` (upstream's, every default) |
| the `dsv41-vision` container (`--gpus all --memory=6g`) | the leader pod's `vision` container, `127.0.0.1:18950` on the node (hostNetwork); rank 0 waits for its port |
| `scripts/prepare.sh` step 3 (local `MODEL_DIR`, rsync to the worker) | `scripts/prepare-model.sh` downloads the checkpoint on **both** nodes |
| `scripts/prepare.sh` step 4 (Engram download; pack both ranks on the head, rsync rank 1's) | `prepare-model.sh` downloads the shards on both nodes; the init container packs its own rank (`data/engram-r<rank>/`) |
| `scripts/generate_assets.sh` (token map, `rope.bin`, `sigs.json`, both ranks' AOT needs and cubins; synced to the worker) | the reference trees by `prepare-model.sh` (`ref/`); the rest in `chart/files/prepare.sh`, the `prepare` init container, on each node (`data/assets-ctx<CONTEXT>/`, same files on both) |
| `scripts/prepare.sh` step 2 (image) | `scripts/build-image.sh`, `image.yml` |
| `scripts/nodes.sh` link detection | given: `topology.fabric.*` (Ansible owns the link) |
| `MIN_AVAIL_GIB` check, `scripts/memguard.sh` | in `serve.sh`, inside the container |
| `--ulimit stack=67108864 --ulimit memlock=-1` | `serve.sh` raises both (privileged) |
| `FOREGROUND=1` supervision (either rank ending ends both) | `serve.sh`'s pair watch (`topology.pairWatch`): a heartbeat on each rank's link address; a rank ends when the peer it paired with restarts or is gone 60 s |
| rank 1 started first | either order: each rank waits for its peer `TF_TP_PLAN_TIMEOUT` (`engine.planTimeoutS`, 1800) |
| `$STATE_DIR/rank-secret`, copied to the worker | a Secret (`rankSecret.*`; generated once, kept across upgrades), mode 0400, `TF_RANK_SECRET_FILE=/run/secrets/tensorfold/rank-secret` |
| `API_KEY=1` key file | `auth.*` secret, written to `--api-key-file` one key a line |
| the `SPARK_ATTIC*` probe and per-rank `TF_CUDA_CARVEOUT_*` env (lend the GB10 display carveout from atticd to the KV pool) | `attic.*` + `serve.sh`: each rank probes its own node's atticd socket at launch (no ssh; the pod sits on the node) and exports `TF_CUDA_CARVEOUT_*` for the engine child when active. The socket dir and key file are mounted at upstream's paths whenever `attic.mode` is not "0". `auto` (default) skips a rank with no atticd; `1` fails fast; `0` disables it |
| the new `dsv41_engine_env` keys (`SESSION_MARKS`, `PREFILL_PIECES`, `PREFILL_DECODE_ROWS`, `SSE_PACE`) | `engine.sessions.marks`, `engine.env.<TF_*>` | the CI fixture (`chart/ci/upstream-engine-env.txt`) is regenerated from upstream's `scripts/config.sh`; `TF_DSV41_IMAGES=native` requires `TF_DSV41_OWN_PREFILL=1` is a render-time check |
| `THINKING_BUDGET_LOW/MEDIUM`, `LOOP_GUARD` (rank 0 `--thinking-budget-low/medium`, `--loop-guard`, 0106) | `serving.thinkingBudgetLow`, `.thinkingBudgetMedium`, `.loopGuard` | serve.sh appends the flags only when set; the chart defaults match upstream's (0, 0, off) |
| `POST_BOOT_GIB`, `SESSION_RESIDENT_GIB` (opt-in memory knobs) | `engine.postBootGiB`, `engine.sessions.residentGiB` | "" (unset) by default, matching upstream: the vars only reach the engine when the chart sets them; the CI fixture is unchanged |
| `PREFILL_OLDEST_PCT` (0099), `PREFILL_ROWS`, `LOOKUP_MAX_ROWS` (→ `TF_DSV41_MAX_ROWS`) | `engine.env.<TF_*>` | opt-in via `engine.env`; `TF_DSV41_PREFILL_ROWS` gets upstream's `check_prefill_rows` at render time (32-2048, multiple of 16; no `PF_4K` in this chart) |
| `VISION_WARMUP`, `VISION_EMBED_CACHE_MIB`, `VISION_MALLOC_TUNING` | `vision.warmup`, `.embedCacheMiB`, `.mallocTuning` | the sidecar's env/args: `--cache-mib`, `VISION_WARMUP=1`, and the `MALLOC_*` glibc settings; defaults match upstream (off/0, and `MALLOC_TUNING` on since v1.5.2) |
| `scripts/memguard.sh`'s `LC_ALL=C` fix (EPOCHREALTIME decimal separator) | `serve.sh` | the in-container guards export `LC_ALL=C` too |
| `generate_assets.sh` parallel rank-0/rank-1 `aot-needs` enumeration (`#288`) | `chart/files/prepare.sh` | both ranks enumerate concurrently, then cubins compile sequentially |
| `ENGINE_NCCL_TRIM`, `ENGINE_MALLOC_TUNING`, `ARENA`, `EX_STACKS`, `STREAM_LAZY` (v1.5.2 memory reclaim defaults), `GRAPHS_MAX` (24), `PROGRAMS_MAX` (64), optional `DRAFT_GRAPHS_MAX`, and `resolve_runtime_floors`' derived `PF_WS_FLOOR_GIB`/`GRAPH_FLOOR_GIB` | `engine.ncclTrim`, `.mallocTuning`, `.arena`, `.exStacks`, `.streamLazy`, `.graphsMax`, `.programsMax`, `.draftGraphsMax`, `.pfWsFloorGiB`, `.graphFloorGiB` | `_helpers.tpl` renders them exactly as upstream's `dsv41_engine_env` (the CI fixture carries the defaults) and re-derives the floors the way `resolve_runtime_floors` does; CI checks the derivation at `floorHardGiB` 3.2/3.4. Opt-outs drop the vars; explicit `NCCL_*` keys in `engine.env` win over the trim defaults |
| `MAX_TOKENS` default 262144 | `serving.maxTokens` default 262144 | upstream's v1.5.0 default (was 32768); the engine clamps it to the remaining context room |
| `VISION_IDLE_UNLOAD_S` (upstream's `60` default applies only to `VISION_ON_WORKER=1`, else `0`) and `VISION_PRELOAD=0` when it is nonzero | `vision.idleUnloadS` (default `0`: the sidecar runs in the leader pod, upstream's head node) | the sidecar's `--idle-unload-s` and the conditional `VISION_PRELOAD`; CI checks both |
| `VISION_ADAPTIVE_TOKENS` (v1.6.0 `#309`) | `vision.adaptiveTokens` | the sidecar's `--adaptive-tokens`: lowers per-image `vision_max_n_token` to fit `max_rows` instead of `too_many_rows` |
| vision sidecar `#284`/`f66b07a`/`0118` (streaming weight load into preallocated params + shard page-cache drop, segmented reply framing, monotonic idle clock, truncated-JPEG recovery) | `chart/files/vision/`, plus `jpeg_recovery.py` in the vision ConfigMap and its `items` mount | `jpeg_recovery.py` must sit at `/vision/jpeg_recovery.py`, the sibling path `image_processor.py` loads it from |
| 0111/0112 knobs `TF_TP_ROCE_EXT_VERBS`, `TF_TP_ROCE_INLINE`, `TF_DSV41_L2PF_SKIP_IX`, and `TF_DSV41_BOOT_TRACE` | `engine.env.<TF_*>` | pass-through; the first three get upstream `start.sh`'s render-time range checks |
| `PREPARED_ONLY`, `PREPARED_KEY` (0125/0126: prepared digest cache and prepared-only boot) | `engine.preparedOnly`, `.preparedKey` | `TF_DSV41_PREPARED_ONLY=1` in place of `TF_DSV41_PREPARED_WRITE=1`, optional `TF_DSV41_PREPARED_KEY` (64 hex), render-time checks; `serve.sh`/`prepare.sh` accept a prepared-only `/model` with `config.json` + `tokenizer.json`; `/root/.cache/tensorfold/file-digests` is mounted from `<state>/cache/file-digests` |
| `SESSION_DISK` (RAM-only toggle `#310`) | `engine.sessions.disk` | `TF_DSV41_SESSION_DISK`/`_GIB`/`_MIN` and the `/sessions` mount are dropped when false |
| `TOOL_GRAMMAR` and `TEMPERATURE`, `TOP_P`, `TOP_K`, `MIN_P` (`#312`) | `serving.toolGrammar`, `.temperature`, `.topP`, `.topK`, `.minP` | `TENSORFOLD_TOOL_GRAMMAR` on both ranks and the init container; rank 0 `--temperature`/`--top-p`/`--top-k`/`--min-p` when set; render-time checks mirror `start.sh` |
| `PREFILL_SHARE` (0119) and the opt-in 0130/0132 knobs `PF_MOE_FP8` (default 0), `PF_MOE_BF16_Y`, `PF_ROUTER_TC`, `PF_WS_KEEP`, `ENGRAM_WKV_FP8`, `CUDA_FUSE_DEC` | `engine.env.<TF_*>` | pass-through; `TF_DSV41_PREFILL_SHARE` gets upstream's render-time range check, `TF_DSV41_PF_MOE_FP8` default is in `engine.env` |
| vision solidity fixes from v1.6.0 (`#291` `backend="pread"` weight load, `#301` listen queue/low-memory cache guard, `#309` adaptive tokens) | `chart/files/vision/vision_encoder.py` | upstream's runtime file verbatim; `stage_vision_weights.py` is a standalone host tool and is not shipped |
| `scripts/memguard.sh` diagnostics (trigger/lowest/elapsed log fields, `/proc/meminfo` summary beside the process snapshot) | `serve.sh`'s in-container memguard | same meminfo summary and kill log; upstream's `docker kill` retry loop has no counterpart here (the guard signals the engine PID directly) |

Differences, on purpose:

- **`model.variant: derisked`** is not upstream's: it swaps the checkpoint for
  `Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw` (`f5258388`, same
  EXL3 mul1 2.92 bpw recipe, Blackfrost Research's DERISKED base). Its Engram
  shards are bit-identical to the base model's, so `engram-src/`, the packed
  tables and the assets are shared; the engine's weight-derived state
  (`/prepared`, `/sessions`, `/cache`) lives in `data/derisked/`, so the two
  variants never read each other's caches. Upstream's measurements do not cover it.
- **No NFS.** Each node has its own checkpoint, Engram shards and packed tables.
- **No link detection.** NCCL and the RoCE wire use `topology.fabric.rdmaDevice`
  (`TF_TP_ROCE_HCA`, `NCCL_IB_HCA`) and `gidIndex` as given, the same value on
  both nodes. Upstream's `probe_rails` (drop a twin rail that cannot reach the
  peer) has no counterpart; the Ansible playbook checks the link.
- **No seccomp profile.** Upstream passes `scripts/seccomp-io-uring.json`
  (Docker's default profile with io_uring allowed); the ranks here are
  privileged, so they run unconfined and io_uring is allowed.
- **The vision sidecar shares rank 0's GPU** (`NVIDIA_VISIBLE_DEVICES=all`, no
  `nvidia.com/gpu` request of its own), as upstream's two containers share it.
- **Not ported:** the prepared-state marker and "running config differs" check
  (a values change rolls the pods), `stop.sh`'s log saving (Kubernetes keeps
  container logs), the systemd unit, the `opt_*.sh` tuning loops, `port*.sh`,
  and upstream's Docker/SSH 2-Spark fleet scripts (`scripts/fleet-doctor.py`,
  `scripts/weights-integrity.py`, `scripts/hang-capture.sh`: they inspect
  `docker` containers and read `scripts/config.sh`/`nodes.sh`; this repo drives
  the cluster with `scripts/verify-dsv41.sh` and `scripts/smoke-dsv41.sh`).
  `start.sh`'s `wait_vision` early-exit log tailing has no counterpart either:
  the sidecar is its own container in the pod, so Kubernetes reports its exit
  and logs natively (rank 0 still waits `vision.waitSeconds` for the port).
  Upstream's `VISION_ON_WORKER=1/auto` placement and `VISION_AUTO_MARGIN_GIB`
  (and the `tools/vision/stage_vision_weights.py` staging tool for a separate
  vision host) have no counterpart: the sidecar is always the leader pod's
  vision container, upstream's head-node placement.
  `engine.env` and `serving.extraArgs` pass raw `TF_*` settings and serve flags
  through, but the chart does not check them.

## Syncing

```bash
git fetch upstream
git diff 1035d44 upstream/main --stat -- zig scripts/config.sh start.sh scripts/prepare.sh scripts/generate_assets.sh tools/vision
```

- `zig/**`: take it (`git checkout upstream/main -- zig`), then
  `scripts/image-tag.sh` gives the new tag. Build and push the image, set
  `image.tag`/`appVersion`.
- `tools/vision/**`: copy into `chart/files/vision/`.
- `scripts/config.sh` pins (`TF_REF`, Zig, base image, `ENGRAM_*`, `REF_*`):
  copy into `scripts/image.env` / `scripts/prepare-model.sh`.
- `dsv41_engine_env`: regenerate the fixture and fold new keys into
  `engine.env` (or `engine.*`):
  `bash -c 'source scripts/config.sh; dsv41_engine_env E; printf "%s\n" "${E[@]}"' > chart/ci/upstream-engine-env.txt`
  (bash 4+, on an upstream checkout, with no `scripts/local.sh` or `.env`).
- New settings or flags in `start.sh`: map them in `serve.sh`, `_helpers.tpl`,
  `values.yaml` and `ENVS.md`.
- Update the pinned ref above.

## Git remote and `gh`

```bash
git remote add upstream https://github.com/MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks.git
gh repo set-default hcflabs/K8s-DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks
```
