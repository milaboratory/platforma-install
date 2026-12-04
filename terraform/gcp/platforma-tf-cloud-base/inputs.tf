# =============================================================================
# Type conversion and check of the object inputs
# =============================================================================
# The submodule inputs/ gives each object input its type, its default values
# and its checks. The other files read these inputs only through
# module.inputs, never through var.<input>.
#
# The module gives each object input two times:
#   - in `raw`, as the caller gave it (type `any`, no conversion);
#   - as a typed variable. The type conversion adds the default values and
#     drops each key that the type does not know.
# inputs/unknown-keys.tf compares the two values. A key that is in `raw` but
# not in the typed value is an unknown key, usually a typo. It stops the plan.
# =============================================================================

module "inputs" {
  source = "./inputs"

  raw = {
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
