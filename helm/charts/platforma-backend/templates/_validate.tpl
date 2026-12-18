{{/*
=============================================================================
Checks at render time
=============================================================================
An error that the chart can find at render time stops the render. The
message names the value. The backend does not start with these errors.
*/}}

{{- define "platforma-backend.validate" -}}
{{- include "platforma-backend.validate.licenseAndHTTP" . -}}
{{- if .Values.validation.checkSecrets -}}
  {{- include "platforma-backend.validate.plainSecrets" . -}}
{{- end -}}
{{- include "platforma-backend.validate.runAs" . -}}
{{- include "platforma-backend.validate.jobs" . -}}
{{- include "platforma-backend.validate.backend" . -}}
{{- include "platforma-backend.validate.network" . -}}
{{- include "platforma-backend.validate.volumes" . -}}
{{- include "platforma-backend.validate.primaryStorage" . -}}
{{- include "platforma-backend.validate.dataLibraries" . -}}
{{- include "platforma-backend.auth.validate" . -}}
{{- include "platforma-backend.validate.extraArgs" . -}}
{{- include "platforma-backend.validate.env" . -}}
{{- include "platforma-backend.validate.refusedEnv" . -}}
{{- include "platforma-backend.validate.cleanup" . -}}
{{- $_ := include "platforma-backend.serviceAccountName" . -}}
{{- $_ = include "platforma-backend.jobServiceAccountName" . -}}
{{- end }}

{{- define "platforma-backend.validate.runAs" -}}
{{- $u := .Values.runAs.user -}}
{{- $g := .Values.runAs.group -}}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString $u)) -}}
  {{- fail (printf "ERROR: runAs.user must be a number above 0: the pods run as a non-root user (got %v)." $u) -}}
{{- end -}}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString $g)) -}}
  {{- fail (printf "ERROR: runAs.group must be a number above 0 (got %v)." $g) -}}
{{- end -}}
{{- end }}

{{/*
A CPU value for the backend flags: whole cores. Args: value, path.
values.schema.json accepts only an integer of 1 or more. This check gives the
same rule when a render skips the schema validation.
*/}}
{{- define "platforma-backend.validate.cores" -}}
{{- $v := toString .value -}}
{{- if not (regexMatch "^[1-9][0-9]*$" $v) -}}
  {{- fail (printf "ERROR: %s must be a whole number of CPU cores, for example 15 (got %q). The backend accepts whole cores only." .path $v) -}}
{{- end -}}
{{- end }}

