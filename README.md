# DeepSeek-V4.1-Flash-1214 on two DGX Sparks with TensorFold - Kubernetes/k3s

[![ci](https://github.com/hcflabs/K8s-DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks/actions/workflows/ci.yml/badge.svg)](https://github.com/hcflabs/K8s-DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks/actions/workflows/ci.yml)

A Helm chart, host scripts and an Ansible layer that run Mia's AI Lab recipe
[MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks](https://github.com/MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks)
on a k3s cluster instead of `./start.sh` and Docker:

- **Model:** [`Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw`](https://huggingface.co/Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw)
  (EXL3 1.7.1, `mul1` codebook, 2.92 bpw, ~198 GiB), with Engram's tables from
  the base model, 1,048,576 tokens a stream, a 2,097,152-token shared FP8 KV
  pool, tool calls, thinking on or off, DSpark drafts, OpenAI `prediction`
  copy-drafting, and **vision (up to 50 images) and video (`video_url`)**.
- **Uncensored choice:** `model.variant: derisked` serves
  [`Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw`](https://huggingface.co/Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw),
  the same quantization of Blackfrost Research's DERISKED weights (refusals
  removed by domain weight modification), as `DeepSeek-V4.1-Flash-1214-DERISKED`.
  Fetch it with `scripts/prepare-model.sh --variant derisked` (or `both`).
- **Engine:** upstream [ashhart/TensorFold](https://github.com/ashhart/TensorFold)
  (`83b5b7f1`, `dsv41-serve`, TP=2) with **upstream's 135 GB10/TP2 patches**
  (`zig/patches-upstream`, 0001-0136) baked into the image this repository builds, and the
  GPU vision/video sidecar (`dsv41-vision`) beside rank 0. The v1.6.1 sync also
  brings prepared-only boot (`engine.preparedOnly`), RAM-only sessions
  (`engine.sessions.disk`), tool-grammar and sampling defaults
  (`serving.toolGrammar`, `.temperature`/`.topP`/`.topK`/`.minP`), adaptive vision
  tokens (`vision.adaptiveTokens`), and patch 0136's whole and streamed parsing of
  well-formed unoffered DSML tool calls.
- **API:** OpenAI-compatible (and Anthropic Messages), model id
  `DeepSeek-V4.1-Flash-1214`, port 8888 on the leader.

Upstream reports ~64.5 tok/s for one stream, ~118 tok/s total for four, and
~3,000 tok/s prefill on the same hardware (`docs/upstream/README.md`).

## Layout

```
chart/                  the Helm chart (leader + worker Deployments, Service, Ingress)
chart/files/serve.sh    each rank's entrypoint (upstream start.sh's launch, memory guards, pair watch)
chart/files/prepare.sh  the init container (upstream prepare.sh's Engram pack, generate_assets.sh)
chart/files/vision/     the vision sidecar's code (upstream tools/vision)
zig/                    the image build context, from upstream, unchanged
scripts/prepare-model.sh   checkpoint, Engram shards and reference trees on both nodes, over SSH
scripts/build-image.sh  build the image on a Spark; push and/or import into k3s
scripts/image-tag.sh, image.env   the image's pins and tag (upstream image_hash)
scripts/verify-dsv41.sh read-only readiness report (weights, image, fabric, labels, pods, API)
scripts/smoke-dsv41.sh  /health, /v1/models, one chat reply
scripts/apply.sh        NVIDIA device plugin, then the chart
ansible/                bare Sparks -> k3s agents (fabric, runtime check, join)
tools/                  upstream's client checks (validate.py, bench.py, ...)
docs/upstream/          upstream's README and CHANGELOG, for reference
SYNC.md, ENVS.md        what was ported and how; every setting's chart value
```

## Requirements

- Two DGX Sparks joined to k3s as agents, labelled `node.tensorfold/rank=leader`
  and `=worker`, tainted `nvidia.com/gpu=present:NoSchedule`, the NVIDIA device
  plugin advertising `nvidia.com/gpu`.
- The direct ConnectX-7 link, addressed on both ends (both PCIe twins: upstream
  runs dual-rail RoCEv2), RoCE ACTIVE. You give its addresses, netdev, RoCE
  devices and GID index (upstream's Sparks use GID 3).
- Matched GPU clocks on both Sparks (upstream: `nvidia-smi -lgc 0,2200`).
- **Nothing else large on either GPU:** each rank holds ~99 GiB of weights plus
  ~2.62 GiB of KV pool, and `serve.sh` waits for 110 GiB available before it
  launches. Upstream leaves ~7.8-11.5 GiB free a Spark after load with the v1.5.2
  memory reclaim defaults, vision included.
- **Disk:** ~480 GiB on each node (checkpoint ~198 GiB, Engram shards ~189 GiB,
  the rank's packed tables ~94 GiB, assets), plus the engine's prepared cache and
  up to 64 GiB of sessions, plus ~30 GB for the image.
- **Docker BuildKit** (when building the image yourself): `zig/Dockerfile` is
  multi-stage with heredoc `RUN`s and cache mounts (the `image.yml` workflow
  builds it on GitHub's arm64 runner).

## Quick start

```bash
# 1. weights, Engram's shards and the reference trees on both nodes (resumable; hours the first time)
scripts/prepare-model.sh --models-dir /data/models admin@spark-1 admin@spark-2

# 2. the image (no published one upstream): on a Spark with nothing serving
scripts/build-image.sh --import admin@spark-1 --import admin@spark-2 admin@spark-1
#    or push it to ghcr: GHCR_TOKEN=... scripts/build-image.sh --push admin@spark-1
#    or: gh workflow run image.yml

# 3. the chart
cat > my-values.yaml <<'EOF'
topology:
  fabric: {masterAddr: 192.168.100.1, workerAddr: 192.168.100.2, interface: enp1s0f1np1,
           rdmaDevice: "rocep1s0f1,roceP2p1s0f1", gidIndex: 3}
weights:
  hostPath: {leader: /data/models/DeepSeek-V4.1-Flash-1214, worker: /data/models/DeepSeek-V4.1-Flash-1214}
auth: {apiKey: change-me}
# model: {variant: derisked}   # the uncensored checkpoint (prepare-model.sh --variant derisked)
EOF
scripts/apply.sh -f my-values.yaml

# 4. watch and check
kubectl get pods -n tensorfold -w
kubectl logs -n tensorfold deploy/dsv41-flash-1214-tensorfold-leader -c prepare -f
scripts/verify-dsv41.sh --leader admin@spark-1 --worker admin@spark-2 --leader-fabric-ip 192.168.100.1 \
  --worker-fabric-ip 192.168.100.2 --fabric-if enp1s0f1np1 --rdma-dev rocep1s0f1,roceP2p1s0f1 \
  --root /data/models/DeepSeek-V4.1-Flash-1214
API_KEY=change-me scripts/smoke-dsv41.sh
```

The first start of each pod packs its rank's Engram tables and compiles the
sm_121 Triton AOT cubins in the init container (on the GPU); later starts skip
both and load ~99 GiB of weights. Changing `serving.context` writes a new
`data/assets-ctx<N>/`; changing the pool, streams or drafts compiles the cubins
the new settings need. Each rank waits for its peer up to
`engine.planTimeoutS` (1800 s). When either rank fails or restarts, the pair
watch ends the other one too and Kubernetes restarts both.

The model thinks before it answers unless a request turns thinking off
(`reasoning_effort` defaults to `high`), so give replies enough `max_tokens`.

## Upgrading

The chart is released from GitHub Actions (`RELEASING.md`) to
`oci://ghcr.io/hcflabs/charts/dsv41-flash-1214-tensorfold`. Engine changes
come from upstream (`SYNC.md`): sync `zig/`, build the new image, set
`image.tag`, release.

## Credits

The recipe, its patches and the EXL3 quantization are Mia's AI Lab's; the
engine is Ash Hart's and the TensorFold contributors'. See `CREDITS.md` and
`NOTICE`. Licence: Apache-2.0.
