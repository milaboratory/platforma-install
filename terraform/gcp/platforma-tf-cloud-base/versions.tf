# =============================================================================
# Terraform and provider versions
# =============================================================================
# The module has no provider blocks. The root gives the google provider: the
# project, the credentials and the rights.
# Terraform 1.12 or later, or OpenTofu 1.12 or later: the same minimum as the
# root cluster (see versions.tf of platforma-tf-services-cluster).
# =============================================================================
terraform {
  required_version = ">= 1.12.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 8.0, < 9.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.9, < 1.0"
    }
  }
}
