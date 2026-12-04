# =============================================================================
# Inputs of platforma-tf-services
# =============================================================================
# The input namespace selects where the module installs the charts.
#
# Two object inputs give the values of the chart:
#   infrastructure:  the values that the infrastructure gives. Use the output
#                    `infrastructure` of platforma-tf-services-cluster, or
#                    write the value by hand. The module accepts the value of
#                    `terraform output -json` as it is.
#   backend_service: the values that the administrator sets. The
#                    administrator is the person who installs Platforma.
# Each key of an object input has the path of its chart value, in snake_case.
# A few keys are for Terraform only (for example contract_version, or
# release_name and chart_repository of backend_service). A chart
# value comes from one input only, except the backend image repository and the
# resources of the backend pod: backend_service has priority, and
# infrastructure gives the fallback (chart-values.tf, backend-resources.tf). A value
# that holds a secret is a
# reference {name, key} to a Secret in the namespace. It is never the secret.
#
# This file gives the object inputs the type `any`. Their types, their
# default values and their checks are in inputs/variables.tf. The submodule
# inputs/ converts them to their types and stops the plan on an unknown key
# (a typo).
# =============================================================================

# -----------------------------------------------------------------------------
# Release: the namespace
# -----------------------------------------------------------------------------
variable "namespace" {
  description = "The namespace of the instance (one installation of the Platforma backend). It must exist, and it must be in infrastructure.namespaces."
  type        = string
  default     = "platforma"
  nullable    = false

  # A namespace name is an RFC 1123 label.
  validation {
    condition     = length(var.namespace) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.namespace))
    error_message = "namespace must be an RFC 1123 label (lowercase letters, digits and '-', at most 63 characters)."
  }
}

# -----------------------------------------------------------------------------
# infrastructure
# -----------------------------------------------------------------------------
variable "infrastructure" {
  description = <<-EOT
    The values that the infrastructure gives. Use the output `infrastructure` of
    platforma-tf-services-cluster (the hand-off file of the root `cluster`), or write the value by
    hand. Give it unchanged. The input is strict. A missing required value, a value of a wrong
    type or an unknown key (a typo) stops the plan. A value that is null gets its default.
  EOT
  type        = any
}

# -----------------------------------------------------------------------------
# backend_service
# -----------------------------------------------------------------------------
variable "backend_service" {
  description = <<-EOT
    Required. The values that the administrator sets: debug, the job settings, the Service and
    the TLS of the backend pod, the references to the Secrets, the volume sizes, the data
    libraries, the backend pod, the sign-in, the extra arguments and variables, the logging and
    the cleanup. Exactly one sign-in mode is required: auth.single_user.enabled or auth.providers.
    Required: at least the sign-in (auth) must be set.
    auth.show_user_list_to sets who can get the list of users: users (default), admins or nobody.
  EOT
  type        = any
}
