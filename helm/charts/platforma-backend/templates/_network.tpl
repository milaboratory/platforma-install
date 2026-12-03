{{/*
=============================================================================
Entry points (network.entryPoints)
=============================================================================
Each entry point is one host and one way in: a route to a Gateway, or an
Ingress. All entry points send the traffic to the one Service <release>.
*/}}

{{/* The implementations of a Gateway that the chart knows. */}}
{{- define "platforma-backend.gatewayImplementations" -}}
{{- toYaml (list "aws-load-balancer-controller" "gke-gateway" "azure-agc" "generic") -}}
{{- end }}

{{/*
Name of the route or of the Ingress of one entry point: <release>-<host>.
The name comes from the host, so a change of the order of the list does not
change the names. "." and other characters that are not allowed become "-",
"*" becomes "wildcard". A name longer than 63 characters is cut, and a hash
of the host is added to keep it unique. Args: ctx, host.
*/}}
{{- define "platforma-backend.entryPointName" -}}
{{- $full := include "platforma-backend.fullname" .ctx -}}
{{- $host := lower .host -}}
{{- $part := regexReplaceAll "[^a-z0-9-]+" (replace "*" "wildcard" $host) "-" | trimAll "-" -}}
{{- $name := printf "%s-%s" $full $part -}}
{{- if gt (len $name) 63 -}}
  {{- $name = printf "%s-%s" (regexReplaceAll "-+$" (trunc 54 $name) "") (sha256sum $host | trunc 8) -}}
{{- end -}}
{{- $name -}}
{{- end }}

{{/*
The entry points with all defaults, as YAML {items: [...]}. Each item has:
path, host, name, type ("gateway" or "ingress") and the block of its type.
An error in network.entryPoints stops the render here, so that each
template that uses the entry points gets the same message.
*/}}
{{- define "platforma-backend.entryPoints" -}}
{{- $eps := .Values.network.entryPoints -}}
{{- if kindIs "invalid" $eps -}}{{- $eps = list -}}{{- end -}}
{{- $impls := include "platforma-backend.gatewayImplementations" . | fromYamlArray -}}
{{- $hosts := dict -}}
{{- $names := dict -}}
{{- $items := list -}}
{{- range $i, $ep := $eps -}}
  {{- $path := printf "network.entryPoints[%d]" $i -}}
  {{- $host := toString (default "" $ep.host) -}}
  {{- if not $host -}}
    {{- fail (printf "ERROR: %s.host is required: the host name of the entry point, for example platforma.example.com." $path) -}}
  {{- end -}}
  {{- if not (regexMatch "^(\\*\\.)?([a-z0-9]([-a-z0-9]*[a-z0-9])?\\.)*[a-z0-9]([-a-z0-9]*[a-z0-9])?$" (lower $host)) -}}
    {{- fail (printf "ERROR: %s.host must be a DNS name, for example platforma.example.com (got %q)." $path $host) -}}
  {{- end -}}
  {{- $key := lower $host -}}
  {{- if hasKey $hosts $key -}}
    {{- fail (printf "ERROR: network.entryPoints has the host %q more than one time (%s and %s). Each host is in the list one time only." $host (get $hosts $key) $path) -}}
  {{- end -}}
  {{- $hosts = set $hosts $key $path -}}
  {{- $types := list -}}
  {{- range $t := list "gateway" "ingress" -}}
    {{- if not (kindIs "invalid" (index $ep $t)) -}}{{- $types = append $types $t -}}{{- end -}}
  {{- end -}}
  {{- if ne (len $types) 1 -}}
    {{- fail (printf "ERROR: %s (%q) must set exactly one of gateway and ingress (got: %s)." $path $host (default "none" (join ", " $types))) -}}
  {{- end -}}
  {{- $type := first $types -}}
  {{- $name := include "platforma-backend.entryPointName" (dict "ctx" $ "host" $host) -}}
  {{- if hasKey $names $name -}}
    {{- fail (printf "ERROR: %s and %s get the same object name %q. Their hosts differ only in characters that a name cannot have." (get $names $name) $path $name) -}}
  {{- end -}}
  {{- $names = set $names $name $path -}}
  {{- $item := dict "path" $path "host" $key "name" $name "type" $type -}}
  {{- $cfg := index $ep $type -}}
  {{- $ann := default (dict) $cfg.annotations -}}
  {{- if eq $type "gateway" -}}
    {{- $impl := toString (default "" $cfg.implementation) -}}
    {{- if not $impl -}}
      {{- fail (printf "ERROR: %s.gateway.implementation is required. One of: %s." $path (join ", " $impls)) -}}
    {{- end -}}
    {{- if not (has $impl $impls) -}}
      {{- fail (printf "ERROR: %s.gateway.implementation must be one of %s (got %q)." $path (join ", " $impls) $impl) -}}
    {{- end -}}
    {{- $gw := dict "name" "platforma-gateway" "namespace" "platforma-gateway" "sectionName" "platforma" "implementation" $impl "annotations" $ann -}}
    {{- range $k := list "name" "namespace" "sectionName" -}}
      {{- if hasKey $cfg $k -}}{{- $_ := set $gw $k (toString (default "" (index $cfg $k))) -}}{{- end -}}
    {{- end -}}
    {{- if not $gw.name -}}
      {{- fail (printf "ERROR: %s.gateway.name is required: the name of the Gateway. Remove it to use platforma-gateway." $path) -}}
    {{- end -}}
    {{- $_ := set $item "gateway" $gw -}}
  {{- else -}}
    {{- if not $cfg.className -}}
      {{- fail (printf "ERROR: %s.ingress.className is required: the IngressClass of the controller." $path) -}}
    {{- end -}}
    {{- $tls := default (dict) $cfg.tlsSecret -}}
    {{- $_ := set $item "ingress" (dict "className" (toString $cfg.className) "annotations" $ann "tlsSecretName" (toString (default "" $tls.name))) -}}
  {{- end -}}
  {{- $items = append $items $item -}}
{{- end -}}
{{- toYaml (dict "items" $items) -}}
{{- end }}

{{/*
"true" when an entry point is a route to a Gateway.
*/}}
{{- define "platforma-backend.hasGatewayEntryPoint" -}}
{{- range $ep := (include "platforma-backend.entryPoints" . | fromYaml).items -}}
  {{- if eq $ep.type "gateway" -}}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
appProtocol of the gRPC port of the Service. "" = none.
*/}}
{{- define "platforma-backend.grpcAppProtocol" -}}
{{- $ap := .Values.network.service.appProtocol -}}
{{- if kindIs "invalid" $ap -}}
  {{- if and (include "platforma-backend.hasGatewayEntryPoint" .) (not .Values.network.tls.enabled) -}}kubernetes.io/h2c{{- end -}}
{{- else -}}
  {{- toString $ap -}}
{{- end -}}
{{- end }}
