# =============================================================================
# Root `cloud`: applies platforma-tf-cloud-base with cloud admin rights
# =============================================================================
# Copy example.tfvars to experiment.tfvars, set your values, then:
#
#   terraform init && terraform apply -var-file=experiment.tfvars
#   terraform output -json platforma_infrastructure > ../handoff/platforma-infrastructure.json
#   terraform output -json cluster_connection > ../handoff/cluster-connection.json
# =============================================================================

terraform {
  required_version = ">= 1.12.0"

  backend "local" {}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0, < 7.0"
    }
  }
}

# -----------------------------------------------------------------------------
# Providers
# -----------------------------------------------------------------------------

# default_tags puts the tags on all AWS resources of the module. The module also gets the tags
# (input tags): it gives them to the controllers of the cluster through its output. The
# controllers put them on the cloud resources that they create (load balancers, volumes).
provider "aws" {
  region  = var.region
  profile = var.aws_profile

  default_tags {
    tags = var.tags
  }
}

# -----------------------------------------------------------------------------
# The module (the inputs are in variables.tf)
# -----------------------------------------------------------------------------

module "cloud_base" {
  source = "../../platforma-tf-cloud-base"

  name                         = var.name
  tags                         = var.tags
  run_as                       = var.run_as
  iam_permissions_boundary_arn = var.iam_permissions_boundary_arn
  namespaces                   = var.namespaces
  service_account_names        = var.service_account_names
  network                      = var.network
  kubernetes                   = var.kubernetes
  node_pools                   = var.node_pools
  allocatable_reserve          = var.allocatable_reserve
  provisioning_request         = var.provisioning_request
  job_nofile_limit             = var.job_nofile_limit
  existing_storages            = var.existing_storages
  primary_storage              = var.primary_storage
  workspace                    = var.workspace
  disks                        = var.disks
  data_libraries               = var.data_libraries
  jobs_policy_arns             = var.jobs_policy_arns
  hosts                        = var.hosts
  dns                          = var.dns
  tls                          = var.tls
  gateway                      = var.gateway
  registries                   = var.registries
  registry_mirrors             = var.registry_mirrors
}

# -----------------------------------------------------------------------------
# Outputs: the hand-off files
# -----------------------------------------------------------------------------

output "platforma_infrastructure" {
  description = "The hand-off to the root `cluster`: the input platforma_infrastructure of platforma-tf-cloud-cluster."
  value       = module.cloud_base.platforma_infrastructure
}

output "cluster_connection" {
  description = "The connection data of the cluster for the roots `cluster` and `services`."
  value       = module.cloud_base.cluster_connection
}

output "dns_name_servers" {
  description = "The name servers of the DNS zone. Delegate a created zone to them in its parent zone."
  value       = module.cloud_base.dns_name_servers
}

output "kubeconfig_command" {
  description = "The command that writes a kubeconfig entry for the cluster, for kubectl. Use it as: eval \"$(terraform output -raw kubeconfig_command)\"."
  value = join(" ", concat(
    ["aws eks update-kubeconfig", "--region", module.cloud_base.cluster_connection.region, "--name", module.cloud_base.cluster_connection.cluster_name],
    var.aws_profile != null ? ["--profile", var.aws_profile] : [],
  ))
}
