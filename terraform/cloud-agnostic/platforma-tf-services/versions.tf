# =============================================================================
# Terraform and provider versions
# =============================================================================
# The module has no provider blocks. The root configures the provider helm
# and gives it to the module. The provider needs write rights in the
# namespace of the instance. A module without provider blocks can be used
# with count and for_each, and the root can remove it without errors.
# =============================================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0.0, < 4.0.0"
    }
  }
}
