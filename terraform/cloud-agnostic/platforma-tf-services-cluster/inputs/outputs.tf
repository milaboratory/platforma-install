# =============================================================================
# Outputs: the inputs after the type conversion and the checks
# =============================================================================
# The main module reads the inputs only through these outputs, never through
# its own variables. Each output has a precondition: no unknown key in the
# input (unknown-keys.tf). So every use of an input waits for this check, and
# a typo stops the plan before the module uses a default value instead.
# =============================================================================

output "cluster_config" {
  description = "The input cluster_config after the type conversion, the default values and the checks."
  value       = var.cluster_config

  precondition {
    condition     = length(local.unknown_keys.cluster_config) == 0
    error_message = "cluster_config: unknown keys: ${join(", ", local.unknown_keys.cluster_config)}. Check the names of the keys."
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
