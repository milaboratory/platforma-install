# =============================================================================
# Outputs: the inputs after the type conversion and the checks
# =============================================================================
# The main module reads the inputs only through these outputs, never through
# its own variables. Each output has a precondition: no unknown key in the
# input (unknown-keys.tf). So every use of an input waits for this check, and
# a typo stops the plan before the module uses a default value instead.
# =============================================================================

locals {
  # The contract versions that this release of the module accepts. The contract
  # is the agreement between the infrastructure and the backend service.
  # platforma-tf-services-cluster writes the version into its output
  # `infrastructure`.
  supported_contract_versions = [1]
}

output "infrastructure" {
  description = "The input infrastructure after the type conversion, the default values and the checks."
  value       = var.infrastructure

  precondition {
    condition     = length(local.unknown_keys.infrastructure) == 0
    error_message = "infrastructure: unknown keys: ${join(", ", local.unknown_keys.infrastructure)}. Check the names of the keys."
  }

  precondition {
    condition     = contains(local.supported_contract_versions, var.infrastructure.contract_version)
    error_message = "infrastructure.contract_version: this release of platforma-tf-services supports the contract versions ${jsonencode(local.supported_contract_versions)} only."
  }
}

output "supported_contract_versions" {
  description = "The contract versions that this release of the module accepts."
  value       = local.supported_contract_versions
}

output "backend_service" {
  description = "The input backend_service after the type conversion, the default values and the checks."
  value       = var.backend_service

  precondition {
    condition     = length(local.unknown_keys.backend_service) == 0
    error_message = "backend_service: unknown keys: ${join(", ", local.unknown_keys.backend_service)}. Check the names of the keys."
  }
}
