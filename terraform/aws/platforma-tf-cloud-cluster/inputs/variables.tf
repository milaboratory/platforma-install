# =============================================================================
# Types, default values and checks of the object inputs
# =============================================================================
# The descriptions of the inputs are in ../variables.tf. A null value gets the
# default value.
# =============================================================================

variable "raw" {
  description = "The object inputs before the type conversion. unknown-keys.tf compares them with the inputs after the conversion."
  type        = any
}

variable "names" {
  type = object({
    storage_classes = optional(object({
      database  = optional(string, "platforma-database")
      logs      = optional(string, "platforma-logs")
      workspace = optional(string, "platforma-workspace")
      scratch   = optional(string, "platforma-scratch")
    }), {})
    gateway = optional(object({
      name         = optional(string, "platforma-gateway")
      namespace    = optional(string, "platforma-gateway")
      section_name = optional(string, "platforma")
      class_name   = optional(string, "platforma-alb")
    }), {})
  })
  default  = {}
  nullable = false
}

variable "components" {
  type = object({
    gateway_api_crds = optional(object({
      install = optional(bool, true)
    }), {})
    load_balancer_controller = optional(object({
      install    = optional(bool, true)
      repository = optional(string, "https://aws.github.io/eks-charts")
    }), {})
    cluster_autoscaler = optional(object({
      install    = optional(bool, true)
      repository = optional(string, "https://kubernetes.github.io/autoscaler")
    }), {})
    ebs_csi = optional(object({
      install    = optional(bool, true)
      repository = optional(string, "https://kubernetes-sigs.github.io/aws-ebs-csi-driver")
    }), {})
    efs_csi = optional(object({
      install    = optional(bool, true)
      repository = optional(string, "https://kubernetes-sigs.github.io/aws-efs-csi-driver")
    }), {})
    external_dns = optional(object({
      install    = optional(bool, true)
      repository = optional(string, "https://kubernetes-sigs.github.io/external-dns")
    }), {})
    nvidia_device_plugin = optional(object({
      install    = optional(bool, true)
      repository = optional(string, "https://nvidia.github.io/k8s-device-plugin")
    }), {})
    gpu_node_ready = optional(object({
      install = optional(bool, true)
      image   = optional(string, "containers.pl-open.science/milaboratories/pl-containers:alpine.k8s.1.35.10")
    }), {})
  })
  default  = {}
  nullable = false
}

variable "destroy_cleanup" {
  type = object({
    enabled         = optional(bool, true)
    aws_profile     = optional(string)
    timeout_seconds = optional(number, 600)
  })
  default  = {}
  nullable = false
}
