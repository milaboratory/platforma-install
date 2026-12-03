# =============================================================================
# Example root `services`: platforma-tf-services on an AWS or GCP cluster
# =============================================================================
# This root runs on a cluster that an AWS or GCP example root created, or on
# a cluster that you already have (after the example root services-cluster).
# README.md shows how to run it after each of them.
# It reads two hand-off files of the root `cluster`:
#   - infrastructure_file: the output `infrastructure`. It goes unchanged to
#     the input `infrastructure` of the module.
#   - cluster_connection_file: cluster_connection, for the provider helm.
# The values of the administrator (backend_service) come from a tfvars file:
# a copy experiment.tfvars of the template example.tfvars (see README.md). The administrator is the person who installs
# Platforma.
#
# The module installs the chart from the default OCI repository
# oci://ghcr.io/milaboratory/platforma-install. To install it from the
# helm/charts directory of a checkout, set backend_service.chart_repository in
# the tfvars file.
#
# Before the apply, the namespace must have the Secrets that backend_service
# names (license, master secret, sign-in). The module does not create Secrets.
#
# The state is local. The rules in ../../.gitignore (cloud-agnostic/.gitignore) keep
# the state and the plans out of git. The hand-off files stay in the handoff/
# directory of the root that wrote them.
# =============================================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.1"
    }
  }
}

# -----------------------------------------------------------------------------
# Inputs
# -----------------------------------------------------------------------------
# The two hand-off files have no default: they are in the handoff/ directory
# of the root that ran before this one. README.md shows the -var lines.
variable "infrastructure_file" {
  description = "The hand-off file with the output `infrastructure` of the root `cluster`, for example ../../../aws/examples/handoff/infrastructure.json."
  type        = string
}

variable "cluster_connection_file" {
  description = "The hand-off file with cluster_connection, unchanged from the root `cloud`, for example ../../../aws/examples/handoff/cluster-connection.json. AWS: endpoint, ca_certificate, cluster_name, region. GCP: endpoint, ca_certificate. Your own cluster: endpoint, ca_certificate, exec { api_version, command, args }."
  type        = string
}

variable "aws_profile" {
  description = "AWS only: the AWS profile for `aws eks get-token`. null means: the AWS credentials of the environment."
  type        = string
  default     = null
}

variable "namespace" {
  description = "The namespace of the instance (one installation of the Platforma backend). It must be in infrastructure.namespaces."
  type        = string
  default     = "platforma"
}

variable "backend_service" {
  description = "The input backend_service of platforma-tf-services: the values that the administrator sets."
  type        = any
  default     = {}
}

# -----------------------------------------------------------------------------
# Hand-off files and the connection to the cluster
# -----------------------------------------------------------------------------
locals {
  infrastructure     = jsondecode(file(var.infrastructure_file))
  cluster_connection = jsondecode(file(var.cluster_connection_file))

  # Each root gets its own token at run time. The hand-off files hold no token.
  # The connection file selects the credential plugin that gives the token:
  #   - The file has exec { api_version, command, args }: a cluster that you
  #     already have (the services-cluster example root). Use this plugin.
  #   - The file has cluster_name and region: an AWS cluster. Use
  #     `aws eks get-token`.
  #   - Else: a GKE cluster. Use the kubectl credential plugin of GKE
  #     (gke-gcloud-auth-plugin). It uses the credentials of the gcloud CLI
  #     (`gcloud auth login`), not the Application Default Credentials.
  connection_exec = try(local.cluster_connection.exec, null)
  aws             = can(local.cluster_connection.cluster_name) && can(local.cluster_connection.region)

  aws_exec = {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args = concat(
      ["eks", "get-token", "--output", "json", "--cluster-name", try(local.cluster_connection.cluster_name, ""), "--region", try(local.cluster_connection.region, "")],
      var.aws_profile == null ? [] : ["--profile", var.aws_profile],
    )
  }
  gke_exec = {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "gke-gcloud-auth-plugin"
    args        = []
  }

  exec = (
    local.connection_exec != null ? local.connection_exec :
    local.aws ? local.aws_exec : local.gke_exec
  )
}

# -----------------------------------------------------------------------------
# Provider
# -----------------------------------------------------------------------------
provider "helm" {
  kubernetes = {
    host                   = local.cluster_connection.endpoint
    cluster_ca_certificate = base64decode(local.cluster_connection.ca_certificate)
    exec                   = local.exec
  }
}

# -----------------------------------------------------------------------------
# The module
# -----------------------------------------------------------------------------
module "platforma" {
  source = "../../platforma-tf-services"

  namespace       = var.namespace
  infrastructure  = local.infrastructure
  backend_service = var.backend_service
}

# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------
output "release" {
  description = "The Helm release of the backend."
  value       = module.platforma.release
}

output "entry_points" {
  description = "The hosts that the Desktop App connects to."
  value       = module.platforma.entry_points
}

output "chart_values" {
  description = "The values that the module gives to the chart, as YAML."
  value       = module.platforma.chart_values
}

output "versions" {
  description = "The contract version and the pinned chart versions."
  value       = module.platforma.versions
}
