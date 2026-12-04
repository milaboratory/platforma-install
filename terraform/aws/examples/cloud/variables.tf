# =============================================================================
# Inputs of the root "cloud"
# =============================================================================
# The root gives these values to platforma-tf-cloud-base unchanged, with the
# same names. The descriptions in ../../platforma-tf-cloud-base/variables.tf
# give all keys. null = the defaults of the module.
# example.tfvars gives an example of the values.
# =============================================================================

# -----------------------------------------------------------------------------
# Inputs of the root
# -----------------------------------------------------------------------------

variable "region" {
  description = "The AWS region of the installation."
  type        = any
}

variable "aws_profile" {
  description = "AWS CLI profile with cloud admin rights. null = the AWS credentials of the environment."
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Inputs of platforma-tf-cloud-base
# -----------------------------------------------------------------------------

variable "name" {
  description = "See the input name of platforma-tf-cloud-base. Required."
  type        = any
}

variable "tags" {
  description = "See the input tags of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "run_as" {
  description = "See the input run_as of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "iam_permissions_boundary_arn" {
  description = "See the input iam_permissions_boundary_arn of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "namespaces" {
  description = "See the input namespaces of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "service_account_names" {
  description = "See the input service_account_names of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "network" {
  description = "See the input network of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "kubernetes" {
  description = "See the input kubernetes of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "node_pools" {
  description = "See the input node_pools of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "allocatable_reserve" {
  description = "See the input allocatable_reserve of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "provisioning_request" {
  description = "See the input provisioning_request of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "job_nofile_limit" {
  description = "See the input job_nofile_limit of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "existing_storages" {
  description = "See the input existing_storages of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "primary_storage" {
  description = "See the input primary_storage of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "workspace" {
  description = "See the input workspace of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "disks" {
  description = "See the input disks of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "data_libraries" {
  description = "See the input data_libraries of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "jobs_policy_arns" {
  description = "See the input jobs_policy_arns of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "hosts" {
  description = "See the input hosts of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "dns" {
  description = "See the input dns of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "tls" {
  description = "See the input tls of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "gateway" {
  description = "See the input gateway of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "registries" {
  description = "See the input registries of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "registry_mirrors" {
  description = "See the input registry_mirrors of platforma-tf-cloud-base."
  type        = any
  default     = null
}
