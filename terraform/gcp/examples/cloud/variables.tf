# =============================================================================
# Inputs of the root "cloud"
# =============================================================================
# The root gives each input to platforma-tf-cloud-base unchanged, with the same
# name. The descriptions in ../../platforma-tf-cloud-base/variables.tf give all
# keys. null = the defaults of the module. example.tfvars gives an example of
# the values.
# =============================================================================

# -----------------------------------------------------------------------------
# Required inputs
# -----------------------------------------------------------------------------

variable "project_id" {
  description = "See the input project_id of platforma-tf-cloud-base."
  type        = any
}

variable "region" {
  description = "See the input region of platforma-tf-cloud-base."
  type        = any
}

variable "zone" {
  description = "See the input zone of platforma-tf-cloud-base."
  type        = any
}

variable "name" {
  description = "See the input name of platforma-tf-cloud-base."
  type        = any
}

# -----------------------------------------------------------------------------
# Optional inputs
# -----------------------------------------------------------------------------

variable "labels" {
  description = "See the input labels of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "enable_apis" {
  description = "See the input enable_apis of platforma-tf-cloud-base."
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

variable "run_as" {
  description = "See the input run_as of platforma-tf-cloud-base."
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

variable "job_zones" {
  description = "See the input job_zones of platforma-tf-cloud-base."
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

variable "node_service_account" {
  description = "See the input node_service_account of platforma-tf-cloud-base."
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

variable "data_libraries" {
  description = "See the input data_libraries of platforma-tf-cloud-base."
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

variable "gateway" {
  description = "See the input gateway of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "hosts" {
  description = "See the input hosts of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "tls" {
  description = "See the input tls of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "dns" {
  description = "See the input dns of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "registry_mirrors" {
  description = "See the input registry_mirrors of platforma-tf-cloud-base."
  type        = any
  default     = null
}

variable "registries" {
  description = "See the input registries of platforma-tf-cloud-base."
  type        = any
  default     = null
}
