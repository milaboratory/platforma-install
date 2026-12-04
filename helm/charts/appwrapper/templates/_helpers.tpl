{{/*
Names of the objects. They are the upstream names: the controller finds the
webhook Secret, the webhook Service and the webhook configurations by these
names (certManagement in the configuration).
*/}}
{{- define "appwrapper.serviceAccountName" -}}appwrapper-controller-manager{{- end }}
{{- define "appwrapper.deploymentName" -}}appwrapper-controller-manager{{- end }}
{{- define "appwrapper.configMapName" -}}appwrapper-operator-config{{- end }}
{{- define "appwrapper.webhookSecretName" -}}appwrapper-webhook-server-cert{{- end }}
{{- define "appwrapper.webhookServiceName" -}}appwrapper-webhook-service{{- end }}
{{- define "appwrapper.metricsServiceName" -}}appwrapper-controller-manager-metrics-service{{- end }}
{{- define "appwrapper.mutatingWebhookName" -}}appwrapper-mutating-webhook-configuration{{- end }}
{{- define "appwrapper.validatingWebhookName" -}}appwrapper-validating-webhook-configuration{{- end }}

{{/*
The SHA-256 of files/crd-appwrappers-v1.2.3.yaml: the CRD document of the
install.yaml of the MiLaboratories release v1.2.3-milab.1
(https://github.com/milaboratory/appwrapper/releases/download/v1.2.3-milab.1/install.yaml,
SHA-256 a20ffbf9e87de6ec54d807ed2855c4790ab09a820e647758771070995d4ba09f).
The CRD is the CRD of upstream v1.2.3.
*/}}
{{- define "appwrapper.crdFile" -}}files/crd-appwrappers-v1.2.3.yaml{{- end }}
{{- define "appwrapper.crdSha256" -}}2ea546d82f3505f6b3977a304fd01f200f28c257586fc09f2d6c0adca045242b{{- end }}

{{/*
Common labels. The selector labels are the upstream labels.
*/}}
{{- define "appwrapper.selectorLabels" -}}
app.kubernetes.io/name: appwrapper
control-plane: controller-manager
{{- end }}

{{- define "appwrapper.labels" -}}
app.kubernetes.io/component: controller
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: platforma
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{ include "appwrapper.selectorLabels" . }}
{{- end }}

{{/*
The controller image: <repository>:<tag>@<digest>, or <repository>:<tag>.
An empty image.tag is appwrapper-<appVersion>.
*/}}
{{- define "appwrapper.image" -}}
{{- $img := .Values.image -}}
{{- if not $img.repository -}}
{{- fail "ERROR: image.repository is required." -}}
{{- end -}}
{{- $tag := default (printf "appwrapper-%s" .Chart.AppVersion) $img.tag -}}
{{- if and $img.digest (not (hasPrefix "sha256:" $img.digest)) -}}
{{- fail (printf "ERROR: image.digest must start with \"sha256:\" (got %q)." $img.digest) -}}
{{- end -}}
{{- if $img.digest -}}
{{- printf "%s:%s@%s" $img.repository $tag $img.digest -}}
{{- else -}}
{{- printf "%s:%s" $img.repository $tag -}}
{{- end -}}
{{- end }}

{{/*
The configuration of the controller (config.yaml). The values in
.Values.config, plus the webhook switch (webhooksEnabled) that the chart
controls. With the webhooks on, the chart also sets certManagement: the
controller then makes the webhook certificate. With the webhooks off, the
controller starts no certificate rotator and no webhook (cmd/main.go of the
MiLaboratories build v1.2.3-milab.1).
*/}}
{{- define "appwrapper.config" -}}
{{- $cfg := deepCopy .Values.config -}}
{{- $_ := set $cfg "webhooksEnabled" (.Values.webhooks.enabled | default false) -}}
{{- if .Values.webhooks.enabled -}}
{{- $_ := set $cfg "certManagement" (dict
      "namespace" .Release.Namespace
      "certificateDir" "/tmp/k8s-webhook-server/serving-certs"
      "certificateName" "appwrapper-ca"
      "certificateOrg" "appwrapper"
      "mutatingWebhookConfigName" (include "appwrapper.mutatingWebhookName" .)
      "validatingWebhookConfigName" (include "appwrapper.validatingWebhookName" .)
      "webhookServiceName" (include "appwrapper.webhookServiceName" .)
      "webhookSecretName" (include "appwrapper.webhookSecretName" .)) -}}
{{- end -}}
{{- $aw := default (dict) $cfg.appwrapper -}}
{{- if not $aw.defaultQueueName -}}
{{- $_ := unset $aw "defaultQueueName" -}}
{{- end -}}
{{- if not $aw.maxConcurrentReconciles -}}
{{- $_ := unset $aw "maxConcurrentReconciles" -}}
{{- else if lt (float64 $aw.maxConcurrentReconciles) 0.0 -}}
{{- fail (printf "ERROR: config.appwrapper.maxConcurrentReconciles must not be negative (got %v)." $aw.maxConcurrentReconciles) -}}
{{- end -}}
{{- $ft := default (dict) $aw.faultTolerance -}}
{{- range $k, $v := $ft -}}
{{- if not (or (kindIs "float64" $v) (kindIs "int" $v) (kindIs "int64" $v) (eq (typeOf $v) "json.Number")) -}}
{{- fail (printf "ERROR: config.appwrapper.faultTolerance.%s must be a number (a duration in nanoseconds, for example 300000000000 for 5m), got %v." $k $v) -}}
{{- end -}}
{{- end -}}
{{- /*
The controller does not start when admissionGracePeriod is longer than
warmupGracePeriod. The built-in defaults are 1m and 5m.
*/ -}}
{{- $admission := float64 (dig "admissionGracePeriod" 60000000000 $ft) -}}
{{- $warmup := float64 (dig "warmupGracePeriod" 300000000000 $ft) -}}
{{- if gt $admission $warmup -}}
{{- fail (printf "ERROR: config.appwrapper.faultTolerance.admissionGracePeriod (%.0f ns) must not be longer than warmupGracePeriod (%.0f ns)." $admission $warmup) -}}
{{- end -}}
{{- if not $ft -}}
{{- $_ := unset $aw "faultTolerance" -}}
{{- end -}}
{{- $_ := set $cfg "appwrapper" $aw -}}
{{- toYaml $cfg -}}
{{- end }}
