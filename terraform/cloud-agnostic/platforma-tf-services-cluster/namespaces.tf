# =============================================================================
# Namespaces
# =============================================================================
# components.namespaces.create = true: the module creates the namespaces of
# cluster_config.namespaces. With false, the namespaces must exist already
# (checks.tf).
# The namespaces of Kueue and of AppWrapper exist only when the module installs
# these components.
# =============================================================================

# The Platforma namespaces. Their names are input values, so they are the keys.
resource "kubernetes_namespace_v1" "platforma" {
  for_each = local.namespaces_create ? toset(module.inputs.cluster_config.namespaces) : toset([])

  metadata {
    name   = each.value
    labels = local.labels
  }

  # A destroy of the root services removes the Services and the routes at
  # once. But the load balancer controller of the cloud deletes its cloud
  # objects some minutes later. Until then, it keeps finalizers on its own
  # objects in the namespace (for example a GKE NEG, or an AWS target group
  # binding). The namespace stays in the state "Terminating" while such an
  # object exists. When the namespace is gone, the controller is done.
  # The default wait of the provider is 5 minutes, and that is not always
  # sufficient: in a GKE test, the namespace was gone 16 minutes after the
  # destroy of the root services. If the wait still ends too early, run the
  # destroy again.
  timeouts {
    delete = "30m"
  }
}

locals {
  # The namespace of each component that the module installs.
  component_namespaces = merge(
    local.kueue_install ? { kueue = local.kueue_namespace } : {},
    local.appwrapper_install ? { appwrapper = local.appwrapper_namespace } : {},
  )
}

# The namespaces of Kueue and AppWrapper.
resource "kubernetes_namespace_v1" "component" {
  for_each = local.component_namespaces

  metadata {
    name   = each.value
    labels = local.labels
  }
}
