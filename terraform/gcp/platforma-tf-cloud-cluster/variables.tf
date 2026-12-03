# =============================================================================
# Inputs
# =============================================================================
# The object inputs have the type `any` in this file. Their types, their
# default values and their checks are in inputs/variables.tf. The submodule
# inputs/ converts them to their types and refuses unknown keys (typos).
# =============================================================================

# The object comes unchanged from platforma-tf-cloud-base, so it has the type
# `any` and no check of its keys. The checks of cloud and cloud_infra_version
# guard its shape: the paired module of the same release writes it.
variable "platforma_infrastructure" {
  description = <<-EOT
    The output platforma_infrastructure of platforma-tf-cloud-base for GCP,
    read from the hand-off file with jsondecode(file(...)). The module accepts
    only cloud = "gcp" and cloud_infra_version = 1 (strict equality).
  EOT
  type        = any

  validation {
    condition     = try(var.platforma_infrastructure.cloud, null) == "gcp"
    error_message = "platforma_infrastructure.cloud must be \"gcp\": this is the GCP module of the pair. Use the platforma-tf-cloud-cluster module of the cloud of the object."
  }

  validation {
    # The version of the hand-off: the same number as local.cloud_infra_version
    # of platforma-tf-cloud-base. Change both together.
    condition     = try(var.platforma_infrastructure.cloud_infra_version, null) == 1
    error_message = "platforma_infrastructure.cloud_infra_version must be 1 (strict equality). Use the platforma-tf-cloud-base and platforma-tf-cloud-cluster modules of the same release."
  }
}

variable "names" {
  description = <<-EOT
    Names of the cluster-wide objects that this module creates. The defaults are
    the default names of the backend service.
    - storage_classes: the names of the StorageClasses: database, logs,
      workspace, scratch.
    - gateway: the names of the Kubernetes Gateway object of the entry point:
      name (default platforma-gateway), namespace (default platforma-gateway),
      section_name (the first part of the listener names, default platforma).
      It does not select the type of the load balancer: the input
      gateway.scheme of platforma-tf-cloud-base does that.
  EOT
  type        = any
  default     = null
}

variable "components" {
  description = <<-EOT
    What the module installs in the cluster.
    - workspace_init: a Job that makes one workspace directory for each
      namespace, owned by run_as.
      - install: run the Job. false = the directories exist already.
      - image: null =
        containers.pl-open.science/milaboratories/pl-containers:busybox.1.37.0.
        Any image with sh, mkdir, chown and chmod works.
  EOT
  type        = any
  default     = null
}

variable "destroy_cleanup" {
  description = <<-EOT
    At destroy, wait until the GKE controllers delete the load balancer of the
    Gateway. Then delete what they leave in the network of the installation:
    the network endpoint groups (NEGs) and the firewall rules of the Gateway
    controller. It needs gcloud and cloud rights on the machine that runs
    Terraform.
    - enabled: run the cleanup.
    - timeout_seconds: the maximum time of the cleanup (default 900).
  EOT
  type        = any
  default     = null
}
