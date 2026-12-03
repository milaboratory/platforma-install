{{/*
=============================================================================
Sign-in: auth.singleUser or auth.providers
=============================================================================
Single-user mode gives the token to the backend in the variable PL_AUTH_TOKEN
(the flag --auth-token). The providers use the flags --auth.*. The backend
reads the htpasswd file, the OAuth client secret and the LDAP TLS files from
paths. The chart mounts each Secret in the directory of its provider:
/etc/platforma/secrets/auth/<name>/. The LDAP bind password is a file too
(--auth.ldap.bind-password-file). No secret goes in the arguments.
*/}}

{{- define "platforma-backend.path.authSecrets" -}}{{ include "platforma-backend.path.secrets" . }}/auth{{- end }}

{{/* Directory of the Secrets of one provider. Args: ctx, id. */}}
{{- define "platforma-backend.auth.providerPath" -}}
{{- printf "%s/%s" (include "platforma-backend.path.authSecrets" .ctx) .id -}}
{{- end }}

{{/* "true" when auth.providers has entries. */}}
{{- define "platforma-backend.auth.providersEnabled" -}}
{{- if gt (len (default (list) .Values.auth.providers)) 0 -}}true{{- end -}}
{{- end }}

{{/* "true" in single-user mode. */}}
{{- define "platforma-backend.auth.singleUser" -}}
{{- if (default (dict) .Values.auth.singleUser).enabled -}}true{{- end -}}
{{- end }}

{{/*
The type of one provider: the block that it sets (sso, ldap or htpasswd).
Args: provider. Empty when it sets none.
*/}}
{{- define "platforma-backend.auth.providerType" -}}
{{- $p := .provider -}}
{{- $types := list -}}
{{- range $t := list "sso" "ldap" "htpasswd" -}}
  {{- if index $p $t -}}{{- $types = append $types $t -}}{{- end -}}
{{- end -}}
{{- join "," $types -}}
{{- end }}

{{/*
A Secret reference {name, key} as YAML, with a default key. Args: ref, key.
*/}}
{{- define "platforma-backend.secretRef" -}}
{{- $r := .ref -}}
{{- if not (kindIs "map" $r) -}}{{- $r = dict -}}{{- end -}}
{{- toYaml (dict "name" (default "" $r.name) "key" (default .key $r.key)) -}}
{{- end }}

