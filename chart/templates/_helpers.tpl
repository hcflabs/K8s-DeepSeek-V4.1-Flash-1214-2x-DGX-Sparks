{{- define "dsv41.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "dsv41.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "dsv41.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/name: {{ include "dsv41.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: dsv41-flash-1214-tensorfold
{{- end -}}

{{- define "dsv41.selectorLabels" -}}
app.kubernetes.io/name: {{ include "dsv41.name" .root }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "dsv41.image" -}}
{{- if .Values.image.digest -}}
{{- printf "%s:%s@%s" .Values.image.repository .Values.image.tag .Values.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag -}}
{{- end -}}
{{- end -}}

{{/* Secret holding the API keys, or empty when /v1 is unauthenticated. */}}
{{- define "dsv41.authSecretName" -}}
{{- if .Values.auth.existingSecret -}}
{{- .Values.auth.existingSecret -}}
{{- else if or .Values.auth.apiKey .Values.auth.apiKeys -}}
{{- printf "%s-api-key" (include "dsv41.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/* Secret holding the ranks' shared key (TF_RANK_SECRET_FILE). */}}
{{- define "dsv41.rankSecretName" -}}
{{- default (printf "%s-rank-secret" (include "dsv41.fullname" .)) .Values.rankSecret.existingSecret -}}
{{- end -}}

{{/* "1"/"0" from a boolean-ish value. */}}
{{- define "dsv41.bool" -}}
{{- ternary "1" "0" (has (toString . | lower) (list "true" "1")) -}}
{{- end -}}

{{/* A value as a string, or "" when unset (null or ""); 0 stays "0". */}}
{{- define "dsv41.optional" -}}
{{- if not (kindIs "invalid" .) }}{{ toString . }}{{ end -}}
{{- end -}}

{{/* model.variant's checkpoint folder, engine-state folder and default served name. */}}
{{- define "dsv41.ckptSub" -}}
{{- ternary "checkpoint-derisked" "checkpoint" (eq .Values.model.variant "derisked") -}}
{{- end -}}
{{- define "dsv41.stateSub" -}}
{{- ternary "data/derisked" "data" (eq .Values.model.variant "derisked") -}}
{{- end -}}
{{- define "dsv41.servedName" -}}
{{- .Values.model.servedName | default (ternary "DeepSeek-V4.1-Flash-1214-DERISKED" "DeepSeek-V4.1-Flash-1214" (eq .Values.model.variant "derisked")) -}}
{{- end -}}

{{/* Where a rank's derived inputs live under the node's root (weights.hostPath.*). */}}
{{- define "dsv41.assetsSub" -}}
{{- printf "data/assets-ctx%d" (int .Values.serving.context) -}}
{{- end -}}

{{/* Upstream start.sh's checks on the settings, at render time. */}}
{{- define "dsv41.validate" -}}
{{- $s := .Values.serving -}}
{{- $ctx := int $s.context -}}
{{- if or (lt $ctx 1) (gt $ctx 1048576) }}{{ fail (printf "serving.context is 1 to 1048576 (the model's window), not %v" $s.context) }}{{ end }}
{{- $p := int $s.parallelRequests -}}
{{- if or (lt $p 1) (gt $p 16) }}{{ fail (printf "serving.parallelRequests is 1 to 16, not %v" $s.parallelRequests) }}{{ end }}
{{- if lt (int $s.pool) 1 }}{{ fail (printf "serving.pool is a positive integer, not %v" $s.pool) }}{{ end }}
{{- if lt (int $s.maxTokens) 1 }}{{ fail (printf "serving.maxTokens is a positive integer, not %v" $s.maxTokens) }}{{ end }}
{{- with $s.reasoningEffort }}{{ if not (has . (list "low" "medium" "high" "xhigh")) }}{{ fail (printf "serving.reasoningEffort is low, medium, high, xhigh or empty, not %s" .) }}{{ end }}{{ end }}
{{- if not (has (toString .Values.model.variant) (list "stock" "derisked")) }}{{ fail (printf "model.variant is stock or derisked, not %v" .Values.model.variant) }}{{ end }}
{{- if not (has (toString .Values.engine.kvSplit) (list "0" "1")) }}{{ fail "engine.kvSplit is 0 or 1" }}{{ end }}
{{- $a := default dict .Values.attic -}}
{{- $atticMode := default "auto" (toString $a.mode) -}}
{{- if not (has $atticMode (list "auto" "0" "1")) }}{{ fail (printf "attic.mode is auto, 1 or 0, not %s" $atticMode) }}{{ end }}
{{- $amib := default "auto" (toString $a.mib) -}}
{{- if and (ne $amib "auto") (not (regexMatch "^[1-9][0-9]*$" $amib)) }}{{ fail "attic.mib must be auto or a positive integer" }}{{ end -}}
{{- if and (ne $amib "auto") (ne (mod (int $amib) 2) 0) }}{{ fail "attic.mib must be a positive even number of MiB (multiples of 2)" }}{{ end }}
{{- if not (regexMatch "^[1-9][0-9]*$" (default "2044" (toString $a.maxMiB))) }}{{ fail "attic.maxMiB must be a positive integer" }}{{ end }}
{{- /* upstream start.sh: IMAGES_MODE=native requires OWN_PREFILL=1 */ -}}
{{- $images := default "native" (toString (.Values.engine.env.TF_DSV41_IMAGES)) -}}
{{- $ownPrefill := toString (.Values.engine.env.TF_DSV41_OWN_PREFILL) -}}
{{- if and (eq $images "native") (eq $ownPrefill "0") }}{{ fail "TF_DSV41_IMAGES=native requires TF_DSV41_OWN_PREFILL=1 (upstream's check)" }}{{ end -}}
{{- /* upstream check_prefill_rows (no PF_4K in this chart): 32-2048, multiple of 16 */ -}}
{{- $pr := get .Values.engine.env "TF_DSV41_PREFILL_ROWS" -}}
{{- if and (not (kindIs "invalid" $pr)) (ne (toString $pr) "") (or (not (regexMatch "^[1-9][0-9]{1,3}$" (toString $pr))) (lt (int $pr) 32) (gt (int $pr) 2048) (ne (mod (int $pr) 16) 0)) }}{{ fail "engine.env.TF_DSV41_PREFILL_ROWS must be a multiple of 16 from 32 to 2048 (upstream check_prefill_rows)" }}{{ end -}}
{{- end -}}

{{/*
The engine's variables, both ranks alike: upstream config.sh's dsv41_engine_env.
The values the chart sets first, then engine.env over them (null drops a key).
Returns YAML of a map; callers render it sorted with dsv41.envList.
*/}}
{{- define "dsv41.engineEnv" -}}
{{- $v := .Values -}}
{{- $s := $v.serving -}}
{{- $e := $v.engine -}}
{{- $drafts := include "dsv41.bool" $s.drafts -}}
{{- $m := dict
  "TF_EXPERIMENTAL" "deepseek"
  "TF_TP_WORLD" "2"
  "TF_COMM_BACKEND" (toString $e.commBackend)
  "TF_DSV41_ASSETS" "/assets"
  "TF_DSV41_ENGRAM_DIR" "/engram"
  "TF_DSV41_PREPARED" "/prepared"
  "TF_DSV41_PREPARED_WRITE" "1"
  "TF_DSV41_CONTEXT" (toString (int $s.context))
  "TF_DSV41_POOL_TOKENS" (toString (int $s.pool))
  "TF_DSV41_SLOTS" (toString (int $s.parallelRequests))
  "TF_DSV41_DRAFTS" $drafts
  "TF_DSV41_SLOT_DRAFTS" $drafts
  "TF_DSV41_SPEC_DRAFT" $drafts
  "TF_DSV41_DRAFT_GRAPHS" $drafts
  "TF_DSV41_GRAPHS" (include "dsv41.bool" $e.graphs)
  "TF_DSV41_KV_SPLIT" (toString $e.kvSplit)
  "TF_DSV41_SESSIONS" (include "dsv41.bool" $e.sessions.enabled)
  "TF_DSV41_SESSION_SLOTS" (toString $e.sessions.slots)
  "TF_DSV41_SESSION_RAM_MIB" (toString $e.sessions.ramMiB)
  "TF_DSV41_SESSION_MARKS" (include "dsv41.bool" $e.sessions.marks)
  "TF_DSV41_SESSION_DISK" "/sessions"
  "TF_DSV41_SESSION_DISK_GIB" (toString $e.sessions.diskGiB)
  "TF_DSV41_CALIB_DIR" "/cache/calib"
  "TF_DSV41_FLOOR_GIB" (toString $e.floorGiB)
  "TF_DSV41_FLOOR_HARD_GIB" (toString $e.floorHardGiB)
  "TF_DSV41_STALL_EXIT_S" (toString $e.stallExitS)
  "TF_TP_PLAN_TIMEOUT" (toString $e.planTimeoutS)
  "TF_TP_KERNEL_IMAGE" "/opt/tensorfold/share/tp_mailbox.fatbin"
  "HF_HUB_OFFLINE" "1"
-}}
{{- with include "dsv41.optional" $e.serveDipGiB }}{{ $_ := set $m "TF_DSV41_SERVE_DIP_GIB" . }}{{ end -}}
{{- with include "dsv41.optional" $e.postBootGiB }}{{ $_ := set $m "TF_DSV41_POST_BOOT_GIB" . }}{{ end -}}
{{- with include "dsv41.optional" $e.sessions.residentGiB }}{{ $_ := set $m "TF_DSV41_SESSION_RESIDENT_GIB" . }}{{ end -}}
{{- with include "dsv41.optional" $e.expertTopp }}
{{- $_ := set $m "TF_DSV41_EXPERT_TOPP" . }}
{{- $_ := set $m "TF_DSV41_ADAPT_BYPASS" "0" }}
{{- else }}
{{- $_ := set $m "TF_DSV41_ADAPT_BYPASS" "4" }}
{{- end -}}
{{- if $v.vision.enabled }}
{{- $_ := set $m "TF_DSV41_VISION_ADDR" (printf "127.0.0.1:%d" (int $v.vision.port)) }}
{{- $_ := set $m "TF_DSV41_VISION_MAX_IMAGES" (toString $v.vision.maxImages) }}
{{- $_ := set $m "TF_DSV41_VISION_MAX_ROWS" (toString $v.vision.maxRows) }}
{{- end -}}
{{- range $k, $val := (default dict $e.env) }}
{{- if kindIs "invalid" $val }}
{{- if ne $k "TF_DSV41_ADAPT_BYPASS" }}{{ $_ := unset $m $k }}{{ end }}{{/* its null keeps the derived value */}}
{{- else }}
{{- $_ := set $m $k (toString $val) }}
{{- end }}
{{- end -}}
{{- toYaml $m -}}
{{- end -}}

{{/* A map (YAML) as env entries, sorted by name. */}}
{{- define "dsv41.envList" -}}
{{- $m := fromYaml . -}}
{{- range $k := keys $m | sortAlpha }}
- {name: {{ $k }}, value: {{ get $m $k | toString | quote }}}
{{- end }}
{{- end -}}

{{/* Per-rank container environment. Args: dict "root" . "rank" 0|1 */}}
{{- define "dsv41.env" -}}
{{- $v := .root.Values -}}
{{- $f := $v.topology.fabric -}}
{{- $s := $v.serving -}}
{{- $gid := required "topology.fabric.gidIndex is required (the RoCE v2 IPv4 GID index)" (include "dsv41.optional" $f.gidIndex) -}}
{{- include "dsv41.envList" (include "dsv41.engineEnv" .root) }}
- {name: TF_TP_RANK, value: {{ .rank | quote }}}
- {name: TF_TP_MASTER, value: {{ required "topology.fabric.masterAddr is required" $f.masterAddr | quote }}}
- {name: TF_TP_PORT, value: {{ $f.port | quote }}}
- {name: TF_TP_DEVICE, value: "0"}
- {name: TF_TP_ROCE_HCA, value: {{ required "topology.fabric.rdmaDevice is required" $f.rdmaDevice | quote }}}
- {name: TF_RANK_SECRET_FILE, value: "/run/secrets/tensorfold/rank-secret"}
- {name: NCCL_SOCKET_IFNAME, value: {{ required "topology.fabric.interface is required" $f.interface | quote }}}
- {name: NCCL_IB_HCA, value: {{ $f.rdmaDevice | quote }}}
- {name: NCCL_IB_GID_INDEX, value: {{ $gid | quote }}}
{{- with $v.nccl.debug }}
- {name: NCCL_DEBUG, value: {{ . | quote }}}
{{- end }}
{{- with $v.nccl.debugSubsys }}
- {name: NCCL_DEBUG_SUBSYS, value: {{ . | quote }}}
{{- end }}
{{- /* serve.sh's own settings */}}
- {name: TENSORFOLD_NODE_RANK, value: {{ .rank | quote }}}
- {name: TENSORFOLD_API_PORT, value: {{ $v.service.port | quote }}}
- {name: TENSORFOLD_SERVED_MODEL_NAME, value: {{ include "dsv41.servedName" .root | quote }}}
- {name: TENSORFOLD_VARIANT, value: {{ $v.model.variant | quote }}}
- {name: TENSORFOLD_CONTEXT, value: {{ int $s.context | quote }}}
- {name: TENSORFOLD_PARALLEL, value: {{ int $s.parallelRequests | quote }}}
- {name: TENSORFOLD_MAX_TOKENS, value: {{ int $s.maxTokens | quote }}}
- {name: TENSORFOLD_THINKING, value: {{ include "dsv41.bool" $s.thinking | quote }}}
- {name: TENSORFOLD_DRAFTS, value: {{ include "dsv41.bool" $s.drafts | quote }}}
- {name: TENSORFOLD_REASONING_EFFORT, value: {{ $s.reasoningEffort | default "" | quote }}}
- {name: TENSORFOLD_THINKING_BUDGET_LOW, value: {{ $s.thinkingBudgetLow | default 0 | int | quote }}}
- {name: TENSORFOLD_THINKING_BUDGET_MEDIUM, value: {{ $s.thinkingBudgetMedium | default 0 | int | quote }}}
- {name: TENSORFOLD_LOOP_GUARD, value: {{ include "dsv41.bool" $s.loopGuard | quote }}}
- {name: TENSORFOLD_EXTRA_ARGS, value: {{ $s.extraArgs | default "" | quote }}}
- {name: TENSORFOLD_VISION, value: {{ include "dsv41.bool" $v.vision.enabled | quote }}}
- {name: TENSORFOLD_VISION_PORT, value: {{ $v.vision.port | quote }}}
- {name: TENSORFOLD_VISION_WAIT_S, value: {{ $v.vision.waitSeconds | quote }}}
- {name: TENSORFOLD_MASTER_ADDR, value: {{ $f.masterAddr | quote }}}
- {name: TENSORFOLD_WORKER_ADDR, value: {{ include "dsv41.optional" $f.workerAddr | quote }}}
- {name: TENSORFOLD_PAIR_WATCH_PORT, value: {{ $v.topology.pairWatch.port | quote }}}
- {name: TENSORFOLD_PAIR_WATCH_S, value: {{ $v.topology.pairWatch.seconds | quote }}}
- {name: TENSORFOLD_MIN_AVAIL_GIB, value: {{ $v.memory.minAvailGiB | quote }}}
- {name: TENSORFOLD_MIN_AVAIL_WAIT_S, value: {{ $v.memory.minAvailWaitS | quote }}}
- {name: TENSORFOLD_MEMGUARD_GIB, value: {{ $v.memory.guardGiB | quote }}}
- {name: TENSORFOLD_MEMGUARD_HOLD_S, value: {{ $v.memory.guardHoldS | quote }}}
- {name: TENSORFOLD_MEMGUARD_HARD_GIB, value: {{ $v.memory.guardHardGiB | quote }}}
{{- if ne (toString $v.attic.mode) "0" }}
- {name: TENSORFOLD_ATTIC_MODE, value: {{ default "auto" (toString $v.attic.mode) | quote }}}
- {name: TENSORFOLD_ATTIC_MIB, value: {{ default "auto" (toString $v.attic.mib) | quote }}}
- {name: TENSORFOLD_ATTIC_MAX_MIB, value: {{ default "2044" (toString $v.attic.maxMiB) | quote }}}
{{- end }}
{{- if eq (int .rank) 0 }}
{{- with (include "dsv41.authSecretName" .root) }}
- name: TENSORFOLD_API_KEYS
  valueFrom:
    secretKeyRef:
      name: {{ . }}
      key: {{ if $v.auth.existingSecret }}{{ $v.auth.existingSecretKey }}{{ else }}token{{ end }}
{{- end }}
{{- end }}
{{- with $s.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Pod spec shared by both ranks. Args: dict "root" . "rank" 0|1 "component" leader|worker */}}
{{- define "dsv41.podSpec" -}}
{{- $v := .root.Values -}}
{{- $isLeader := eq (int .rank) 0 -}}
{{- include "dsv41.validate" .root -}}
{{- if and (gt (int $v.topology.pairWatch.seconds) 0) (not $v.topology.fabric.workerAddr) }}{{ fail "topology.fabric.workerAddr is required (the pair watch's heartbeat; topology.pairWatch.seconds=0 turns it off)" }}{{ end -}}
{{- $root := required (printf "weights.hostPath.%s is required" (ternary "leader" "worker" $isLeader)) (ternary $v.weights.hostPath.leader $v.weights.hostPath.worker $isLeader) -}}
{{- $engram := printf "data/engram-r%d" (int .rank) -}}
enableServiceLinks: false
hostNetwork: true
dnsPolicy: ClusterFirstWithHostNet
{{- with $v.runtimeClassName }}
runtimeClassName: {{ . }}
{{- end }}
{{- with $v.imagePullSecrets }}
imagePullSecrets:
{{ toYaml . | indent 2 }}
{{- end }}
# The engine drains for TF_DRAIN_S (20 s) on SIGTERM; give it time to free the GPU.
terminationGracePeriodSeconds: 60
nodeSelector:
  {{ $v.topology.rankLabels.key }}: {{ ternary $v.topology.rankLabels.leader $v.topology.rankLabels.worker $isLeader | quote }}
tolerations:
  - {{ toYaml $v.topology.gpuToleration | nindent 4 | trim }}
{{- if $v.prepare.enabled }}
initContainers:
  - name: prepare
    image: {{ include "dsv41.image" .root | quote }}
    imagePullPolicy: {{ $v.image.pullPolicy }}
    command: [bash, /etc/tensorfold/prepare.sh]
    env:
      {{- include "dsv41.envList" (include "dsv41.engineEnv" .root) | nindent 6 }}
      - {name: TENSORFOLD_NODE_RANK, value: {{ .rank | quote }}}
      - {name: TENSORFOLD_ROOT, value: "/models"}
      - {name: TENSORFOLD_ENGRAM_SUB, value: {{ $engram | quote }}}
      - {name: TENSORFOLD_CHECKPOINT_SUB, value: {{ include "dsv41.ckptSub" .root | quote }}}
      - {name: TENSORFOLD_STATE_SUB, value: {{ include "dsv41.stateSub" .root | quote }}}
      - {name: TENSORFOLD_CONTEXT, value: {{ int $v.serving.context | quote }}}
      - {name: TENSORFOLD_MIN_FREE_GIB, value: {{ $v.prepare.minFreeGiB | quote }}}
      - {name: HOME, value: /tmp}
    resources:
      {{- $pr := deepCopy (default dict $v.prepare.resources) }}
      {{- $_ := set $pr "limits" (merge (default dict $pr.limits) (dict "nvidia.com/gpu" 1)) }}
      {{- toYaml $pr | nindent 6 }}
    securityContext:
      privileged: true
    volumeMounts:
      - {name: models, mountPath: /models}
      # upstream generate_assets.sh's docker -v mounts, at the same paths
      - {name: models, mountPath: /model, subPath: {{ include "dsv41.ckptSub" .root }}, readOnly: true}
      - {name: models, mountPath: /assets, subPath: {{ include "dsv41.assetsSub" .root }}}
      - {name: models, mountPath: /ref, subPath: ref/tensorfold, readOnly: true}
      - {name: models, mountPath: /tools, subPath: ref/tools, readOnly: true}
      - {name: serve, mountPath: /etc/tensorfold}
      - {name: tmp, mountPath: /tmp}
{{- end }}
containers:
  - name: tensorfold
    image: {{ include "dsv41.image" .root | quote }}
    imagePullPolicy: {{ $v.image.pullPolicy }}
    command: [bash, /etc/tensorfold/serve.sh]
{{- if $isLeader }}
    ports:
      - {name: http, containerPort: {{ $v.service.port }}}
{{- end }}
    env:
{{ include "dsv41.env" . | indent 6 }}
    resources:
{{ toYaml $v.resources | indent 6 }}
    securityContext:
      privileged: true
    volumeMounts:
      # upstream start.sh's docker -v mounts, at the same paths
      - {name: models, mountPath: /model, subPath: {{ include "dsv41.ckptSub" .root }}, readOnly: true}
      - {name: models, mountPath: /engram, subPath: {{ $engram }}, readOnly: true}
      - {name: models, mountPath: /assets, subPath: {{ include "dsv41.assetsSub" .root }}, readOnly: true}
      # weights-specific engine state: one set per model.variant
      - {name: models, mountPath: /prepared, subPath: {{ include "dsv41.stateSub" .root }}/prepared}
      - {name: models, mountPath: /sessions, subPath: {{ include "dsv41.stateSub" .root }}/sessions}
      - {name: models, mountPath: /cache, subPath: {{ include "dsv41.stateSub" .root }}/cache}
{{- if ne (toString $v.attic.mode) "0" }}
      # spark-attic (upstream start.sh): the host's atticd socket and key
      - {name: attic, mountPath: /run/spark-attic}
      - {name: attic-key, mountPath: /etc/spark-attic/key, readOnly: true}
{{- end }}
      - {name: rank-secret, mountPath: /run/secrets/tensorfold, readOnly: true}
      - {name: serve, mountPath: /etc/tensorfold}
      - {name: rdma, mountPath: /dev/infiniband}
      - {name: shm, mountPath: /dev/shm}
      - {name: run, mountPath: /run/tensorfold}
{{- if $isLeader }}
    startupProbe:
      httpGet: {path: /health, port: http}
{{ toYaml $v.probes.startup | indent 6 }}
    livenessProbe:
      httpGet: {path: /health, port: http}
{{ toYaml $v.probes.liveness | indent 6 }}
    readinessProbe:
      httpGet: {path: /health, port: http}
{{ toYaml $v.probes.readiness | indent 6 }}
{{- end }}
{{- if and $isLeader $v.vision.enabled }}
  # upstream start.sh's dsv41-vision container: DeepSeek's reference ViT + aligner on
  # the GPU, PyAV for video frames, on the node's loopback (hostNetwork) for rank 0
  - name: vision
    image: {{ include "dsv41.image" .root | quote }}
    imagePullPolicy: {{ $v.image.pullPolicy }}
    command: [python3, /vision/vision_encoder.py, --model, /model, --host, 127.0.0.1,
              --port, {{ $v.vision.port | quote }}, --max-images, {{ $v.vision.maxImages | quote }},
              --max-rows, {{ $v.vision.maxRows | quote }}, --cache-mib, {{ $v.vision.embedCacheMiB | default 0 | int | quote }}]
    env:
      - {name: VISION_PRELOAD, value: "1"}
{{- if $v.vision.warmup }}
      - {name: VISION_WARMUP, value: "1"}
{{- end }}
{{- if $v.vision.mallocTuning }}
      - {name: MALLOC_ARENA_MAX, value: "2"}
      - {name: MALLOC_MMAP_THRESHOLD_, value: "131072"}
      - {name: MALLOC_TRIM_THRESHOLD_, value: "131072"}
{{- end }}
      # the GPU rank 0 was given: the sidecar asks for none of its own
      - {name: NVIDIA_VISIBLE_DEVICES, value: all}
      - {name: NVIDIA_DRIVER_CAPABILITIES, value: "compute,utility"}
      - {name: HF_HUB_OFFLINE, value: "1"}
    {{- with $v.vision.resources }}
    resources:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    volumeMounts:
      - {name: models, mountPath: /model, subPath: {{ include "dsv41.ckptSub" .root }}, readOnly: true}
      - {name: vision, mountPath: /vision, readOnly: true}
{{- end }}
volumes:
  - name: models
    hostPath:
      path: {{ $root | quote }}
      type: Directory
  - name: serve
    configMap:
      name: {{ include "dsv41.fullname" .root }}-serve
  - name: rank-secret
    secret:
      secretName: {{ include "dsv41.rankSecretName" .root }}
      defaultMode: 0400
      items:
        - key: {{ $v.rankSecret.existingSecretKey | default "rank-secret" }}
          path: rank-secret
{{- if and $isLeader $v.vision.enabled }}
  - name: vision
    configMap:
      name: {{ include "dsv41.fullname" .root }}-vision
      items:
        - {key: vision_encoder.py, path: vision_encoder.py}
        - {key: video_frames.py, path: video_frames.py}
        - {key: inference-config.json, path: inference/config.json}
        - {key: inference-image_processor.py, path: inference/image_processor.py}
        - {key: inference-vision.py, path: inference/vision.py}
{{- end }}
  - name: rdma
    hostPath:
      path: /dev/infiniband
      type: Directory
  - name: shm
    emptyDir:
      medium: Memory
      sizeLimit: {{ $v.shm.sizeLimit }}
  - name: run
    emptyDir:
      medium: Memory
      sizeLimit: 1Mi
{{- if ne (toString $v.attic.mode) "0" }}
  - name: attic
    hostPath:
      path: /run/spark-attic
      type: DirectoryOrCreate
  - name: attic-key
    hostPath:
      path: /etc/spark-attic/key
      type: FileOrCreate
{{- end }}
{{- if $v.prepare.enabled }}
  - name: tmp
    emptyDir:
      sizeLimit: 20Gi
{{- end }}
{{- end -}}
