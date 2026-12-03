# =============================================================================
# Terraform and provider versions
# =============================================================================
# The module has no provider blocks. The root configures the providers helm,
# kubernetes and kubectl and gives them to the module. The providers need
# cluster admin rights. A module without provider blocks can be used with
# count and for_each, and the root can remove it without errors.
# =============================================================================

terraform {
  # Terraform 1.12 or later, or OpenTofu 1.12 or later. These versions keep the
  # resource identity of each object in the state. The kubernetes provider 3.3.0
  # and later needs it: an older version cannot refresh a namespace that is
  # already gone, and then a destroy that stopped cannot run again.
  required_version = ">= 1.12.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0.0, < 4.0.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.30.0, < 4.0.0"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = ">= 2.1.0, < 3.0.0"
    }
  }
}