{{/*
A size for the backend flags: a number with an optional unit. Args: value, path.
*/}}
{{- define "platforma-backend.validate.size" -}}
{{- $v := toString .value -}}
{{- if not (regexMatch "^[0-9]+(\\.[0-9]+)?([KMGTPE]i?)?[Bb]?$" $v) -}}
  {{- fail (printf "ERROR: %s must be a size such as 55Gi, 512Mi or 16Ti (got %q)." .path $v) -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.jobs" -}}
{{- $mr := .Values.jobs.maxRequest -}}
{{- if not $mr.cpu -}}
  {{- fail "ERROR: jobs.maxRequest.cpu is required: the allocatable CPU of one batch node, in whole cores. It has no default, because a wrong value fails only when the users start to work." -}}
{{- end -}}
{{- if not $mr.memory -}}
  {{- fail "ERROR: jobs.maxRequest.memory is required: the allocatable memory of the same batch node (for example 55Gi)." -}}
{{- end -}}
{{- include "platforma-backend.validate.cores" (dict "value" $mr.cpu "path" "jobs.maxRequest.cpu") -}}
{{- include "platforma-backend.validate.size" (dict "value" $mr.memory "path" "jobs.maxRequest.memory") -}}
{{- if include "platforma-backend.gpuEnabled" . -}}
  {{- $gpu := $mr.gpu -}}
  {{- range $k := list "vram" "cpu" "memory" -}}
    {{- if not (index $gpu $k) -}}
      {{- fail (printf "ERROR: jobs.maxRequest.gpu.%s is required with GPU jobs. Set vram, cpu and memory of one GPU node, or set jobs.maxRequest.gpu: {} for no GPU jobs." $k) -}}
    {{- end -}}
  {{- end -}}
  {{- include "platforma-backend.validate.size" (dict "value" $gpu.vram "path" "jobs.maxRequest.gpu.vram") -}}
  {{- include "platforma-backend.validate.cores" (dict "value" $gpu.cpu "path" "jobs.maxRequest.gpu.cpu") -}}
  {{- include "platforma-backend.validate.size" (dict "value" $gpu.memory "path" "jobs.maxRequest.gpu.memory") -}}
{{- end -}}
{{- include "platforma-backend.validate.scheduling" . -}}
{{- $cq := .Values.jobs.clusterQueues -}}
{{- range $path, $v := dict
      "jobs.clusterQueues.ui.name" $cq.ui.name
      "jobs.clusterQueues.ui.priorityClass" $cq.ui.priorityClass
      "jobs.clusterQueues.batch.name" $cq.batch.name
      "jobs.clusterQueues.batch.priorityClasses.low" $cq.batch.priorityClasses.low
      "jobs.clusterQueues.batch.priorityClasses.normal" $cq.batch.priorityClasses.normal
      "jobs.clusterQueues.batch.priorityClasses.high" $cq.batch.priorityClasses.high -}}
  {{- if not $v -}}
    {{- fail (printf "ERROR: %s is required: the name of the Kueue object of the infrastructure." $path) -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
Attempts of a job and its time limits before it runs. The AppWrapper controller does not
take a warmup time above its maximum grace period (24h by default). A GPU
job must fail before the warmup limit, so that the workflow can run its CPU
variant. The default time limit of a run is a Go duration, or 0 for none.
*/}}
{{- define "platforma-backend.validate.scheduling" -}}
{{- $s := .Values.jobs.scheduling -}}
{{- $att := toString $s.maxAttempts -}}
{{- if not (regexMatch "^[1-9][0-9]*$" $att) -}}
  {{- fail (printf "ERROR: jobs.scheduling.maxAttempts must be a whole number, 1 or more: the attempts of one job, counting the first run (got %q)." $att) -}}
{{- end -}}
{{- $warmup := include "platforma-backend.goDurationSeconds" (dict "value" $s.warmupTimeout "path" "jobs.scheduling.warmupTimeout" "positive" true) | float64 -}}
{{- if gt $warmup 86400.0 -}}
  {{- fail (printf "ERROR: jobs.scheduling.warmupTimeout must not be more than 24h, the maximum grace period of the AppWrapper controller (got %q)." (toString $s.warmupTimeout)) -}}
{{- end -}}
{{- $gpu := include "platforma-backend.goDurationSeconds" (dict "value" $s.gpuTimeout "path" "jobs.scheduling.gpuTimeout") | float64 -}}
{{- if and (gt $gpu 0.0) (ge $gpu $warmup) -}}
  {{- fail (printf "ERROR: jobs.scheduling.gpuTimeout (%q) must be lower than jobs.scheduling.warmupTimeout (%q): else the warmup limit fails a GPU job first. Set a lower gpuTimeout, or 0 for off." (toString $s.gpuTimeout) (toString $s.warmupTimeout)) -}}
{{- end -}}
{{- $_ := include "platforma-backend.goDurationSeconds" (dict "value" $s.defaultTimeLimit "path" "jobs.scheduling.defaultTimeLimit") -}}
{{- end }}

{{- define "platforma-backend.validate.backend" -}}
{{- $labels := .Values.backend.podLabels -}}
{{- $selector := include "platforma-backend.selectorLabels" . | fromYaml -}}
{{- range $k := keys (default (dict) $labels) | sortAlpha -}}
  {{- if hasKey $selector $k -}}
    {{- fail (printf "ERROR: backend.podLabels has the label %q. The selector of the Deployment uses it, so the chart sets it. Remove it from backend.podLabels." $k) -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.network" -}}
{{- $_ := include "platforma-backend.entryPoints" . -}}
{{- $n := .Values.network -}}
{{- if and $n.tls.enabled (not (default (dict) $n.tls.secret).name) -}}
  {{- fail "ERROR: network.tls.secret.name is required with network.tls.enabled: a Secret of type kubernetes.io/tls." -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.volumes" -}}
{{- $v := .Values.volumes -}}
{{- range $key := list "database" "logs" "workspace" -}}
  {{- $cfg := index $v $key -}}
  {{- $used := or (ne $key "logs") $cfg.enabled -}}
  {{- $claim := and (eq $key "workspace") $cfg.existingClaim -}}
  {{- if and $used (not $claim) (not $cfg.size) -}}
    {{- fail (printf "ERROR: volumes.%s.size is required: the size of the PersistentVolumeClaim." $key) -}}
  {{- end -}}
{{- end -}}
{{- if and $v.workspace.existingClaim $v.workspace.volumeName -}}
  {{- fail "ERROR: volumes.workspace.existingClaim and volumes.workspace.volumeName are both set. existingClaim uses a claim that exists; volumeName makes a new claim for a PersistentVolume. Set one of them." -}}
{{- end -}}
{{- if $v.scratch.enabled -}}
  {{- if not $v.scratch.storageClass -}}
    {{- fail "ERROR: volumes.scratch.storageClass is required with volumes.scratch.enabled." -}}
  {{- end -}}
  {{- if not $v.scratch.maxSize -}}
    {{- fail "ERROR: volumes.scratch.maxSize is required with volumes.scratch.enabled: the largest volume of the StorageClass." -}}
  {{- end -}}
  {{- include "platforma-backend.validate.size" (dict "value" $v.scratch.maxSize "path" "volumes.scratch.maxSize") -}}
  {{- with $v.scratch.minSize -}}
    {{- include "platforma-backend.validate.size" (dict "value" . "path" "volumes.scratch.minSize") -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
S3 settings of one bucket. Args: s3, path, env (env.variables).
*/}}
{{- define "platforma-backend.validate.s3" -}}
{{- $s3 := .s3 -}}
{{- $env := default (dict) .env -}}
{{- if not $s3.endpoint -}}
  {{- if and (not $s3.region) (not (hasKey $env "AWS_DEFAULT_REGION")) -}}
    {{- fail (printf "ERROR: %s.region is required with AWS S3 (%s.endpoint is empty)." .path .path) -}}
  {{- end -}}
  {{- if $s3.externalEndpoint -}}
    {{- fail (printf "ERROR: %s.externalEndpoint needs %s.endpoint. With AWS S3 the Desktop App uses the address of AWS." .path .path) -}}
  {{- end -}}
{{- end -}}
{{- $sec := default (dict) $s3.secret -}}
{{- if kindIs "map" $sec -}}
  {{- $a := default (dict) $sec.accessKey -}}
  {{- $s := default (dict) $sec.secretKey -}}
  {{- if and (kindIs "map" $a) (kindIs "map" $s) -}}
    {{- if or (and $a.name (not $s.name)) (and $s.name (not $a.name)) -}}
      {{- fail (printf "ERROR: %s.secret needs both accessKey and secretKey, or none of them (cloud identity)." .path) -}}
    {{- end -}}
    {{- if and $a.name (not $a.key) -}}{{- fail (printf "ERROR: %s.secret.accessKey.key is required." .path) -}}{{- end -}}
    {{- if and $s.name (not $s.key) -}}{{- fail (printf "ERROR: %s.secret.secretKey.key is required." .path) -}}{{- end -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
GCS settings of one bucket. Args: gcs, path.
*/}}
{{- define "platforma-backend.validate.gcs" -}}
{{- if not .gcs.projectID -}}
  {{- fail (printf "ERROR: %s.projectID is required with GCS." .path) -}}
{{- end -}}
{{- if not .gcs.serviceAccount -}}
  {{- fail (printf "ERROR: %s.serviceAccount is required with GCS: the Google service account that signs the download links." .path) -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.primaryStorage" -}}
{{- $ps := .Values.primaryStorage -}}
{{- if and $ps.s3.bucket $ps.gcs.bucket -}}
  {{- fail "ERROR: primaryStorage.s3.bucket and primaryStorage.gcs.bucket are both set. Set one of them." -}}
{{- end -}}
{{- $type := include "platforma-backend.primaryStorageType" . -}}
{{- if not $type -}}
  {{- fail "ERROR: the primary storage is required. Set primaryStorage.s3.bucket (AWS S3 or S3-compatible storage) or primaryStorage.gcs.bucket (Google Cloud Storage)." -}}
{{- end -}}
{{- if eq $type "s3" -}}
  {{- include "platforma-backend.validate.s3" (dict "s3" $ps.s3 "path" "primaryStorage.s3" "env" .Values.env.variables) -}}
{{- else -}}
  {{- include "platforma-backend.validate.gcs" (dict "gcs" $ps.gcs "path" "primaryStorage.gcs") -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.dataLibraries" -}}
{{- $seen := dict -}}
{{- range $i, $lib := default (list) .Values.dataLibraries -}}
  {{- $path := printf "dataLibraries[%d]" $i -}}
  {{- if not (kindIs "map" $lib) -}}
    {{- fail (printf "ERROR: %s must be an object with an id and one of s3, gcs or pvc." $path) -}}
  {{- end -}}
  {{- if not $lib.id -}}
    {{- fail (printf "ERROR: %s.id is required: the ID of the library. Do not change it after the first install." $path) -}}
  {{- end -}}
  {{- $id := toString $lib.id -}}
  {{- if not (regexMatch "^[A-Za-z0-9]([A-Za-z0-9_-]*[A-Za-z0-9])?$" $id) -}}
    {{- fail (printf "ERROR: %s.id %q can have only letters, digits, '-' and '_', and must start and end with a letter or a digit." $path $id) -}}
  {{- end -}}
  {{- if hasKey $seen $id -}}
    {{- fail (printf "ERROR: dataLibraries has the id %q more than once." $id) -}}
  {{- end -}}
  {{- $seen = set $seen $id true -}}
  {{- $types := list -}}
  {{- range $t := list "s3" "gcs" "pvc" -}}
    {{- if index $lib $t -}}{{- $types = append $types $t -}}{{- end -}}
  {{- end -}}
  {{- if ne (len $types) 1 -}}
    {{- fail (printf "ERROR: %s (%q) must set exactly one of s3, gcs and pvc (got: %s)." $path $id (default "none" (join ", " $types))) -}}
  {{- end -}}
  {{- $type := first $types -}}
  {{- if eq $type "s3" -}}
    {{- if not $lib.s3.bucket -}}{{- fail (printf "ERROR: %s.s3.bucket is required." $path) -}}{{- end -}}
    {{- include "platforma-backend.validate.s3" (dict "s3" $lib.s3 "path" (printf "%s.s3" $path) "env" $.Values.env.variables) -}}
  {{- else if eq $type "gcs" -}}
    {{- if not $lib.gcs.bucket -}}{{- fail (printf "ERROR: %s.gcs.bucket is required." $path) -}}{{- end -}}
    {{- include "platforma-backend.validate.gcs" (dict "gcs" $lib.gcs "path" (printf "%s.gcs" $path)) -}}
  {{- else -}}
    {{- if not $lib.pvc.existingClaim -}}
      {{- fail (printf "ERROR: %s.pvc.existingClaim is required: a PersistentVolumeClaim in the namespace of the release. The chart does not create it." $path) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
Sign-in goes through the auth values only. A sign-in flag in extraArgs, or
its variable in env, makes two sign-in modes, and the backend does not start.
A flag that a value sets is refused too: the last flag wins, and the value
then has no effect. A flag that moves or stops the metrics listener is
refused: the probes use GET /health on port 9090. A flag that sets who can
get the list of users is refused: the chart sets --show-user-list-to from
auth.showUserListTo.
*/}}
{{- define "platforma-backend.validate.extraArgs" -}}
{{- $owned := dict
      "--runner-max-job-attempts" "jobs.scheduling.maxAttempts"
      "--k8s-gpu-schedule-timeout" "jobs.scheduling.gpuTimeout"
      "--runner-default-time-limit" "jobs.scheduling.defaultTimeLimit" -}}
{{- $probeFlags := list "--no-monitoring" "--monitoring-port" "--monitoring-ip" -}}
{{- $userListFlags := list "--show-user-list-to" "--no-show-user-list" -}}
{{- range $arg := default (list) .Values.extraArgs -}}
  {{- $a := toString $arg -}}
  {{- if or (hasPrefix "--auth-" $a) (hasPrefix "--auth." $a) (hasPrefix "--sso-" $a) (hasPrefix "--admin-user" $a) -}}
    {{- fail (printf "ERROR: extraArgs has the sign-in flag %q. Set the sign-in with auth.singleUser or auth.providers." $a) -}}
  {{- end -}}
  {{- range $flag := $probeFlags -}}
    {{- if or (eq $a $flag) (hasPrefix (printf "%s=" $flag) $a) -}}
      {{- fail (printf "ERROR: extraArgs has the flag %s. The probes of the backend use GET /health on the metrics listener (port 9090), so the chart sets this listener." $flag) -}}
    {{- end -}}
  {{- end -}}
  {{- range $flag := $userListFlags -}}
    {{- if or (eq $a $flag) (hasPrefix (printf "%s=" $flag) $a) -}}
      {{- fail (printf "ERROR: extraArgs has the flag %s. The chart sets --show-user-list-to from auth.showUserListTo: set that value." $flag) -}}
    {{- end -}}
  {{- end -}}
  {{- range $flag, $value := $owned -}}
    {{- if or (eq $a $flag) (hasPrefix (printf "%s=" $flag) $a) -}}
      {{- fail (printf "ERROR: extraArgs has the flag %s. The chart sets it from %s: set that value." $flag $value) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
The license comes only from secrets.license: the chart mounts it as a file and
gives it in PL_LICENSE. A license flag or variable from the operator is
refused, also in env.secretVariables.
The public HTTP listener (port 6347) is for single-server installations. The
chart does not expose it: a flag or a variable that opens it is refused. A
primary storage on a file system opens it too, and the chart needs S3 or GCS.
These checks run before the other checks, so that their message names the
value to use.
*/}}
{{- define "platforma-backend.validate.licenseAndHTTP" -}}
{{- $licenseFlags := list "--license" "--license-file" -}}
{{- $licenseVariables := list "PL_LICENSE" "MI_LICENSE" "PL_LICENSE_FILE" "MI_LICENSE_FILE" -}}
{{- $httpFlags := list "--use-http" "--listen-http-port" "--primary-storage-fs" "--primary-storage-fs-url" -}}
{{- $httpVariables := list "PL_USE_HTTP" "PL_LISTEN_HTTP_PORT" "PL_PRIMARY_STORAGE_FS" "PL_PRIMARY_STORAGE_FS_URL" -}}
{{- range $arg := default (list) .Values.extraArgs -}}
  {{- $a := toString $arg -}}
  {{- range $flag := $licenseFlags -}}
    {{- if or (eq $a $flag) (hasPrefix (printf "%s=" $flag) $a) -}}
      {{- fail (printf "ERROR: extraArgs has the license flag %s. Set the license with secrets.license: a reference {name, key} to the Secret that holds it." $flag) -}}
    {{- end -}}
  {{- end -}}
  {{- range $flag := $httpFlags -}}
    {{- if or (eq $a $flag) (hasPrefix (printf "%s=" $flag) $a) -}}
      {{- fail (printf "ERROR: extraArgs has the flag %s. It opens the public HTTP listener of the backend (port 6347), which is for single-server installations. The chart does not expose it." $flag) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- $found := list -}}
{{- range $name := keys (default (dict) .Values.env.variables) | sortAlpha -}}
  {{- $found = append $found (list "env.variables" $name) -}}
{{- end -}}
{{- range $v := default (list) .Values.env.secretVariables -}}
  {{- $found = append $found (list "env.secretVariables" (toString $v.name)) -}}
{{- end -}}
{{- range $v := default (list) .Values.env.configMapVariables -}}
  {{- $found = append $found (list "env.configMapVariables" (toString $v.name)) -}}
{{- end -}}
{{- range $f := $found -}}
  {{- if has (index $f 1) $licenseVariables -}}
    {{- fail (printf "ERROR: %s has the license variable %s. Set the license with secrets.license: a reference {name, key} to the Secret that holds it." (index $f 0) (index $f 1)) -}}
  {{- end -}}
  {{- if has (index $f 1) $httpVariables -}}
    {{- fail (printf "ERROR: %s has the variable %s. It opens the public HTTP listener of the backend (port 6347), which is for single-server installations. The chart does not expose it." (index $f 0) (index $f 1)) -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
"true" when the variable sets a sign-in flag of the backend: --auth-*,
--auth.*, --sso-* or --admin-user. These flags read PL_AUTH_*, PL_SSO_* and
PL_ADMIN_USERS. No other backend flag reads a variable with these prefixes.
Args: name.
*/}}
{{- define "platforma-backend.signInVariable" -}}
{{- $n := toString .name -}}
{{- if or (hasPrefix "PL_AUTH_" $n) (hasPrefix "PL_SSO_" $n) (eq $n "PL_ADMIN_USERS") -}}true{{- end -}}
{{- end }}

{{/*
Refuses a sign-in variable, a variable that moves or stops the metrics
listener and a variable that sets who can get the list of users, in all three
env lists. The probes use GET /health on port 9090. The chart sets
--show-user-list-to from auth.showUserListTo.
*/}}
{{- define "platforma-backend.validate.refusedEnv" -}}
{{- $probeVariables := list "PL_NO_MONITORING" "PL_MONITORING_PORT" "PL_MONITORING_IP" -}}
{{- $userListVariables := list "PL_SHOW_USER_LIST_TO" "PL_NO_SHOW_USER_LIST" -}}
{{- $found := list -}}
{{- range $name := keys (default (dict) .Values.env.variables) | sortAlpha -}}
  {{- $found = append $found (list "env.variables" $name) -}}
{{- end -}}
{{- range $v := default (list) .Values.env.secretVariables -}}
  {{- $found = append $found (list "env.secretVariables" $v.name) -}}
{{- end -}}
{{- range $v := default (list) .Values.env.configMapVariables -}}
  {{- $found = append $found (list "env.configMapVariables" $v.name) -}}
{{- end -}}
{{- range $f := $found -}}
  {{- if include "platforma-backend.signInVariable" (dict "name" (index $f 1)) -}}
    {{- fail (printf "ERROR: %s has the sign-in variable %s. Set the sign-in with the auth.* values: auth.singleUser or auth.providers." (index $f 0) (index $f 1)) -}}
  {{- end -}}
  {{- if has (index $f 1) $probeVariables -}}
    {{- fail (printf "ERROR: %s has the variable %s. The probes of the backend use GET /health on the metrics listener (port 9090), so the chart sets this listener." (index $f 0) (index $f 1)) -}}
  {{- end -}}
  {{- if has (index $f 1) $userListVariables -}}
    {{- fail (printf "ERROR: %s has the variable %s. The chart sets --show-user-list-to from auth.showUserListTo: set that value." (index $f 0) (index $f 1)) -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.env" -}}
{{- range $i, $v := default (list) .Values.env.secretVariables -}}
  {{- if not $v.name -}}{{- fail (printf "ERROR: env.secretVariables[%d].name is required." $i) -}}{{- end -}}
  {{- $r := default (dict) $v.secret -}}
  {{- if or (not (kindIs "map" $r)) (not $r.name) (not $r.key) -}}
    {{- fail (printf "ERROR: env.secretVariables[%d].secret must be a Secret reference {name, key}." $i) -}}
  {{- end -}}
{{- end -}}
{{- range $i, $v := default (list) .Values.env.configMapVariables -}}
  {{- if not $v.name -}}{{- fail (printf "ERROR: env.configMapVariables[%d].name is required." $i) -}}{{- end -}}
  {{- $r := default (dict) $v.configMap -}}
  {{- if or (not (kindIs "map" $r)) (not $r.name) (not $r.key) -}}
    {{- fail (printf "ERROR: env.configMapVariables[%d].configMap must be a ConfigMap reference {name, key}." $i) -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{- define "platforma-backend.validate.cleanup" -}}
{{- $c := .Values.cleanup.appWrappers -}}
{{- if $c.enabled -}}
  {{- $_ := include "platforma-backend.durationSeconds" (dict "value" $c.maxAge "path" "cleanup.appWrappers.maxAge") -}}
  {{- if not $c.schedule -}}{{- fail "ERROR: cleanup.appWrappers.schedule is required with cleanup.appWrappers.enabled." -}}{{- end -}}
  {{- if not (and $c.image.repository $c.image.tag) -}}
    {{- fail "ERROR: cleanup.appWrappers.image.repository and .tag are required with cleanup.appWrappers.enabled." -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
=============================================================================
Secret checks (validation.checkSecrets)
=============================================================================
*/}}

{{/*
The backend parameters that hold a secret: the flags and their environment
variables. Add a new secret parameter of the backend here.
*/}}
{{- define "platforma-backend.secretParameters" -}}
flags:
  - --license
  - --master-secret
  - --auth-token
  - --auth-ldap-search-password
  - --auth.ldap.bind-password
  - --auth.scim.token
  - --auth.sso.client-secret
  - --sso-idp-client-secret
  - --primary-storage-s3-key
  - --primary-storage-s3-secret
  - --data-library-s3-key
  - --data-library-s3-secret
  - --db-backup-storage-s3-key
  - --db-backup-storage-s3-secret
  - --user-provisioning-s3-key
  - --user-provisioning-s3-secret
env:
  - MI_LICENSE
  - PL_LICENSE
  - PL_MASTER_SECRET
  - PL_AUTH_TOKEN
  - PL_AUTH_LDAP_SEARCH_PASSWORD
  - PL_AUTH_LDAP_BIND_PASSWORD
  - PL_AUTH_SCIM_TOKEN
  - PL_AUTH_SSO_CLIENT_SECRET
  - PL_SSO_IDP_CLIENT_SECRET
  - PL_PRIMARY_STORAGE_S3_KEY
  - PL_PRIMARY_STORAGE_S3_SECRET
  - PL_DATA_LIBRARY_S3_KEY
  - PL_DATA_LIBRARY_S3_SECRET
  - PL_DB_BACKUP_STORAGE_S3_KEY
  - PL_DB_BACKUP_STORAGE_S3_SECRET
  - PL_USER_PROVISIONING_S3_KEY
  - PL_USER_PROVISIONING_S3_SECRET
  - AWS_SECRET_ACCESS_KEY
  - AWS_SESSION_TOKEN
{{- end }}

{{/*
A known secret parameter of the backend in extraArgs or env.variables stops
the render.
*/}}
{{- define "platforma-backend.validate.plainSecrets" -}}
{{- $params := include "platforma-backend.secretParameters" . | fromYaml -}}
{{- range $arg := default (list) .Values.extraArgs -}}
  {{- $a := toString $arg -}}
  {{- range $flag := $params.flags -}}
    {{- if or (eq $a $flag) (hasPrefix (printf "%s=" $flag) $a) -}}
      {{- fail (printf "ERROR: extraArgs has the secret flag %s.\n\nA secret goes only by a Secret reference {name, key}: secrets.*, auth.*, primaryStorage.*.secret, dataLibraries[].s3.secret or env.secretVariables." $flag) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- range $name, $value := default (dict) .Values.env.variables -}}
  {{- if has $name $params.env -}}
    {{- fail (printf "ERROR: env.variables has the secret variable %s as plain text.\n\nUse env.secretVariables: [{name: %s, secret: {name, key}}]." $name $name) -}}
  {{- end -}}
{{- end -}}
{{- range $v := default (list) .Values.env.configMapVariables -}}
  {{- if has (toString $v.name) $params.env -}}
    {{- fail (printf "ERROR: env.configMapVariables has the secret variable %s. A ConfigMap keeps it as plain text.\n\nUse env.secretVariables: [{name: %s, secret: {name, key}}]." $v.name $v.name) -}}
  {{- end -}}
{{- end -}}
{{- end }}