{{/*
Checks of auth.providers that the backend does at start. The render stops
here instead.
*/}}
{{- define "platforma-backend.auth.validate" -}}
{{- $single := include "platforma-backend.auth.singleUser" . -}}
{{- $providers := include "platforma-backend.auth.providersEnabled" . -}}
{{- if and $single $providers -}}
  {{- fail "ERROR: auth.singleUser.enabled is true and auth.providers is not empty.\n\nSet exactly one sign-in mode: single-user mode, or sign-in providers." -}}
{{- end -}}
{{- if and (not $single) (not $providers) -}}
  {{- fail "ERROR: no sign-in mode: auth.singleUser.enabled is false and auth.providers is empty.\n\nSet exactly one of them." -}}
{{- end -}}
{{- if $single -}}
  {{- $t := include "platforma-backend.secretRef" (dict "ref" .Values.auth.singleUser.token "key" "token") | fromYaml -}}
  {{- if not $t.name -}}
    {{- fail "ERROR: auth.singleUser.token.name is required in single-user mode: the Secret with the token." -}}
  {{- end -}}
{{- end -}}
{{- $seen := dict -}}
{{- range $i, $p := default (list) .Values.auth.providers -}}
  {{- if not (kindIs "map" $p) -}}
    {{- fail (printf "ERROR: auth.providers[%d] must be an object with a name and one of sso, ldap or htpasswd." $i) -}}
  {{- end -}}
  {{- if not $p.name -}}
    {{- fail (printf "ERROR: auth.providers[%d] has no name. The name is the ID of the provider." $i) -}}
  {{- end -}}
  {{- $name := toString $p.name -}}
  {{- if or (gt (len $name) 40) (not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?$" $name)) -}}
    {{- fail (printf "ERROR: auth.providers[%d].name %q must be a lowercase RFC 1123 name (a-z, 0-9, '-') of at most 40 characters." $i $name) -}}
  {{- end -}}
  {{- if hasKey $seen $name -}}
    {{- fail (printf "ERROR: auth.providers has the name %q more than once. Each provider needs its own name." $name) -}}
  {{- end -}}
  {{- $seen = set $seen $name true -}}
  {{- $type := include "platforma-backend.auth.providerType" (dict "provider" $p) -}}
  {{- if not $type -}}
    {{- fail (printf "ERROR: auth.providers[%d] (%q) sets none of sso, ldap and htpasswd. Set one of them." $i $name) -}}
  {{- end -}}
  {{- if contains "," $type -}}
    {{- fail (printf "ERROR: auth.providers[%d] (%q) sets more than one of sso, ldap and htpasswd (%s). Set one of them." $i $name $type) -}}
  {{- end -}}
  {{- if eq $type "sso" -}}
    {{- if not $p.sso.issuer -}}{{- fail (printf "ERROR: auth.providers[%d].sso.issuer is required." $i) -}}{{- end -}}
    {{- if not $p.sso.clientID -}}{{- fail (printf "ERROR: auth.providers[%d].sso.clientID is required." $i) -}}{{- end -}}
  {{- end -}}
  {{- if eq $type "ldap" -}}
    {{- if not $p.ldap.url -}}{{- fail (printf "ERROR: auth.providers[%d].ldap.url is required." $i) -}}{{- end -}}
    {{- $cc := default (dict) $p.ldap.clientCert -}}
    {{- if kindIs "map" $cc -}}
      {{- $c := include "platforma-backend.secretRef" (dict "ref" $cc.cert "key" "tls.crt") | fromYaml -}}
      {{- $k := include "platforma-backend.secretRef" (dict "ref" $cc.key "key" "tls.key") | fromYaml -}}
      {{- if or (and $c.name (not $k.name)) (and $k.name (not $c.name)) -}}
        {{- fail (printf "ERROR: auth.providers[%d].ldap.clientCert needs both cert and key, each a Secret reference {name, key}." $i) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- if eq $type "htpasswd" -}}
    {{- $h := include "platforma-backend.secretRef" (dict "ref" $p.htpasswd.secret "key" "htpasswd") | fromYaml -}}
    {{- if not $h.name -}}
      {{- fail (printf "ERROR: auth.providers[%d].htpasswd.secret.name is required: the Secret with the htpasswd file." $i) -}}
    {{- end -}}
  {{- end -}}
  {{- if and (default (dict) $p.google).groupFetch (ne $type "sso") -}}
    {{- fail (printf "ERROR: auth.providers[%d].google.groupFetch is only for an sso provider." $i) -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
All --auth.* flags of all providers, as a YAML list. toYaml quotes each
item, so a backslash in a regular expression stays as it is.
*/}}
{{- define "platforma-backend.auth.providerArgs" -}}
{{- $ctx := . -}}
{{- $args := list -}}
{{- /* Each field in mapFields is an extension field. auth.extensionFields declares more of them. */ -}}
{{- $extensionFields := default (list) .Values.auth.extensionFields -}}
{{- range $p := default (list) $ctx.Values.auth.providers -}}
  {{- range $field, $claim := default (dict) $p.mapFields -}}
    {{- $extensionFields = append $extensionFields $field -}}
  {{- end -}}
{{- end -}}
{{- range $f := $extensionFields | uniq | sortAlpha -}}
  {{- $args = append $args (printf "--auth.extension-field=%s" $f) -}}
{{- end -}}
{{- range $i, $p := default (list) $ctx.Values.auth.providers -}}
  {{- $id := $p.name -}}
  {{- $dir := include "platforma-backend.auth.providerPath" (dict "ctx" $ctx "id" $id) -}}
  {{- $type := include "platforma-backend.auth.providerType" (dict "provider" $p) -}}
  {{- $args = append $args (printf "--auth.provider-id=%s" $id) -}}
  {{- $args = append $args (printf "--auth.provider-type=%s=%s" $id $type) -}}

  {{- if eq $type "sso" -}}
    {{- $sso := $p.sso -}}
    {{- $args = append $args (printf "--auth.sso.issuer=%s=%s" $id $sso.issuer) -}}
    {{- $args = append $args (printf "--auth.sso.client-id=%s=%s" $id (toString $sso.clientID)) -}}
    {{- if $sso.scopes -}}{{- $args = append $args (printf "--auth.sso.scopes=%s=%s" $id $sso.scopes) -}}{{- end -}}
    {{- if $sso.resource -}}{{- $args = append $args (printf "--auth.sso.resource=%s=%s" $id $sso.resource) -}}{{- end -}}
    {{- if $sso.prompt -}}{{- $args = append $args (printf "--auth.sso.prompt=%s=%s" $id $sso.prompt) -}}{{- end -}}
    {{- if $sso.accessType -}}{{- $args = append $args (printf "--auth.sso.access-type=%s=%s" $id $sso.accessType) -}}{{- end -}}
    {{- if $sso.userIDClaim -}}{{- $args = append $args (printf "--auth.sso.user-id-claim=%s=%s" $id $sso.userIDClaim) -}}{{- end -}}
    {{- if $sso.subjectTokenSource -}}{{- $args = append $args (printf "--auth.sso.subject-token-source=%s=%s" $id $sso.subjectTokenSource) -}}{{- end -}}
    {{- range $port := default (list) $sso.redirectPorts -}}
      {{- $args = append $args (printf "--auth.sso.redirect-port=%s=%v" $id $port) -}}
    {{- end -}}
    {{- range $alg := default (list) $sso.jwtAlgorithms -}}
      {{- $args = append $args (printf "--auth.sso.jwt-algorithm=%s=%s" $id $alg) -}}
    {{- end -}}
    {{- $cs := include "platforma-backend.secretRef" (dict "ref" $sso.clientSecret "key" "client-secret") | fromYaml -}}
    {{- if $cs.name -}}
      {{- $args = append $args (printf "--auth.sso.client-secret-file=%s=%s/client-secret" $id $dir) -}}
    {{- end -}}
  {{- end -}}

  {{- if eq $type "htpasswd" -}}
    {{- $args = append $args (printf "--auth.htpasswd.file=%s=%s/htpasswd" $id $dir) -}}
  {{- end -}}

  {{- if eq $type "ldap" -}}
    {{- $ldap := $p.ldap -}}
    {{- $args = append $args (printf "--auth.ldap.url=%s=%s" $id $ldap.url) -}}
    {{- if $ldap.userDN -}}{{- $args = append $args (printf "--auth.ldap.user-dn=%s=%s" $id $ldap.userDN) -}}{{- end -}}
    {{- if $ldap.bindDN -}}{{- $args = append $args (printf "--auth.ldap.bind-dn=%s=%s" $id $ldap.bindDN) -}}{{- end -}}
    {{- if (include "platforma-backend.secretRef" (dict "ref" $ldap.bindPassword "key" "bind-password") | fromYaml).name -}}
      {{- $args = append $args (printf "--auth.ldap.bind-password-file=%s=%s/ldap-bind/bind-password" $id $dir) -}}
    {{- end -}}
    {{- if $ldap.baseDN -}}{{- $args = append $args (printf "--auth.ldap.base-dn=%s=%s" $id $ldap.baseDN) -}}{{- end -}}
    {{- if $ldap.userFilter -}}{{- $args = append $args (printf "--auth.ldap.user-filter=%s=%s" $id $ldap.userFilter) -}}{{- end -}}
    {{- range $rule := default (list) $ldap.searchRules -}}
      {{- $args = append $args (printf "--auth.ldap.search-rule=%s=%s" $id $rule) -}}
    {{- end -}}
    {{- if $ldap.groupBaseDN -}}{{- $args = append $args (printf "--auth.ldap.group-base-dn=%s=%s" $id $ldap.groupBaseDN) -}}{{- end -}}
    {{- if $ldap.startTLS -}}{{- $args = append $args (printf "--auth.ldap.start-tls=%s=true" $id) -}}{{- end -}}
    {{- if $ldap.insecureTLS -}}{{- $args = append $args (printf "--auth.ldap.insecure-tls=%s=true" $id) -}}{{- end -}}
    {{- $ca := include "platforma-backend.secretRef" (dict "ref" $ldap.trustedCA "key" "ca.crt") | fromYaml -}}
    {{- if $ca.name -}}
      {{- $args = append $args (printf "--auth.ldap.trusted-ca=%s=%s/ldap-ca/ca.crt" $id $dir) -}}
    {{- end -}}
    {{- $cc := default (dict) $ldap.clientCert -}}
    {{- if (include "platforma-backend.secretRef" (dict "ref" $cc.cert "key" "tls.crt") | fromYaml).name -}}
      {{- $args = append $args (printf "--auth.ldap.client-cert=%s=%s/ldap-client/tls.crt,%s/ldap-client/tls.key" $id $dir $dir) -}}
    {{- end -}}
  {{- end -}}

  {{- if $p.title -}}{{- $args = append $args (printf "--auth.title=%s=%s" $id $p.title) -}}{{- end -}}
  {{- if $p.description -}}{{- $args = append $args (printf "--auth.description=%s=%s" $id $p.description) -}}{{- end -}}

  {{- if $p.lookUpAttr -}}{{- $args = append $args (printf "--auth.look-up-attr=%s=%s" $id $p.lookUpAttr) -}}{{- end -}}
  {{- if $p.trustUnverifiedEmail -}}{{- $args = append $args (printf "--auth.trust-unverified-email=%s=true" $id) -}}{{- end -}}
  {{- if $p.createUsers -}}{{- $args = append $args (printf "--auth.create-users=%s=true" $id) -}}{{- end -}}
  {{- $map := default (dict) $p.map -}}
  {{- if $map.login -}}{{- $args = append $args (printf "--auth.map.login=%s=%s" $id $map.login) -}}{{- end -}}
  {{- if $map.email -}}{{- $args = append $args (printf "--auth.map.email=%s=%s" $id $map.email) -}}{{- end -}}
  {{- if $map.displayName -}}{{- $args = append $args (printf "--auth.map.display-name=%s=%s" $id $map.displayName) -}}{{- end -}}
  {{- if $map.fullName -}}{{- $args = append $args (printf "--auth.map.full-name=%s=%s" $id $map.fullName) -}}{{- end -}}
  {{- if $map.groups -}}{{- $args = append $args (printf "--auth.map.groups=%s=%s" $id $map.groups) -}}{{- end -}}
  {{- range $field, $claim := default (dict) $p.mapFields -}}
    {{- $args = append $args (printf "--auth.map-field=%s.%s=%s" $id $field $claim) -}}
  {{- end -}}

  {{- range $login := default (list) $p.adminUsers -}}
    {{- $args = append $args (printf "--auth.admin-user=%s=%s" $id $login) -}}
  {{- end -}}
  {{- $roles := default (dict) $p.roles -}}
  {{- range $rule := default (list) $roles.groups -}}
    {{- $args = append $args (printf "--auth.role.group=%s=%s" $id $rule) -}}
  {{- end -}}
  {{- range $rule := default (list) $roles.groupRegexps -}}
    {{- $args = append $args (printf "--auth.role.group-regex=%s=%s" $id $rule) -}}
  {{- end -}}
  {{- range $rule := default (list) $roles.attrRegexps -}}
    {{- $args = append $args (printf "--auth.role.attr-regex=%s=%s" $id $rule) -}}
  {{- end -}}

  {{- $google := default (dict) $p.google -}}
  {{- if $google.groupFetch -}}
    {{- $args = append $args (printf "--auth.google-group-fetch=%s=true" $id) -}}
    {{- if $google.apiTimeout -}}{{- $args = append $args (printf "--auth.google-api-timeout=%s=%v" $id $google.apiTimeout) -}}{{- end -}}
    {{- if $google.apiRetries -}}{{- $args = append $args (printf "--auth.google-api-retries=%s=%v" $id $google.apiRetries) -}}{{- end -}}
  {{- end -}}
{{- end -}}
{{- if $args -}}{{- toYaml $args -}}{{- end -}}
{{- end }}

{{/*
volumeMounts of the Secrets of the providers. One directory for each provider.
*/}}
{{- define "platforma-backend.auth.providerVolumeMounts" -}}
{{- $ctx := . -}}
{{- range $p := default (list) $ctx.Values.auth.providers }}
{{- $id := $p.name }}
{{- $dir := include "platforma-backend.auth.providerPath" (dict "ctx" $ctx "id" $id) }}
{{- $type := include "platforma-backend.auth.providerType" (dict "provider" $p) }}
{{- if eq $type "htpasswd" }}
- name: auth-{{ $id }}-htpasswd
  mountPath: {{ $dir }}
  readOnly: true
{{- end }}
{{- if and (eq $type "sso") (include "platforma-backend.secretRef" (dict "ref" $p.sso.clientSecret "key" "client-secret") | fromYaml).name }}
- name: auth-{{ $id }}-client-secret
  mountPath: {{ $dir }}
  readOnly: true
{{- end }}
{{- if eq $type "ldap" }}
{{- if (include "platforma-backend.secretRef" (dict "ref" $p.ldap.bindPassword "key" "bind-password") | fromYaml).name }}
- name: auth-{{ $id }}-ldap-bind
  mountPath: {{ $dir }}/ldap-bind
  readOnly: true
{{- end }}
{{- if (include "platforma-backend.secretRef" (dict "ref" $p.ldap.trustedCA "key" "ca.crt") | fromYaml).name }}
- name: auth-{{ $id }}-ldap-ca
  mountPath: {{ $dir }}/ldap-ca
  readOnly: true
{{- end }}
{{- if (include "platforma-backend.secretRef" (dict "ref" (default (dict) $p.ldap.clientCert).cert "key" "tls.crt") | fromYaml).name }}
- name: auth-{{ $id }}-ldap-client
  mountPath: {{ $dir }}/ldap-client
  readOnly: true
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
volumes of the Secrets of the providers.
*/}}
{{- define "platforma-backend.auth.providerVolumes" -}}
{{- $ctx := . -}}
{{- range $p := default (list) $ctx.Values.auth.providers }}
{{- $id := $p.name }}
{{- $type := include "platforma-backend.auth.providerType" (dict "provider" $p) }}
{{- if eq $type "htpasswd" }}
{{- $hs := include "platforma-backend.secretRef" (dict "ref" $p.htpasswd.secret "key" "htpasswd") | fromYaml }}
- name: auth-{{ $id }}-htpasswd
  secret:
    secretName: {{ $hs.name }}
    items:
      - key: {{ $hs.key }}
        path: htpasswd
{{- end }}
{{- if eq $type "sso" }}
{{- $cs := include "platforma-backend.secretRef" (dict "ref" $p.sso.clientSecret "key" "client-secret") | fromYaml }}
{{- if $cs.name }}
- name: auth-{{ $id }}-client-secret
  secret:
    secretName: {{ $cs.name }}
    items:
      - key: {{ $cs.key }}
        path: client-secret
{{- end }}
{{- end }}
{{- if eq $type "ldap" }}
{{- $bp := include "platforma-backend.secretRef" (dict "ref" $p.ldap.bindPassword "key" "bind-password") | fromYaml }}
{{- if $bp.name }}
- name: auth-{{ $id }}-ldap-bind
  secret:
    secretName: {{ $bp.name }}
    {{- /* Read by the user and the group (fsGroup) of the backend; the backend runs as non-root. */}}
    defaultMode: 0440
    items:
      - key: {{ $bp.key }}
        path: bind-password
{{- end }}
{{- $ca := include "platforma-backend.secretRef" (dict "ref" $p.ldap.trustedCA "key" "ca.crt") | fromYaml }}
{{- if $ca.name }}
- name: auth-{{ $id }}-ldap-ca
  secret:
    secretName: {{ $ca.name }}
    items:
      - key: {{ $ca.key }}
        path: ca.crt
{{- end }}
{{- $cc := default (dict) $p.ldap.clientCert }}
{{- $c := include "platforma-backend.secretRef" (dict "ref" $cc.cert "key" "tls.crt") | fromYaml }}
{{- $k := include "platforma-backend.secretRef" (dict "ref" $cc.key "key" "tls.key") | fromYaml }}
{{- if $c.name }}
{{- /* The certificate and the key can be in two Secrets. One projected volume holds both. */}}
- name: auth-{{ $id }}-ldap-client
  projected:
    sources:
      - secret:
          name: {{ $c.name }}
          items:
            - key: {{ $c.key }}
              path: tls.crt
      - secret:
          name: {{ $k.name }}
          items:
            - key: {{ $k.key }}
              path: tls.key
{{- end }}
{{- end }}
{{- end }}
{{- end }}
