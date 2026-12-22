{{/*
Expand the name of the chart.
*/}}
{{- define "falkordb.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "falkordb.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "falkordb.labels" -}}
helm.sh/chart: {{ include "falkordb.chart" . }}
{{ include "falkordb.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Common annotations
*/}}
{{- define "falkordb.annotations" -}}
{{ include "kblib.helm.resourcePolicy" . }}
{{ include "falkordb.apiVersion" . }}
apps.kubeblocks.io/skip-immutable-check: "true"
{{- end }}

{{/*
API version annotation
*/}}
{{- define "falkordb.apiVersion" -}}
kubeblocks.io/crd-api-version: apps.kubeblocks.io/v1
{{- end }}

{{/*
Selector labels
*/}}
{{- define "falkordb.selectorLabels" -}}
app.kubernetes.io/name: {{ include "falkordb.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Define falkordb component definition regular expression name prefix
*/}}
{{- define "falkordb.cmpdRegexpPattern" -}}
^falkordb-\d+
{{- end -}}

{{/*
Define falkordb sentienl component definition regular expression name prefix
*/}}
{{- define "falkordbSentinel.cmpdRegexpPattern" -}}
^falkordb-sent-\d+
{{- end -}}

{{/*
Regular expression the falkordb data component uses to reference its sentinel
component's vars (credential, pod list, port). It is called with a
falkordbVersions entry as context and pins the major version
(`^falkordb-sent-4-`) but not the addon version: during an addon upgrade the
data and sentinel components switch to the new definitions one at a time, and a
reference pinned to `falkordb-sent-4-<chart version>` resolves to nothing (the
refs are optional, so SENTINEL_PASSWORD would silently become empty) while the
sentinel is still on the previous definition.
*/}}
{{- define "falkordb.sentinelCmpdVarRefPattern" -}}
{{ printf "^%s-" .sentinelComponentDef }}
{{- end -}}

{{/*
Regular expression a falkordb cluster shard uses to reference all shards' vars
(pod lists, advertised and host-network ports). Like the sentinel pattern above
it pins the major version (`^falkordb-cluster-4-`) but not the addon version, so
during an addon upgrade a shard already on the new definition still sees the
shards that are still on the previous one.
*/}}
{{- define "falkordbCluster.shardsCmpdVarRefPattern" -}}
{{ printf "^%s-" .clusterComponentDef }}
{{- end -}}

{{/*
Define falkordb cluster component definition regular expression name prefix
*/}}
{{- define "falkordbCluster.cmpdRegexpPattern" -}}
^falkordb-cluster-\d+
{{- end -}}


{{/*
Define falkordb component script template name
*/}}
{{- define "falkordb.scriptsTemplate" -}}
falkordb-scripts-template-{{ .Chart.Version }}
{{- end -}}

{{/*
Define falkordb cluster component script template name
*/}}
{{- define "falkordbCluster.scriptsTemplate" -}}
falkordb-cluster-scripts-template-{{ .Chart.Version }}
{{- end -}}

{{/*
Resolve the registry an image should be pulled from.

`global.imageRegistry` wins over every per-image registry, so a parent chart or
an air-gapped install can retarget the whole chart with a single value. When it
is unset the caller's own registry is used, and `docker.io` is the last resort.

Third-party images (busybox, ape-dts, redis_exporter, dbctl) deliberately do NOT
fall back to `.Values.image.registry`. That key points at wherever FalkorDB's own
images live, and upstream images are not mirrored there, so inheriting it renders
unpullable references such as `ghcr.io/busybox`. Use `global.imageRegistry` to
move everything at once instead.

Usage:
  {{ include "falkordb.registry" (dict "ctx" $ "registry" $.Values.busyboxImage.registry) }}
*/}}
{{- define "falkordb.registry" -}}
{{- $global := "" -}}
{{- with .ctx.Values.global -}}
{{- $global = .imageRegistry | default "" -}}
{{- end -}}
{{- $global | default .registry | default "docker.io" -}}
{{- end -}}

{{/*
The registry holding FalkorDB's own images.
*/}}
{{- define "falkordb.imageRegistry" -}}
{{ include "falkordb.registry" (dict "ctx" . "registry" .Values.image.registry) }}
{{- end -}}

