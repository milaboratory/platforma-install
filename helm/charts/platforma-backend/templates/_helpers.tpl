{{/*
Names of the templates have the prefix "platforma-backend.". Helm has one
template namespace for a chart and all its subcharts.
*/}}

{{/*
Base name of the objects: the release name. The Services are <release>,
<release>-metrics and <release>-debug.
*/}}
{{- define "platforma-backend.fullname" -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{- define "platforma-backend.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{- define "platforma-backend.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "platforma-backend.labels" -}}
helm.sh/chart: {{ include "platforma-backend.chart" . }}
{{ include "platforma-backend.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
ServiceAccount names. The infrastructure binds the cloud identity to them,
so they have no default.
*/}}
{{- define "platforma-backend.serviceAccountName" -}}
{{- required "ERROR: backend.serviceAccount.name is required: the ServiceAccount of the backend pod. The infrastructure binds the cloud identity to this name (for example platforma-backend)." .Values.backend.serviceAccount.name -}}
{{- end }}

{{- define "platforma-backend.jobServiceAccountName" -}}
{{- required "ERROR: jobs.serviceAccount.name is required: the ServiceAccount of the job pods. The infrastructure binds the cloud identity to this name (for example platforma-jobs)." .Values.jobs.serviceAccount.name -}}
{{- end }}

{{- define "platforma-backend.image" -}}
{{- $tag := default .Chart.AppVersion .Values.backend.image.tag -}}
{{- printf "%s:%s" .Values.backend.image.repository (toString $tag) -}}
{{- end }}

{{/*
A list of image pull Secrets as a YAML list of {name}. values.schema.json
checks the shape of each item. An empty list gives an empty string. Args: list.
*/}}
{{- define "platforma-backend.pullSecretList" -}}
{{- $out := list -}}
{{- range $s := default (list) .list -}}
  {{- $out = append $out (dict "name" (toString $s.name)) -}}
{{- end -}}
{{- if $out -}}{{- toYaml $out -}}{{- end -}}
{{- end }}

{{/*
Image pull Secrets of the backend pod.
*/}}
{{- define "platforma-backend.imagePullSecrets" -}}
{{- include "platforma-backend.pullSecretList" (dict "list" .Values.backend.image.pullSecrets) -}}
{{- end }}

{{/*
Image pull Secrets of the job pods.
*/}}
{{- define "platforma-backend.jobImagePullSecrets" -}}
{{- include "platforma-backend.pullSecretList" (dict "list" .Values.jobs.image.pullSecrets) -}}
{{- end }}

{{/*
Image pull Secrets of the cleanup pod.
*/}}
{{- define "platforma-backend.cleanupImagePullSecrets" -}}
{{- include "platforma-backend.pullSecretList" (dict "list" .Values.cleanup.appWrappers.image.pullSecrets) -}}
{{- end }}

{{/*
Mount paths. One place for all templates.
*/}}
{{- define "platforma-backend.path.database" -}}/data/database{{- end }}
{{- define "platforma-backend.path.workspace" -}}/data/workspace{{- end }}
{{- define "platforma-backend.path.main" -}}/data/main{{- end }}
{{- define "platforma-backend.path.logs" -}}/var/log/platforma{{- end }}
{{- define "platforma-backend.path.libraries" -}}/data/libraries{{- end }}
{{/*
The working directories of the jobs. The backend gets the path with
--work-dir. The job template mounts the same directory of the volume.
*/}}
{{- define "platforma-backend.path.workStorageName" -}}work{{- end }}
{{- define "platforma-backend.path.workStorage" -}}{{ include "platforma-backend.path.workspace" . }}/{{ include "platforma-backend.path.workStorageName" . }}{{- end }}
{{- define "platforma-backend.path.templates" -}}/etc/platforma/templates{{- end }}
{{- define "platforma-backend.path.scripts" -}}/etc/platforma/scripts{{- end }}
{{- define "platforma-backend.path.license" -}}/etc/platforma/license{{- end }}
{{- define "platforma-backend.path.secrets" -}}/etc/platforma/secrets{{- end }}
{{- /* Directory of the S3 keys of one data library. Args: ctx, id. */}}
{{- define "platforma-backend.path.libraryKeys" -}}{{ include "platforma-backend.path.secrets" .ctx }}/data-libraries/{{ .id }}{{- end }}

{{/*
PVC names.
*/}}
{{- define "platforma-backend.pvcName" -}}
{{- printf "%s-%s" (include "platforma-backend.fullname" .ctx) .volume -}}
{{- end }}

{{- define "platforma-backend.workspacePvcName" -}}
{{- if .Values.volumes.workspace.existingClaim -}}
{{- .Values.volumes.workspace.existingClaim -}}
{{- else -}}
{{- include "platforma-backend.pvcName" (dict "ctx" . "volume" "workspace") -}}
{{- end -}}
{{- end }}

{{/*
Prefix of each subPath in the workspace volume: "<volumes.workspace.subPath>/"
or "". The backend pod and the job pods see the same directory.
*/}}
{{- define "platforma-backend.workspaceSubPathPrefix" -}}
{{- with .Values.volumes.workspace.subPath -}}{{ trimSuffix "/" (trimPrefix "/" .) }}/{{- end -}}
{{- end }}

{{- define "platforma-backend.logsEnabled" -}}
{{- if .Values.volumes.logs.enabled -}}true{{- end -}}
{{- end }}

{{/*
Scratch volumes: "true" when they are on.
*/}}
{{- define "platforma-backend.scratchEnabled" -}}
{{- if .Values.volumes.scratch.enabled -}}true{{- end -}}
{{- end }}

{{/*
Kueue. The chart creates one LocalQueue for each ClusterQueue.
*/}}
{{- define "platforma-backend.kueue.uiQueueName" -}}
{{- printf "%s-ui-tasks" (include "platforma-backend.fullname" .) -}}
{{- end }}
{{- define "platforma-backend.kueue.batchQueueName" -}}
{{- printf "%s-batch-tasks" (include "platforma-backend.fullname" .) -}}
{{- end }}

{{/* Primary storage: "s3", "gcs" or "" (the bucket that is set). */}}
{{- define "platforma-backend.primaryStorageType" -}}
{{- if .Values.primaryStorage.s3.bucket -}}s3{{- else if .Values.primaryStorage.gcs.bucket -}}gcs{{- end -}}
{{- end }}

{{/* "true" when GPU jobs are on (jobs.maxRequest.gpu is not empty). */}}
{{- define "platforma-backend.gpuEnabled" -}}
{{- if gt (len (default (dict) .Values.jobs.maxRequest.gpu)) 0 -}}true{{- end -}}
{{- end }}

{{/*
Placement of the backend pod, as YAML {nodeSelector, tolerations}.
  ~ (null): the pool backend: label platforma.bio/pool=backend, taint
            platforma.bio/pool=backend:NoSchedule.
  {} / []:  no placement.
  a value:  used as it is.
*/}}
{{- define "platforma-backend.backendPlacement" -}}
{{- $sel := .Values.backend.nodeSelector -}}
{{- if kindIs "invalid" $sel -}}{{- $sel = dict "platforma.bio/pool" "backend" -}}{{- end -}}
{{- $tol := .Values.backend.tolerations -}}
{{- if kindIs "invalid" $tol -}}{{- $tol = list (dict "key" "platforma.bio/pool" "operator" "Equal" "value" "backend" "effect" "NoSchedule") -}}{{- end -}}
{{- toYaml (dict "nodeSelector" $sel "tolerations" $tol) -}}
{{- end }}

{{/*
A duration such as 120h, 30m, 45s or 5d, in seconds. Args: value, path.
*/}}
{{- define "platforma-backend.durationSeconds" -}}
{{- $v := toString .value -}}
{{- if not (regexMatch "^[0-9]+[smhd]$" $v) -}}
{{- fail (printf "ERROR: %s must be a duration like 120h, 30m, 45s or 5d (got %q)." .path $v) -}}
{{- end -}}
{{- $n := regexFind "^[0-9]+" $v | int -}}
{{- $unit := regexFind "[smhd]$" $v -}}
{{- $mul := get (dict "s" 1 "m" 60 "h" 3600 "d" 86400) $unit -}}
{{- mul $n $mul -}}
{{- end }}

{{/*
A Go duration such as 10m, 90s, 1h30m or 0, in seconds. No sign. The units
are ns, us, ms, s, m and h. Args: value, path, positive (optional: true
refuses a duration of 0).
*/}}
{{- define "platforma-backend.goDurationSeconds" -}}
{{- $v := toString .value -}}
{{- $part := "([0-9]+(\\.[0-9]+)?)(ns|us|µs|μs|ms|s|m|h)" -}}
{{- if .positive -}}
{{- if not (regexMatch (printf "^(%s)+$" $part) $v) -}}
{{- fail (printf "ERROR: %s must be a Go duration more than 0, such as 10m, 90s or 1h30m (got %q)." .path $v) -}}
{{- end -}}
{{- else if not (or (eq $v "0") (regexMatch (printf "^(%s)+$" $part) $v)) -}}
{{- fail (printf "ERROR: %s must be a Go duration such as 10m, 90s or 1h30m, or 0 (got %q)." .path $v) -}}
{{- end -}}
{{- $mul := dict "ns" 0.000000001 "us" 0.000001 "µs" 0.000001 "μs" 0.000001 "ms" 0.001 "s" 1.0 "m" 60.0 "h" 3600.0 -}}
{{- $total := 0.0 -}}
{{- range $p := regexFindAll $part $v -1 -}}
  {{- $n := regexFind "^[0-9]+(\\.[0-9]+)?" $p -}}
  {{- $total = addf $total (mulf (float64 $n) (get $mul (trimPrefix $n $p))) -}}
{{- end -}}
{{- if and .positive (le $total 0.0) -}}
{{- fail (printf "ERROR: %s must be a Go duration more than 0, such as 10m, 90s or 1h30m (got %q)." .path $v) -}}
{{- end -}}
{{- $total -}}
{{- end }}

{{/*
The Secret with the values that jobs can ask for. Empty = the license Secret.
*/}}
{{- define "platforma-backend.jobSecretName" -}}
{{- $js := .Values.jobs.secrets -}}
{{- $name := "" -}}
{{- if kindIs "map" $js -}}{{- $name = toString (default "" $js.name) -}}{{- end -}}
{{- default .Values.secrets.license.name $name -}}
{{- end }}

{{/*
CA bundle: "true" when a ConfigMap is set.
*/}}
{{- define "platforma-backend.caBundleEnabled" -}}
{{- if .Values.caBundle.configMap.name -}}true{{- end -}}
{{- end }}

{{/*
The environment variables that point common software to the CA bundle. For
the backend pod and for all job pods. Rendered as a YAML list.
*/}}
{{- define "platforma-backend.caBundleEnv" -}}
{{- $path := .Values.caBundle.filePath -}}
{{- $names := list
      "SSL_CERT_FILE" "CURL_CA_BUNDLE" "REQUESTS_CA_BUNDLE" "CONDA_SSL_VERIFY"
      "MAMBA_SSL_VERIFY" "PIP_CERT" "NODE_EXTRA_CA_CERTS" "npm_config_cafile"
      "YARN_HTTPS_CA_FILE_PATH" "DENO_CERT" "GIT_SSL_CAINFO"
      "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH" "CARGO_HTTP_CAINFO" "PERL_LWP_SSL_CA_FILE"
      "HTTPS_CA_FILE" -}}
{{- range $n := $names }}
- name: {{ $n }}
  value: {{ $path | quote }}
{{- end }}
- name: NODE_USE_SYSTEM_CA
  value: "1"
{{- end }}

{{/*
Identity labels of a job attempt. The job template
and the watch config both include them, so the labels are defined in one place.
The backend fills the << >> parts for each job.
  run:     the run command, the same for all its attempts. The instance label is
           fixed for a backend and filters its watches.
  attempt: one attempt of the run command; it changes with each retry.
*/}}
{{- define "platforma-backend.jobIdentity.run" -}}
platforma.bio/instance-id: "<< .InstanceID >>"
platforma.bio/resource-id: "<< .ResourceID >>"
{{- end }}

{{- define "platforma-backend.jobIdentity.attempt" -}}
platforma.bio/job-id: "<< .JobID >>"
{{- end }}

{{/*
Labels of every object of a job: the AppWrapper, its Job and the pod.
The identity labels, the optional block labels, and managed-by.
*/}}
{{- define "platforma-backend.jobLabels" -}}
{{ include "platforma-backend.jobIdentity.run" . }}
{{ include "platforma-backend.jobIdentity.attempt" . }}
<<- if .BlockRunID >>
platforma.bio/block-run-id: "<< .BlockRunID >>"
<<- end >>
<<- if .BlockID >>
platforma.bio/block-id: "<< .BlockID >>"
<<- end >>
<<- if .ProjectID >>
platforma.bio/project-id: "<< .ProjectID >>"
<<- end >>
<<- if .UserID >>
platforma.bio/user-id: "<< .UserID >>"
<<- end >>
app.kubernetes.io/managed-by: platforma
{{- end }}

{{/*
The pod source of the job watch is on unless jobs.watch.podSource.enabled is
false (the escape hatch: the watch then reads the AppWrapper only).
*/}}
{{- define "platforma-backend.jobWatch.podSourceEnabled" -}}
{{- if (dig "watch" "podSource" "enabled" true (.Values.jobs | default dict)) }}true{{- end }}
{{- end }}
