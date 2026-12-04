# =============================================================================
# Inputs of platforma-tf-services-cluster
# =============================================================================
# cluster_config (required): the description of the cluster. It comes from
# platforma-tf-cloud-cluster, or you write it by hand. The module accepts the
# value of `terraform output -json`.
# components (optional): what the module installs and creates.
#
# The object inputs have the type any in this file. Their types, their default
# values and their checks are in inputs/variables.tf. The submodule inputs/
# converts them to their types and refuses unknown keys (typos).
# =============================================================================

variable "cluster_config" {
  description = <<-EOT
    The description of the cluster: contract_version, the Platforma namespaces,
    the node pools (backend, ui, batch, optional gpu), the autoscaling settings
    and the cloud values. autoscaling.enabled selects the quota rule. The module
    copies cloud_values to the output `infrastructure` (the null keys of the
    entry points are dropped). It also reads two of them for the RBAC of the
    backend: the backend ServiceAccount and the Gateway implementations.
    The input is strict. A missing required value, a value of a wrong type or an
    unknown key (a typo) stops the plan.
  EOT
  type        = any
}

variable "components" {
  description = <<-EOT
    What the module installs and creates, and where it gets them. When the
    module does not install a component (install = false), the component must
    be in the cluster already. The module checks it at plan.
    The module pins the versions of Kueue and AppWrapper and of their images
    (the AppWrapper chart pins its image). chart_repository and image.repository change only
    the source. A mirror must hold the same versions.
    The admission webhooks of AppWrapper are off by default
    (appwrapper.webhooks_enabled = false). Set true when other users can create
    AppWrappers in the cluster.
  EOT
  type        = any
  default     = null
}
