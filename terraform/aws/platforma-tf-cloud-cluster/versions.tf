# =============================================================================
# Terraform and provider versions
# =============================================================================
# The module has no provider blocks. The root gives the Kubernetes and Helm
# providers with cluster admin rights. The module creates Kubernetes objects
# only: it uses no AWS provider. The destroy-time cleanup (cleanup.tf) calls
# the AWS CLI.
# =============================================================================

terraform {
  # Terraform 1.12 or later, or OpenTofu 1.12 or later: see versions.tf of
  # platforma-tf-services-cluster.
  required_version = ">= 1.12.0"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.38, < 4.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0, < 4.0"
    }
  }
}
