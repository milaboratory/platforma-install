# =============================================================================
# Outputs: the inputs after the type conversion and the checks
# =============================================================================
# The main module reads the inputs only through these outputs, never through
# its own variables. Each output has a precondition: no unknown key in the
# input (unknown-keys.tf). So every use of an input waits for this check, and
# a typo stops the plan before the module uses a default value instead.
# =============================================================================

output "infrastructure" {
  description = "The input infrastructure after the type conversion, the default values and the checks."
  value       = var.infrastructure

  precondition {
    condition     = length(local.unknown_keys.infrastructure) == 0
    error_message = "infrastructure: unknown keys: ${join(", ", local.unknown_keys.infrastructure)}. Check the names of the keys."
  }
}

output "backend_service" {
  description = "The input backend_service after the type conversion, the default values and the checks."
  value       = var.backend_service

  precondition {
    condition     = length(local.unknown_keys.backend_service) == 0
    error_message = "backend_service: unknown keys: ${join(", ", local.unknown_keys.backend_service)}. Check the names of the keys."
  }
}
