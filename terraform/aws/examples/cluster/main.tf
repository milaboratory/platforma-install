# =============================================================================
# Root "cluster": platforma-tf-cloud-cluster, then platforma-tf-services-cluster
# =============================================================================
# platforma-tf-services-cluster installs Kueue, AppWrapper and the queues. The
# root needs cluster admin rights, and at destroy also AWS rights and the AWS
# CLI (the destroy-time cleanup of platforma-tf-cloud-cluster).
#
# It reads the hand-off files of the root "cloud" and reads no state of another root:
# platforma_infrastructure for the modules and cluster_connection for the providers.
# After apply, write the hand-off file for the root "services":
#   terraform output -json infrastructure > ../handoff/infrastructure.json
# The root "services" also reads ../handoff/cluster-connection.json of the root "cloud". This root
# does not write it again: its output cluster_connection is the same object, unchanged.
# =============================================================================

terraform {
  required_version = ">= 1.12.0"

  backend "local" {}

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 3.0, < 4.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0, < 4.0"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = ">= 2.1, < 3.0"
    }
  }
}

# -----------------------------------------------------------------------------
# Inputs
# -----------------------------------------------------------------------------

variable "platforma_infrastructure_file" {
  description = "The hand-off file of the root cloud: terraform output -json platforma_infrastructure."
  type        = string
  default     = "../handoff/platforma-infrastructure.json"
}

variable "cluster_connection_file" {
  description = "The hand-off file of the root cloud: terraform output -json cluster_connection."
  type        = string
  default     = "../handoff/cluster-connection.json"
}

# The inputs of platforma-tf-cloud-cluster. Each one goes to the input of the
# module unchanged, with the same name. null = the defaults of the module.

variable "names" {
  description = "See the input names of platforma-tf-cloud-cluster."
  type        = any
  default     = null
}

variable "components" {
  description = "See the input components of platforma-tf-cloud-cluster."
  type        = any
  default     = null
}

variable "destroy_cleanup" {
  description = "See the input destroy_cleanup of platforma-tf-cloud-cluster. Its aws_profile, when not set, is the input aws_profile of this root."
  type        = any
  default     = null
}

variable "aws_profile" {
  description = "AWS CLI profile for the token of the cluster (aws eks get-token) and for the destroy-time cleanup. null = the AWS credentials of the environment."
  type        = string
  default     = null
}

# -----------------------------------------------------------------------------
# Hand-off files and the connection to the cluster
# -----------------------------------------------------------------------------

locals {
  platforma_infrastructure = jsondecode(file(var.platforma_infrastructure_file))
  cluster_connection       = jsondecode(file(var.cluster_connection_file))

  # The connection of the three providers. The providers read
  # cluster_connection: the address of the API and its CA certificate. The token
  # comes at run time from `aws eks get-token`, with the name of the cluster and
  # the region: no token in the state.
  cluster_host = local.cluster_connection.endpoint
  cluster_ca   = base64decode(local.cluster_connection.ca_certificate)
  exec = {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args = concat(
      ["eks", "get-token", "--cluster-name", local.cluster_connection.cluster_name, "--region", local.cluster_connection.region],
      var.aws_profile != null ? ["--profile", var.aws_profile] : [],
    )
  }
}

# -----------------------------------------------------------------------------
# Providers: the modules need kubernetes, helm and kubectl
# -----------------------------------------------------------------------------

provider "kubernetes" {
  host                   = local.cluster_host
  cluster_ca_certificate = local.cluster_ca

  exec {
    api_version = local.exec.api_version
    command     = local.exec.command
    args        = local.exec.args
  }
}

provider "helm" {
  kubernetes = {
    host                   = local.cluster_host
    cluster_ca_certificate = local.cluster_ca
    exec                   = local.exec
  }
}

provider "kubectl" {
  host                   = local.cluster_host
  cluster_ca_certificate = local.cluster_ca
  load_config_file       = false

  exec {
    api_version = local.exec.api_version
    command     = local.exec.command
    args        = local.exec.args
  }
}

# -----------------------------------------------------------------------------
# The modules
# -----------------------------------------------------------------------------

module "cloud_cluster" {
  source = "../../platforma-tf-cloud-cluster"

  platforma_infrastructure = local.platforma_infrastructure
  names                    = var.names
  components               = var.components
  destroy_cleanup          = merge({ aws_profile = var.aws_profile }, var.destroy_cleanup == null ? {} : var.destroy_cleanup)
}

module "services_cluster" {
  source = "../../../cloud-agnostic/platforma-tf-services-cluster"

  cluster_config = module.cloud_cluster.cluster_config
  # The chart appwrapper comes from the default OCI repository
  # oci://ghcr.io/milaboratory/platforma-install. To install it from the
  # helm/charts directory of a checkout, add
  #   components = { appwrapper = { chart_repository = "${path.root}/../../../../helm/charts" } }

  # The plan-time checks of the module read the cluster (for example the ProvisioningRequest CRD).
  # On a new cluster, module.cloud_cluster creates its objects in the same apply: the checks must
  # wait for it.
  depends_on = [module.cloud_cluster]
}

# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------

output "cluster_config" {
  description = "The input of platforma-tf-services-cluster, for information."
  value       = module.cloud_cluster.cluster_config
}

output "infrastructure" {
  description = "The hand-off to the root services: the input infrastructure of platforma-tf-services."
  value       = module.services_cluster.infrastructure
}

output "quotas" {
  description = "The nominal quotas of the ClusterQueues by pool."
  value       = module.services_cluster.quotas
}

output "versions" {
  description = "The versions that platforma-tf-services-cluster pins."
  value       = module.services_cluster.versions
}

output "cluster_connection" {
  description = "cluster_connection of the root cloud, unchanged."
  value       = local.cluster_connection
}
