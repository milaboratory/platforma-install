# =============================================================================
# Terraform and provider versions
# =============================================================================
# The module has no provider blocks. The root gives the kubernetes provider:
# the address of the cluster, the CA certificate and a token that the root
# gets at run time.
#
# The destroy-time cleanup (cleanup.tf) runs the gcloud CLI on the machine
# that runs Terraform, with the cloud credentials of that machine.
# =============================================================================
terraform {
  # Terraform 1.12 or later, or OpenTofu 1.12 or later: see versions.tf of
  # platforma-tf-services-cluster.
  required_version = ">= 1.12.0"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 3.0, < 4.0"
    }
  }
}
