# =============================================================================
# Outputs: the inputs after the type conversion and the checks
# =============================================================================
# The main module reads the inputs only through these outputs, never through
# its own variables. Each output has a precondition: no unknown key in the
# input (unknown-keys.tf). So every use of an input waits for this check, and
# a typo stops the plan before the module uses a default value instead.
# =============================================================================

output "names" {
  description = "The input names after the type conversion, the default values and the checks."
  value       = var.names

  precondition {
    condition     = length(local.unknown_keys.names) == 0
    error_message = "names: unknown keys: ${join(", ", local.unknown_keys.names)}. Check the names of the keys."
  }
}

output "components" {
  description = "The input components after the type conversion, the default values and the checks."
  value       = var.components

  precondition {
    condition     = length(local.unknown_keys.components) == 0
    error_message = "components: unknown keys: ${join(", ", local.unknown_keys.components)}. Check the names of the keys."
  }
}

output "destroy_cleanup" {
  description = "The input destroy_cleanup after the type conversion, the default values and the checks."
  value       = var.destroy_cleanup

  precondition {
    condition     = length(local.unknown_keys.destroy_cleanup) == 0
    error_message = "destroy_cleanup: unknown keys: ${join(", ", local.unknown_keys.destroy_cleanup)}. Check the names of the keys."
  }
}
