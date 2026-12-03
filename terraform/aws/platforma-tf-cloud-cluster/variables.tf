# =============================================================================
# Inputs of the module
# =============================================================================
# The object inputs have the type `any` in this file. Their types, their
# default values and their checks are in inputs/variables.tf. The submodule
# inputs/ converts them to their types and refuses unknown keys (typos).
#
# The settings of the installation (the EBS volumes, the workspace base path,
# the ProvisioningRequest classes and the registries) are inputs of
# platforma-tf-cloud-base. This module reads them from platforma_infrastructure.
# =============================================================================

# The object comes unchanged from platforma-tf-cloud-base of AWS, so it has the type `any` and no
# unknown-key check. The two validations below guard its shape: the cloud and the version of the
# module pair.
variable "platforma_infrastructure" {
  description = "The output platforma_infrastructure of platforma-tf-cloud-base for AWS, as it comes from `terraform output -json` and jsondecode(file(...)). The module refuses the object of another cloud or of an unknown version of the module pair."
  type        = any

  validation {
    condition     = try(var.platforma_infrastructure.cloud, "") == "aws"
    error_message = "platforma_infrastructure: the object is not from platforma-tf-cloud-base for AWS (cloud must be \"aws\"). Use the platforma-tf-cloud-cluster module of that cloud."
  }

  # The literal 1 is local.cloud_infra_version of platforma-tf-cloud-base. A validation cannot
  # read a value of another module: keep the two values the same.
  validation {
    condition     = try(var.platforma_infrastructure.cloud_infra_version, -1) == 1
    error_message = "platforma_infrastructure: cloud_infra_version must be 1 (strict equality). Use the same release of platforma-tf-cloud-base and platforma-tf-cloud-cluster."
  }
}

variable "names" {
  description = "Names of the cluster-wide objects that this module creates. The defaults are the default names of the contract."
  type        = any
  default     = null
}

variable "components" {
  description = <<-EOT
    What the module installs, and from where. install = false means "the cluster already has it".
    The chart versions are pinned in the module; repository changes only the source (a mirror must
    hold the same versions).
    cluster_autoscaler.install = false also turns off the ProvisioningRequest classes of
    platforma_infrastructure: the CRD and the autoscaler flag come only with the autoscaler of this
    module.
  EOT
  type        = any
  default     = null
}

variable "destroy_cleanup" {
  description = "At destroy, wait until the AWS Load Balancer Controller and external-dns delete the cloud resources that they created, and delete what they leave. It runs the AWS CLI on the machine of the destroy, with the AWS credentials of its environment, or with aws_profile."
  type        = any
  default     = null
}
