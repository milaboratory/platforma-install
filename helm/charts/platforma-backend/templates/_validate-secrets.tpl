{{- /*
Checks that each referenced Secret exists in the namespace and has its key.
They run at install and upgrade only: "helm template" has no cluster, and
lookup then gives nothing. validation.checkSecrets: false turns them off.
*/ -}}

{{- /*
One Secret. Args: ctx, name, keys (optional), path, hint, example.
*/ -}}
{{- define "platforma-backend.checkSecret" -}}
{{- $ns := .ctx.Release.Namespace -}}
{{- $sec := lookup "v1" "Secret" $ns .name -}}
{{- if not $sec -}}
{{- fail (printf "ERROR: %s: Secret %q is not in namespace %q.\n\n  Create it:\n    %s\n\n  Or set %s to the name of a Secret that is in the namespace.\n\n  Or set validation.checkSecrets: false, when the installing user cannot read Secrets."
    .hint .name $ns (default "(no example)" .example) .path) -}}
{{- end -}}
{{- $data := default (dict) $sec.data -}}
{{- range $k := default (list) .keys -}}
  {{- if not (hasKey $data $k) -}}
    {{- fail (printf "ERROR: %s: Secret %q in namespace %q has no key %q (keys: [%s]).\n\n  Add the key to the Secret, or set the key in %s.\n\n  Or set validation.checkSecrets: false, when the installing user cannot read Secrets."
        $.hint $.name $ns $k (keys $data | sortAlpha | join ", ") $.path) -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{- /*
All Secret references of the values, as YAML {refs: [{path, name, key, hint}]}.
A reference with no key is a whole Secret (TLS, image pull).
*/ -}}
{{- define "platforma-backend.secretRefs" -}}
{{- $refs := list -}}
{{- $refs = append $refs (dict "path" "secrets.license" "name" .Values.secrets.license.name "key" .Values.secrets.license.key "hint" "Platforma license") -}}
{{- $refs = append $refs (dict "path" "secrets.masterSecret" "name" .Values.secrets.masterSecret.name "key" .Values.secrets.masterSecret.key "hint" "Platforma master secret") -}}
{{- /* Each run asks for its own keys, so only the Secret itself is checked. */ -}}
{{- $jobSecret := include "platforma-backend.jobSecretName" . -}}
{{- if ne $jobSecret .Values.secrets.license.name -}}
  {{- $refs = append $refs (dict "path" "jobs.secrets.name" "name" $jobSecret "keys" (list) "hint" "Secret of the values that jobs can ask for") -}}
{{- end -}}
{{- if include "platforma-backend.auth.singleUser" . -}}
  {{- $t := include "platforma-backend.secretRef" (dict "ref" .Values.auth.singleUser.token "key" "token") | fromYaml -}}
  {{- $refs = append $refs (dict "path" "auth.singleUser.token" "name" $t.name "key" $t.key "hint" "Token of single-user mode") -}}
{{- end -}}
{{- range $i, $p := default (list) .Values.auth.providers -}}
  {{- $base := printf "auth.providers[%d]" $i -}}
  {{- $type := include "platforma-backend.auth.providerType" (dict "provider" $p) -}}
  {{- if eq $type "htpasswd" -}}
    {{- $h := include "platforma-backend.secretRef" (dict "ref" $p.htpasswd.secret "key" "htpasswd") | fromYaml -}}
    {{- $refs = append $refs (dict "path" (printf "%s.htpasswd.secret" $base) "name" $h.name "key" $h.key "hint" (printf "htpasswd file of provider %q" $p.name)) -}}
  {{- end -}}
  {{- if eq $type "sso" -}}
    {{- $cs := include "platforma-backend.secretRef" (dict "ref" $p.sso.clientSecret "key" "client-secret") | fromYaml -}}
    {{- if $cs.name -}}{{- $refs = append $refs (dict "path" (printf "%s.sso.clientSecret" $base) "name" $cs.name "key" $cs.key "hint" (printf "OAuth client secret of provider %q" $p.name)) -}}{{- end -}}
  {{- end -}}
  {{- if eq $type "ldap" -}}
    {{- $bp := include "platforma-backend.secretRef" (dict "ref" $p.ldap.bindPassword "key" "bind-password") | fromYaml -}}
    {{- if $bp.name -}}{{- $refs = append $refs (dict "path" (printf "%s.ldap.bindPassword" $base) "name" $bp.name "key" $bp.key "hint" (printf "LDAP bind password of provider %q" $p.name)) -}}{{- end -}}
    {{- $ca := include "platforma-backend.secretRef" (dict "ref" $p.ldap.trustedCA "key" "ca.crt") | fromYaml -}}
    {{- if $ca.name -}}{{- $refs = append $refs (dict "path" (printf "%s.ldap.trustedCA" $base) "name" $ca.name "key" $ca.key "hint" (printf "LDAP trusted CA of provider %q" $p.name)) -}}{{- end -}}
    {{- $cc := default (dict) $p.ldap.clientCert -}}
    {{- range $part, $dk := dict "cert" "tls.crt" "key" "tls.key" -}}
      {{- $r := include "platforma-backend.secretRef" (dict "ref" (index $cc $part) "key" $dk) | fromYaml -}}
      {{- if $r.name -}}{{- $refs = append $refs (dict "path" (printf "%s.ldap.clientCert.%s" $base $part) "name" $r.name "key" $r.key "hint" (printf "LDAP client certificate (%s) of provider %q" $part $p.name)) -}}{{- end -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- $stores := list -}}
{{- if eq (include "platforma-backend.primaryStorageType" .) "s3" -}}
  {{- $stores = append $stores (dict "path" "primaryStorage.s3.secret" "secret" .Values.primaryStorage.s3.secret "hint" "Primary storage") -}}
{{- end -}}
{{- range $i, $lib := default (list) .Values.dataLibraries -}}
  {{- if $lib.s3 -}}
    {{- $stores = append $stores (dict "path" (printf "dataLibraries[%d].s3.secret" $i) "secret" $lib.s3.secret "hint" (printf "Data library %q" $lib.id)) -}}
  {{- end -}}
{{- end -}}
{{- range $s := $stores -}}
  {{- $sec := default (dict) $s.secret -}}
  {{- range $part := list "accessKey" "secretKey" -}}
    {{- $r := default (dict) (index $sec $part) -}}
    {{- if $r.name -}}{{- $refs = append $refs (dict "path" (printf "%s.%s" $s.path $part) "name" $r.name "key" $r.key "hint" (printf "%s S3 %s" $s.hint $part)) -}}{{- end -}}
  {{- end -}}
{{- end -}}
{{- range $i, $v := default (list) .Values.env.secretVariables -}}
  {{- $refs = append $refs (dict "path" (printf "env.secretVariables[%d].secret" $i) "name" $v.secret.name "key" $v.secret.key "hint" (printf "Variable %q" $v.name)) -}}
{{- end -}}
{{- if .Values.network.tls.enabled -}}
  {{- $refs = append $refs (dict "path" "network.tls.secret" "name" .Values.network.tls.secret.name "keys" (list "tls.crt" "tls.key") "hint" "TLS of the backend pod") -}}
{{- end -}}
{{- range $ep := (include "platforma-backend.entryPoints" . | fromYaml).items -}}
  {{- if and (eq $ep.type "ingress") $ep.ingress.tlsSecretName -}}
    {{- $refs = append $refs (dict "path" (printf "%s.ingress.tlsSecret" $ep.path) "name" $ep.ingress.tlsSecretName "keys" (list "tls.crt" "tls.key") "hint" (printf "TLS of the Ingress of %s" $ep.host)) -}}
  {{- end -}}
{{- end -}}
{{- range $i, $ps := (include "platforma-backend.imagePullSecrets" . | fromYamlArray) -}}
  {{- $refs = append $refs (dict "path" (printf "backend.image.pullSecrets[%d]" $i) "name" $ps.name "keys" (list) "hint" "Image pull Secret") -}}
{{- end -}}
{{- range $i, $ps := (include "platforma-backend.jobImagePullSecrets" . | fromYamlArray) -}}
  {{- $refs = append $refs (dict "path" (printf "jobs.image.pullSecrets[%d]" $i) "name" $ps.name "keys" (list) "hint" "Image pull Secret of the job pods") -}}
{{- end -}}
{{- if .Values.cleanup.appWrappers.enabled -}}
{{- range $i, $ps := (include "platforma-backend.cleanupImagePullSecrets" . | fromYamlArray) -}}
  {{- $refs = append $refs (dict "path" (printf "cleanup.appWrappers.image.pullSecrets[%d]" $i) "name" $ps.name "keys" (list) "hint" "Image pull Secret of the cleanup job") -}}
{{- end -}}
{{- end -}}
{{- toYaml (dict "refs" $refs) -}}
{{- end -}}

{{- define "platforma-backend.validateSecrets" -}}
{{- if and .Values.validation.checkSecrets (lookup "v1" "Namespace" "" .Release.Namespace) -}}
  {{- range $r := (include "platforma-backend.secretRefs" . | fromYaml).refs -}}
    {{- $keys := $r.keys -}}
    {{- if not (hasKey $r "keys") -}}{{- $keys = list $r.key -}}{{- end -}}
    {{- include "platforma-backend.checkSecret" (dict
          "ctx" $
          "name" $r.name
          "keys" $keys
          "path" $r.path
          "hint" $r.hint
          "example" (printf "kubectl -n %s create secret generic %s --from-literal=%s=<value>" $.Release.Namespace $r.name (default "<key>" $r.key))) -}}
  {{- end -}}
{{- end -}}
{{- end -}}
