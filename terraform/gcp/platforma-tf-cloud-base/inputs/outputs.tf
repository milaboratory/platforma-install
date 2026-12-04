# =============================================================================
# Outputs: the inputs after the type conversion and the checks
# =============================================================================
# The main module reads the inputs only through these outputs, never through
# its own variables. Each output has a precondition: no unknown key in the
# input (unknown-keys.tf). So every use of an input waits for this check, and
# a typo stops the plan before the module uses a default value instead.
# =============================================================================

output "service_account_names" {
  description = "The input service_account_names after the type conversion, the default values and the checks."
  value       = var.service_account_names

  precondition {
    condition     = length(local.unknown_keys.service_account_names) == 0
    error_message = "service_account_names: unknown keys: ${join(", ", local.unknown_keys.service_account_names)}. Check the names of the keys."
  }
}

output "run_as" {
  description = "The input run_as after the type conversion, the default values and the checks."
  value       = var.run_as

  precondition {
    condition     = length(local.unknown_keys.run_as) == 0
    error_message = "run_as: unknown keys: ${join(", ", local.unknown_keys.run_as)}. Check the names of the keys."
  }
}

output "network" {
  description = "The input network after the type conversion, the default values and the checks."
  value       = var.network

  precondition {
    condition     = length(local.unknown_keys.network) == 0
    error_message = "network: unknown keys: ${join(", ", local.unknown_keys.network)}. Check the names of the keys."
  }
}

output "kubernetes" {
  description = "The input kubernetes after the type conversion, the default values and the checks."
  value       = var.kubernetes

  precondition {
    condition     = length(local.unknown_keys.kubernetes) == 0
    error_message = "kubernetes: unknown keys: ${join(", ", local.unknown_keys.kubernetes)}. Check the names of the keys."
  }
}

output "node_pools" {
  description = "The input node_pools after the type conversion, the default values and the checks."
  value       = var.node_pools

  precondition {
    condition     = length(local.unknown_keys.node_pools) == 0
    error_message = "node_pools: unknown keys: ${join(", ", local.unknown_keys.node_pools)}. Check the names of the keys."
  }
}

output "allocatable_reserve" {
  description = "The input allocatable_reserve after the type conversion, the default values and the checks."
  value       = var.allocatable_reserve

  precondition {
    condition     = length(local.unknown_keys.allocatable_reserve) == 0
    error_message = "allocatable_reserve: unknown keys: ${join(", ", local.unknown_keys.allocatable_reserve)}. Check the names of the keys."
  }
}

output "provisioning_request" {
  description = "The input provisioning_request after the type conversion, the default values and the checks."
  value       = var.provisioning_request

  precondition {
    condition     = length(local.unknown_keys.provisioning_request) == 0
    error_message = "provisioning_request: unknown keys: ${join(", ", local.unknown_keys.provisioning_request)}. Check the names of the keys."
  }
}

output "node_service_account" {
  description = "The input node_service_account after the type conversion, the default values and the checks."
  value       = var.node_service_account

  precondition {
    condition     = length(local.unknown_keys.node_service_account) == 0
    error_message = "node_service_account: unknown keys: ${join(", ", local.unknown_keys.node_service_account)}. Check the names of the keys."
  }
}

output "existing_storages" {
  description = "The input existing_storages after the type conversion, the default values and the checks."
  value       = var.existing_storages

  precondition {
    condition     = length(local.unknown_keys.existing_storages) == 0
    error_message = "existing_storages: unknown keys: ${join(", ", local.unknown_keys.existing_storages)}. Check the names of the keys."
  }
}

output "primary_storage" {
  description = "The input primary_storage after the type conversion, the default values and the checks."
  value       = var.primary_storage

  precondition {
    condition     = length(local.unknown_keys.primary_storage) == 0
    error_message = "primary_storage: unknown keys: ${join(", ", local.unknown_keys.primary_storage)}. Check the names of the keys."
  }
}

output "data_libraries" {
  description = "The input data_libraries after the type conversion, the default values and the checks."
  value       = var.data_libraries

  precondition {
    condition     = length(local.unknown_keys.data_libraries) == 0
    error_message = "data_libraries: unknown keys: ${join(", ", local.unknown_keys.data_libraries)}. Check the names of the keys."
  }
}

output "workspace" {
  description = "The input workspace after the type conversion, the default values and the checks."
  value       = var.workspace

  precondition {
    condition     = length(local.unknown_keys.workspace) == 0
    error_message = "workspace: unknown keys: ${join(", ", local.unknown_keys.workspace)}. Check the names of the keys."
  }
}

output "disks" {
  description = "The input disks after the type conversion, the default values and the checks."
  value       = var.disks

  precondition {
    condition     = length(local.unknown_keys.disks) == 0
    error_message = "disks: unknown keys: ${join(", ", local.unknown_keys.disks)}. Check the names of the keys."
  }
}

output "gateway" {
  description = "The input gateway after the type conversion, the default values and the checks."
  value       = var.gateway

  precondition {
    condition     = length(local.unknown_keys.gateway) == 0
    error_message = "gateway: unknown keys: ${join(", ", local.unknown_keys.gateway)}. Check the names of the keys."
  }
}

output "tls" {
  description = "The input tls after the type conversion, the default values and the checks."
  value       = var.tls

  precondition {
    condition     = length(local.unknown_keys.tls) == 0
    error_message = "tls: unknown keys: ${join(", ", local.unknown_keys.tls)}. Check the names of the keys."
  }
}

output "dns" {
  description = "The input dns after the type conversion, the default values and the checks."
  value       = var.dns

  precondition {
    condition     = length(local.unknown_keys.dns) == 0
    error_message = "dns: unknown keys: ${join(", ", local.unknown_keys.dns)}. Check the names of the keys."
  }
}

output "registry_mirrors" {
  description = "The input registry_mirrors after the type conversion, the default values and the checks."
  value       = var.registry_mirrors

  precondition {
    condition     = length(local.unknown_keys.registry_mirrors) == 0
    error_message = "registry_mirrors: unknown keys: ${join(", ", local.unknown_keys.registry_mirrors)}. Check the names of the keys."
  }
}

output "registries" {
  description = "The input registries after the type conversion, the default values and the checks."
  value       = var.registries

  precondition {
    condition     = length(local.unknown_keys.registries) == 0
    error_message = "registries: unknown keys: ${join(", ", local.unknown_keys.registries)}. Check the names of the keys."
  }
}

output "job_pool_names" {
  description = "The names of the job pools. The pools system and backend are not job pools."
  value       = local.job_pool_names
}
