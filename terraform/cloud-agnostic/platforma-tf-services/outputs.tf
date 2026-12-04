# =============================================================================
# Outputs
# =============================================================================
# The outputs show what the module installed and how to connect to it. They
# hold no secret: only references to Secrets.
# =============================================================================

output "release" {
  description = "The Helm release of the backend: name, namespace, chart, chart version and app version."
  value = {
    name      = helm_release.platforma_backend.name
    namespace = helm_release.platforma_backend.namespace
    chart     = local.chart_name
    version   = local.versions.platforma_backend_chart
    # The app version is known only after the install. try() gives null
    # before that.
    app_version = try(helm_release.platforma_backend.metadata.app_version, null)
  }
}

output "entry_points" {
  description = "The entry points of the backend: the host that the Desktop App connects to, and how the traffic gets to the backend (the Gateway <namespace>/<name>, or the IngressClass)."
  value = [
    # Each entry point sets exactly one of gateway and ingress.
    for ep in module.inputs.infrastructure.network.entry_points : {
      host = ep.host
      type = ep.gateway != null ? "gateway" : "ingress"
      via  = ep.gateway != null ? "${ep.gateway.namespace}/${ep.gateway.name}" : ep.ingress.class_name
    }
  ]
}

output "chart_values" {
  description = "The values that the module gives to the chart platforma-backend, as YAML. For debugging: `terraform output -raw chart_values > values.yaml`, then `helm template`. The values hold no secret: only references to Secrets."
  value       = local.chart_values_yaml
}

output "versions" {
  description = "The contract version and the pinned chart version of this release of the module."
  value = {
    contract_version        = max(local.supported_contract_versions...)
    platforma_backend_chart = local.versions.platforma_backend_chart
  }
}
