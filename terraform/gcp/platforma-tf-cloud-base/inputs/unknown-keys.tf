# =============================================================================
# Find unknown keys in the inputs
# =============================================================================
# Terraform removes an unknown attribute of an object type without an error.
# Thus a typo in the name of an optional attribute is lost with no error
# message, and the module uses the default value. This file compares the
# inputs before the type conversion (var.raw) with the inputs after the type
# conversion (local.typed).
# A key that is in var.raw but not in local.typed is an unknown key.
#
# Terraform has no recursion. The search goes down one depth level in each
# call of the submodule unknown-keys-level/. Level 0 is the input itself.
# Level 1 is a key of the input, for example node_pools.ui.
# A list index is a level too.
#
# The search covers 10 levels. The deepest keys of this module are at
# level 5, for example node_pools.gpu.node_groups[].gpu.type.
# A key below level 10 is not checked. To check deeper keys, add more levels.
#
# Maps, lists and values of the type `any` keep all their keys after the
# conversion. Thus only the keys of objects with a fixed type can be unknown.
#
# Example: disks = { scratch = { enabeld = false } } (a typo of enabled).
#   level 1: disks.scratch         raw has it, typed has it -> known
#   level 2: disks.scratch.enabeld typed has no key "enabeld" -> unknown
# The typed value has enabled = true (the default), so without this check the
# module and platforma-tf-cloud-cluster set up the scratch volumes.
#
# If an input contains a value that is known only after apply, the result for
# this input is known only after apply too. The check of this input then occurs
# at apply, before the module changes resources. The check of the other inputs
# occurs at plan.
# =============================================================================

locals {
  # The inputs after the type conversion, with the same names as in var.raw.
  typed = {
    service_account_names = var.service_account_names
    run_as                = var.run_as
    network               = var.network
    kubernetes            = var.kubernetes
    node_pools            = var.node_pools
    allocatable_reserve   = var.allocatable_reserve
    provisioning_request  = var.provisioning_request
    node_service_account  = var.node_service_account
    existing_storages     = var.existing_storages
    primary_storage       = var.primary_storage
    data_libraries        = var.data_libraries
    workspace             = var.workspace
    disks                 = var.disks
    gateway               = var.gateway
    tls                   = var.tls
    dns                   = var.dns
    registry_mirrors      = var.registry_mirrors
    registries            = var.registries
  }

  # Level 0: each input is one item. Its key is known.
  unknown_keys_level_0 = {
    for name in keys(var.raw) : name => [
      { path = name, raw = var.raw[name], typed = local.typed[name], known = true },
    ]
  }
}

# Levels 1 to 10. Each call reads the items of the level above it.
module "unknown_keys_level_1" {
  source = "./unknown-keys-level"
  items  = local.unknown_keys_level_0
}
module "unknown_keys_level_2" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_1.items
}
module "unknown_keys_level_3" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_2.items
}
module "unknown_keys_level_4" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_3.items
}
module "unknown_keys_level_5" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_4.items
}
module "unknown_keys_level_6" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_5.items
}
module "unknown_keys_level_7" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_6.items
}
module "unknown_keys_level_8" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_7.items
}
module "unknown_keys_level_9" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_8.items
}
module "unknown_keys_level_10" {
  source = "./unknown-keys-level"
  items  = module.unknown_keys_level_9.items
}

locals {
  # The ten levels in order. The result below reads the unknown paths of each level.
  unknown_key_levels = [
    module.unknown_keys_level_1,
    module.unknown_keys_level_2,
    module.unknown_keys_level_3,
    module.unknown_keys_level_4,
    module.unknown_keys_level_5,
    module.unknown_keys_level_6,
    module.unknown_keys_level_7,
    module.unknown_keys_level_8,
    module.unknown_keys_level_9,
    module.unknown_keys_level_10,
  ]

  # For each input: the sorted paths of all its unknown keys. outputs.tf
  # stops the plan when a list is not empty.
  unknown_keys = {
    for name in keys(var.raw) : name => sort(flatten([
      for level in local.unknown_key_levels : level.unknown_paths[name]
    ]))
  }
}
