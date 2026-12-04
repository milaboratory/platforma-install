# =============================================================================
# Root "cloud": platforma-tf-cloud-base
# =============================================================================
# It needs cloud admin rights. After apply, write the hand-off files:
#   terraform output -json platforma_infrastructure > ../handoff/platforma-infrastructure.json
#   terraform output -json cluster_connection > ../handoff/cluster-connection.json
# =============================================================================

terraform {
  required_version = ">= 1.12.0"

  backend "local" {}

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 8.0, < 9.0"
    }
  }
}

# -----------------------------------------------------------------------------
# Providers
# -----------------------------------------------------------------------------

provider "google" {
  project = var.project_id
  region  = var.region
}

# -----------------------------------------------------------------------------
# The module (the inputs are in variables.tf)
# -----------------------------------------------------------------------------

module "cloud_base" {
  source = "../../platforma-tf-cloud-base"

  project_id            = var.project_id
  region                = var.region
  zone                  = var.zone
  name                  = var.name
  labels                = var.labels
  enable_apis           = var.enable_apis
  namespaces            = var.namespaces
  service_account_names = var.service_account_names
  run_as                = var.run_as
  network               = var.network
  kubernetes            = var.kubernetes
  node_pools            = var.node_pools
  job_zones             = var.job_zones
  allocatable_reserve   = var.allocatable_reserve
  provisioning_request  = var.provisioning_request
  node_service_account  = var.node_service_account
  existing_storages     = var.existing_storages
  primary_storage       = var.primary_storage
  data_libraries        = var.data_libraries
  workspace             = var.workspace
  disks                 = var.disks
  gateway               = var.gateway
  hosts                 = var.hosts
  tls                   = var.tls
  dns                   = var.dns
  registry_mirrors      = var.registry_mirrors
  registries            = var.registries
}

# -----------------------------------------------------------------------------
# Outputs: the hand-off files for the root "cluster"
# -----------------------------------------------------------------------------

output "platforma_infrastructure" {
  description = "The hand-off to the root cluster: the input platforma_infrastructure of platforma-tf-cloud-cluster."
  value       = module.cloud_base.platforma_infrastructure
}

output "cluster_connection" {
  description = "The connection data of the cluster for the providers of the next roots. No token."
  value       = module.cloud_base.cluster_connection
}

# -----------------------------------------------------------------------------
# Outputs for the steps outside Terraform
# (see https://docs.platforma.bio/install-cloud-terraform/)
# -----------------------------------------------------------------------------

output "gateway_address" {
  description = "The static address of the Gateway. Point the A record of each host to it."
  value       = module.cloud_base.platforma_infrastructure.gateway.address
}

output "kubernetes_version" {
  description = "The Kubernetes version of the cluster. Use a kubectl within one minor version of it."
  value       = module.cloud_base.platforma_infrastructure.cluster.kubernetes_version
}

output "certificate_state_command" {
  description = "tls.mode = managed only: the command that prints the state of the Google-managed certificate (ACTIVE = ready). Use it as: eval \"$(terraform output -raw certificate_state_command)\"."
  value = module.cloud_base.platforma_infrastructure.gateway.tls.mode != "managed" ? "echo 'No Google-managed certificate: tls.mode is not managed.'" : join(" ", [
    "gcloud certificate-manager certificates describe",
    module.cloud_base.platforma_infrastructure.gateway.tls.certificates[0],
    "--location", module.cloud_base.platforma_infrastructure.gateway.class_name == "gke-l7-rilb" ? module.cloud_base.platforma_infrastructure.region : "global",
    "--project", var.project_id,
    "--format='value(managed.state,managed.authorizationAttemptInfo[0].state,managed.authorizationAttemptInfo[0].attemptTime)'",
  ])
}

output "kubeconfig_command" {
  description = "The command that writes a kubeconfig entry for the cluster, for kubectl. Use it as: eval \"$(terraform output -raw kubeconfig_command)\"."
  value = join(" ", [
    "gcloud container clusters get-credentials",
    module.cloud_base.platforma_infrastructure.cluster.name,
    "--location", module.cloud_base.platforma_infrastructure.cluster.location,
    "--project", var.project_id,
  ])
}