{{- define "falkordb4.image" -}}
{{ include "falkordb.defaultImage" . }}
{{- end }}

{{- define "falkordb.repository" -}}
{{ include "falkordb.imageRegistry" . }}/{{ .Values.image.repository }}
{{- end }}

{{/*
Render the imagePullSecrets list, e.g.
  imagePullSecrets:
    - name: my-registry-secret
*/}}
{{- define "falkordb.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- range . }}
  {{- if kindIs "string" . }}
  - name: {{ . }}
  {{- else }}
  - name: {{ .name }}
  {{- end }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "falkordb.defaultImage" -}}
{{- $defaultTag := .Release.AppVersion | default .Values.image.tag.major4.minor20.patch1 -}}
{{- $repository := .Values.image.repository -}}
{{- with first .Values.falkordbVersions }}
{{- $defaultTag = .defaultImageTag | default $defaultTag -}}
{{- $repository = .repository | default $repository -}}
{{- end -}}
{{ include "falkordb.imageRegistry" . }}/{{ $repository }}:{{ $defaultTag }}
{{- end }}

{{- define "falkordb.imageVersionMapping" -}}
valueFrom:
  versionMapping:
  {{- range .Values.falkordbVersions }}
  {{- $defaultRepository := .repository | default $.Values.image.repository -}}
  {{- range .mirrorVersions }}
  {{- $falkordbRepository := printf "%s/%s" ( include "falkordb.imageRegistry" $ ) ( .repository | default $defaultRepository ) }}
    - serviceVersions:
        - "{{ .version }}"
      mappedValue: "{{ $falkordbRepository }}:{{ .imageTag }}"
  {{- end }}
  {{- end }}
{{- end }}

{{- define "busybox.image" -}}
{{ include "falkordb.registry" (dict "ctx" . "registry" .Values.busyboxImage.registry) }}/{{ .Values.busyboxImage.repository}}:{{ .Values.busyboxImage.tag }}
{{- end }}

{{- define "metrics.repository" -}}
{{ include "falkordb.registry" (dict "ctx" . "registry" .Values.metrics.image.registry) }}/{{ .Values.metrics.image.repository}}
{{- end }}

{{- define "metrics.image" -}}
{{ include "metrics.repository" . }}:{{ .Values.metrics.image.tag }}
{{- end }}

{{- define "apeDts.image" -}}
{{ include "falkordb.registry" (dict "ctx" . "registry" .Values.apeDtsImage.registry) }}/{{ .Values.apeDtsImage.repository}}:{{ .Values.apeDtsImage.tag }}
{{- end }}

{{- define "dbctl.image" -}}
{{ include "falkordb.registry" (dict "ctx" . "registry" .Values.dbctlImage.registry) }}/{{ .Values.dbctlImage.repository }}:{{ .Values.dbctlImage.tag }}
{{- end }}

{{/*
Generate scripts configmap
*/}}
{{- define "falkordb.extend.scripts" -}}
{{- range $path, $_ :=  $.Files.Glob "scripts/**" }}
{{ $path | base }}: |-
{{- $.Files.Get $path | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Generate scripts configmap
*/}}
{{- define "falkordb-cluster.extend.scripts" -}}
{{- range $path, $_ :=  $.Files.Glob "falkordb-cluster-scripts/**" }}
{{ $path | base }}: |-
{{- $.Files.Get $path | nindent 2 }}
{{- end }}
{{- if $.Files.Get "scripts/falkordb-account.sh" }}
falkordb-account.sh: |-
{{- $.Files.Get "scripts/falkordb-account.sh" | nindent 2 }}
{{- end }}
{{- if $.Files.Get "scripts/falkordb-readiness.sh" }}
falkordb-readiness.sh: |-
{{- $.Files.Get "scripts/falkordb-readiness.sh" | nindent 2 }}
{{- end }}
{{- if $.Files.Get "scripts/reload-parameter.sh" }}
reload-parameter.sh: |-
{{- $.Files.Get "scripts/reload-parameter.sh" | nindent 2 }}
{{- end }}
{{- end }}

{{/*
The command of the servers' readiness probe.

Every pod of a component mounts the same scripts ConfigMap, and KubeBlocks
renders it from the definition a component is moving to before it replaces the
pods. A pod not replaced yet therefore runs this command against the scripts of
another addon version. One from before the readiness script existed only has
the ping script, which was its readiness probe: fall back to that rather than
fail on a missing file, which leaves the pod unready, and KubeBlocks does not
replace a pod that is not ready, so the move never finishes.

A probe or hook must only name a script every version a pod can meet has, or
check for it first like this.
*/}}
{{- define "falkordb.readinessProbeCommand" -}}
- /bin/bash
- -c
- |
  if [ -f /scripts/falkordb-readiness.sh ]; then
    exec /scripts/falkordb-readiness.sh
  fi
  exec /scripts/falkordb-ping.sh
{{- end }}

{{- define "falkordb.config.reconfigureAction" -}}
{{- $container := .container | default "falkordb" -}}
reconfigure:
  exec:
    container: {{ $container }}
    targetPodSelector: All
    command:
      - /bin/bash
      - /scripts/reload-parameter.sh
{{- end -}}

{{/*
Env vars applied to every container of every FalkorDB component.

These are emitted through `ComponentDefinition.spec.vars` rather than a
per-container `env` block. KubeBlocks resolves `spec.vars` once per component
and injects the result into every init container and container of the pod, so a
single entry reaches `falkordb`, `metrics`, `init-dbctl` AND the `kbagent`
sidecar that KubeBlocks appends itself - which a per-container `env` block in
this chart cannot do, because that container does not exist here.

kubelet injects `KUBERNETES_SERVICE_HOST`/`KUBERNETES_SERVICE_PORT` into every
container pointing at the API server's ClusterIP, and every in-cluster
Kubernetes client derives its endpoint from them. A container's own env entry
takes precedence over the kubelet-injected service variable, so setting these
redirects all of those clients at a DNS name instead. That is needed when the
API endpoint requires SNI (connecting by IP sends none, so the TLS handshake is
terminated mid-handshake) or when a firewall rejects the ClusterIP outright.

Both values default to empty, in which case this renders nothing at all.

Usage:
  {{ include "falkordb.globalVars" $ }}
*/}}
{{- define "falkordb.globalVars" -}}
{{- $vars := list -}}
{{- with .Values.global -}}
  {{- with .kubernetesServiceHost -}}
    {{- $vars = append $vars (dict "name" "KUBERNETES_SERVICE_HOST" "value" (toString .)) -}}
  {{- end -}}
  {{- with .kubernetesServicePort -}}
    {{- $vars = append $vars (dict "name" "KUBERNETES_SERVICE_PORT" "value" (toString .)) -}}
    {{- $vars = append $vars (dict "name" "KUBERNETES_SERVICE_PORT_HTTPS" "value" (toString .)) -}}
  {{- end -}}
{{- end -}}
{{- range .Values.extraEnv -}}
  {{- $vars = append $vars . -}}
{{- end -}}
{{- if $vars -}}
{{- toYaml $vars -}}
{{- end -}}
{{- end -}}

{{- /*
The `default` system account, rendered under whichever spelling of the password
policy field the target KubeBlocks release serves. See `systemAccountPasswordField`
in values.yaml - an unknown field here is pruned rather than rejected, which
leaves the server passwordless, so the name has to match the release.

There is no `seed`: KubeBlocks derives the password from the seed alone, so a
fixed one gave every cluster the same password. Without it each cluster gets a
password of its own. KubeBlocks keeps the password of an account it already
created, so clusters made with the seed keep theirs until it is changed.
*/ -}}
{{- define "falkordb.systemAccounts" -}}
systemAccounts:
  - name: default
    initAccount: true
    {{ .Values.systemAccountPasswordField | default "passwordGenerationPolicy" }}:
      length: 10
      numDigits: 5
      numSymbols: 0
      letterCase: MixedCases
{{- end -}}

{{- define "kblib.syncer.policyRules" -}}
policyRules:
- apiGroups:
  - ""
  resources:
  - configmaps
  verbs:
  - create
  - get
  - list
  - patch
  - update
  - delete
- apiGroups:
  - ""
  resources:
  - pods
  verbs:
  - get
  - list
- apiGroups:
  - ""
  resources:
  - events
  verbs:
  - create
  - get
- apiGroups:
  - "apps.kubeblocks.io"
  resources:
  - clusters
  verbs:
  - get
  - list
{{- end -}}
