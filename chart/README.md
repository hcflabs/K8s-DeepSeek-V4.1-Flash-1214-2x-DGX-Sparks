# dsv41-flash-1214-tensorfold chart

Serves DeepSeek-V4.1-Flash-1214 (EXL3 1.7.1 mul1, 2.92 bpw, 1M tokens a stream,
a 2M-token shared FP8 KV pool, vision and video, DSpark drafts) tensor-parallel
(TP=2) across two DGX Spark nodes with upstream TensorFold and Mia's AI Lab
GB10/TP2 patches: a leader Deployment (rank 0, `tensorfold-dsv41 serve`, the API
on `:8888`, plus the `vision` sidecar) and a worker Deployment (rank 1,
`tf-dsv41 follow`). Both are `hostNetwork` and privileged (RoCE).

Each pod first runs the `prepare` init container on the node's GPU: it checks
the checkpoint, packs the rank's Engram tables (~94 GiB), and writes the runtime
assets (Engram token map, `rope.bin`, `sigs.json`, the sm_121 Triton AOT cubins
both ranks need under this release's engine settings), all skipped when done.

Prerequisites: both nodes joined with the rank labels and GPU taint, the link
up, `scripts/prepare-model.sh` run for both nodes, the image built
(`scripts/build-image.sh` or the image workflow), and the NVIDIA device plugin.
See the top-level README.

Resources are named `<release>-dsv41-flash-1214-tensorfold-*` unless the release
name already contains `dsv41-flash-1214-tensorfold` or `fullnameOverride` is set.

## Install

```bash
helm upgrade --install dsv41-flash-1214-tensorfold ./chart -n tensorfold --create-namespace -f my-values.yaml
# or, released:
helm upgrade --install dsv41-flash-1214-tensorfold oci://ghcr.io/hcflabs/charts/dsv41-flash-1214-tensorfold \
  --version <version> -n tensorfold --create-namespace -f my-values.yaml
```

k3s helm-controller:

```yaml
apiVersion: helm.cattle.io/v1
kind: HelmChart
metadata:
  name: dsv41-flash-1214-tensorfold
  namespace: kube-system
spec:
  chart: oci://ghcr.io/hcflabs/charts/dsv41-flash-1214-tensorfold
  version: <version>
  targetNamespace: tensorfold
  createNamespace: true
  valuesContent: |-
    topology:
      fabric: {masterAddr: <leader-ip>, workerAddr: <worker-ip>, interface: <netdev>, rdmaDevice: <dev0,dev1>, gidIndex: <n>}
    weights:
      hostPath: {leader: <root>, worker: <root>}
```

The rank secret is generated on first install and looked up on upgrades. Tools
that render without cluster access (helm-controller does have it; `helm
template` does not) get a new one each render: set `rankSecret.existingSecret`
to a Secret you manage (`head -c 32 /dev/urandom | base64`, key `rank-secret`)
for GitOps.

## Model variant

`model.variant: stock` (default) serves upstream's checkpoint from `checkpoint/`;
`derisked` serves Mia-AiLab's DERISKED EXL3 build (the uncensored choice) from
`checkpoint-derisked/`, as `DeepSeek-V4.1-Flash-1214-DERISKED`, with its own
engine state in `data/derisked/`. Engram tables and assets are shared. Fetch it
with `scripts/prepare-model.sh --variant derisked` (or `both`, to switch by a
values change).

## Required values

`topology.fabric.masterAddr`, `.workerAddr`, `.interface`, `.rdmaDevice`,
`.gidIndex` and `weights.hostPath.leader` / `.worker`. Rendering fails without
them, and on settings upstream's `start.sh` refuses (`serving.context` above
1048576, `parallelRequests` above 16, a non-positive `pool` or `maxTokens`, an
unknown `reasoningEffort`). `values.yaml` documents every key; `ENVS.md` maps
them to upstream's settings.

## Engine settings

`engine.env` holds every variable of upstream's `dsv41_engine_env` with
upstream's defaults; the chart's own values (`serving.*`, `engine.*`,
`vision.*`) set the rest. The rendered set goes to both ranks and to the init
container, whose AOT enumeration must see the serving environment. Override a
key in `engine.env`, or set it to `null` to drop it.

`engine.preparedOnly: true` boots from verified `/prepared` images and
`manifest.json` without raw checkpoint shards; `engine.sessions.disk: false`
keeps sessions RAM-only and omits the `/sessions` mount. See `SYNC.md` and
`ENVS.md` for the full sync mapping.

## Memory

A Spark's GPU shares its memory with the host; a rank that takes it all
freezes the node. `serve.sh` refuses to launch below `memory.minAvailGiB` (110)
and kills the engine when MemAvailable stays under `memory.guardGiB` (2.0); the
engine keeps its own floors (`engine.floorGiB` 3.5, `.floorHardGiB` 2.0, and the
derived `pfWsFloorGiB`/`graphFloorGiB`), and upstream's memory reclaim defaults
(`engine.mallocTuning`, `.ncclTrim`, `.arena`, `.exStacks`, `.streamLazy`,
`graphsMax` 24, `programsMax` 64) are on. Do
not set a memory limit on the engine (it is killed while loading).
