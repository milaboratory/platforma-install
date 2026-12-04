# =============================================================================
# Types, default values and checks of the object inputs
# =============================================================================
# The descriptions are in ../variables.tf. A null value gets the default value.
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
    }), {})
  })
  default  = {}
  nullable = false
}

variable "components" {
  type = object({
    workspace_init = optional(object({
      install = optional(bool, true)
      image   = optional(string)
    }), {})
  })
  default  = {}
  nullable = false
}

variable "destroy_cleanup" {
  type = object({
    enabled         = optional(bool, true)
    timeout_seconds = optional(number, 900)
  })
  default  = {}
  nullable = false
}
