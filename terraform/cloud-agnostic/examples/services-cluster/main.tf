# =============================================================================
# Example root: platforma-tf-services-cluster on a cluster that you already have
# =============================================================================
# Use this root when you bring your own Kubernetes cluster, without a cloud
# module of Platforma. You write cluster_config by hand: it describes your
# namespaces, node pools, storage and network.
# The example roots of AWS and GCP do not use this root: their root `cluster`
# applies platforma-tf-services-cluster itself.
#
#   your cluster --> this root                          --> root services
#                    (platforma-tf-services-cluster)        (platforma-tf-services)
#
# Steps:
#   1. Copy the two sample files of this directory and write your values:
#        example-cluster-config.json     -> the input cluster_config;
#        example-cluster-connection.json -> the connection to your cluster:
#          endpoint, ca_certificate (base64) and exec (the credential plugin
#          that gives a token, for example kubelogin).
#   2. terraform apply -var cluster_config_file=<copy> -var cluster_connection_file=<copy>
#
# The root writes two hand-off files for the root `services`:
#   - infrastructure_file: the output `infrastructure`;
#   - cluster_connection_file_out: the connection, unchanged.
#
# The sample cluster has no autoscaler (autoscaling.enabled = false), so the
# module reads the nodes of each pool. Each node needs the labels
# platforma.bio/pool and platforma.bio/node-group (see the README of the module).
#
# The state is local. The state and the JSON files are not in git: see
# ../../.gitignore (cloud-agnostic/.gitignore).
# =============================================================================

terraform {
  required_version = ">= 1.12.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.1"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 2.1"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# -----------------------------------------------------------------------------
# Inputs
# -----------------------------------------------------------------------------
variable "cluster_config_file" {
  description = "The JSON file with the input cluster_config. Default: the sample file of this directory."
  type        = string
  default     = "example-cluster-config.json"
}

variable "cluster_connection_file" {
  description = "The JSON file with the connection to your cluster: endpoint, ca_certificate (base64) and exec { api_version, command, args }. Default: the sample file of this directory."
  type        = string
  default     = "example-cluster-connection.json"
}

variable "infrastructure_file" {
  description = "The file that this root writes: the output `infrastructure` as JSON."
  type        = string
  default     = "../handoff/infrastructure.json"
}

variable "cluster_connection_file_out" {
  description = "The file that this root writes: the connection, unchanged."
  type        = string
  default     = "../handoff/cluster-connection.json"
}

variable "components" {
  description = "The input components of platforma-tf-services-cluster. An empty object gives the defaults of the module."
  type        = any
  default     = {}
}

# -----------------------------------------------------------------------------
# Input files and the connection to the cluster
# -----------------------------------------------------------------------------
locals {
  cluster_config     = jsondecode(file(var.cluster_config_file))
  cluster_connection = jsondecode(file(var.cluster_connection_file))

  cluster_host = local.cluster_connection.endpoint
  cluster_ca   = base64decode(local.cluster_connection.ca_certificate)

  # The root gets its token at run time, from the credential plugin of the
  # connection file. The files hold no token.
  exec = local.cluster_connection.exec
}

# -----------------------------------------------------------------------------
# Providers: the module needs helm, kubernetes and kubectl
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
# The module
# -----------------------------------------------------------------------------
module "services_cluster" {
  source = "../../platforma-tf-services-cluster"

  cluster_config = local.cluster_config
  # The chart appwrapper comes from the default OCI repository
  # oci://ghcr.io/milaboratory/platforma-install. To install it from the
  # helm/charts directory of a checkout, set
  # components.appwrapper.chart_repository in var.components.
  components = var.components
}

# -----------------------------------------------------------------------------
# Hand-off files for the root `services`
# -----------------------------------------------------------------------------
resource "local_file" "infrastructure" {
  filename        = var.infrastructure_file
  content         = jsonencode(module.services_cluster.infrastructure)
  file_permission = "0644"
}

resource "local_file" "cluster_connection" {
  filename        = var.cluster_connection_file_out
  content         = jsonencode(local.cluster_connection)
  file_permission = "0644"
}

# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------
output "infrastructure" {
  description = "The hand-off to the root `services`: the input `infrastructure` of platforma-tf-services."
  value       = module.services_cluster.infrastructure
}

output "cluster_connection" {
  description = "The connection data of the cluster for the root `services`: the connection file, unchanged."
  value       = local.cluster_connection
}

output "quotas" {
  description = "The nominal quotas of the ClusterQueues by job pool."
  value       = module.services_cluster.quotas
}

output "versions" {
  description = "The versions that the module pins."
  value       = module.services_cluster.versions
}
