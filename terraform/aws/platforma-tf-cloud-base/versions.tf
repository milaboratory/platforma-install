# =============================================================================
# Terraform and provider versions
# =============================================================================
# The module has no provider blocks. The root gives the AWS provider.
# The module uses no Kubernetes provider: the cluster does not exist before the
# module runs.
# =============================================================================

terraform {
  required_version = ">= 1.12.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0, < 7.0"
    }
  }
}
