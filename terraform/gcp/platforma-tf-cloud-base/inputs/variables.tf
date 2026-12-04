# =============================================================================
# Types, default values and checks of the object inputs
# =============================================================================
# The descriptions are in ../variables.tf. A null value gets the default value.
# A check that needs a value that the main module computes or reads from
# Google Cloud is in ../checks.tf.
# =============================================================================

locals {
  # The job pools. Each job pool has its own node groups and its own queue.
  # The pools system and backend are not job pools. The main module reads this
  # list through the output job_pool_names.
  job_pool_names = ["ui", "batch", "gpu"]
}

variable "raw" {
  description = "The object inputs before the type conversion. unknown-keys.tf compares them with the inputs after the conversion."
  type        = any
}

variable "service_account_names" {
  type = object({
    backend = optional(string, "platforma-backend")
    jobs    = optional(string, "platforma-jobs")
  })
  nullable = false
  default  = {}
}

variable "run_as" {
  type = object({
    user  = optional(number, 1010)
    group = optional(number, 1010)
  })
  nullable = false
  default  = {}
}

variable "network" {
  type = object({
    nodes_cidr      = optional(string, "10.10.0.0/20")
    pods_cidr       = optional(string, "10.16.0.0/14")
    services_cidr   = optional(string, "10.20.0.0/20")
    proxy_only_cidr = optional(string, "10.24.0.0/23")
  })
  nullable = false
  default  = {}

  validation {
    condition     = can(cidrhost(var.network.proxy_only_cidr, 0)) && try(tonumber(split("/", var.network.proxy_only_cidr)[1]) <= 26, false)
    error_message = "network.proxy_only_cidr must be an IPv4 CIDR with a mask of /26 or larger, for example 10.24.0.0/23."
  }
}

variable "kubernetes" {
  type = object({
    release_channel     = optional(string, "REGULAR")
    block_node_upgrades = optional(bool, true)
    version_prefix      = optional(string)
    min_version         = optional(string, "1.36")
    api_allowed_cidrs   = optional(list(string))
    deletion_protection = optional(bool, true)
    maintenance_window  = optional(string, "02:00")
    maintenance_exclusions = optional(list(object({
      name       = string
      start_time = string
      end_time   = string
    })), [])
  })
  nullable = false
  default  = {}

  validation {
    condition     = contains(["UNSPECIFIED", "REGULAR", "STABLE", "RAPID", "EXTENDED"], var.kubernetes.release_channel)
    error_message = "kubernetes.release_channel must be REGULAR, STABLE, RAPID, EXTENDED or UNSPECIFIED (no channel)."
  }

  validation {
    condition     = var.kubernetes.version_prefix == null || can(regex("^1\\.[0-9]+", var.kubernetes.version_prefix))
    error_message = "kubernetes.version_prefix must be null or start with a version, for example \"1.36.\"."
  }

  # No default: the operator decides who can reach the Kubernetes API.
  validation {
    condition     = var.kubernetes.api_allowed_cidrs != null
    error_message = "kubernetes.api_allowed_cidrs has no default. Set the networks that can reach the Kubernetes API, for example [\"203.0.113.0/24\"]. We recommend only your own networks: the machines that run Terraform and kubectl. To open the API to the whole internet, set [\"0.0.0.0/0\"] explicitly."
  }

  validation {
    condition = var.kubernetes.api_allowed_cidrs == null || try(
      length(var.kubernetes.api_allowed_cidrs) > 0 &&
      alltrue([for c in var.kubernetes.api_allowed_cidrs : can(cidrhost(c, 0))]),
      false
    )
    error_message = "kubernetes.api_allowed_cidrs must hold at least one CIDR, for example [\"203.0.113.0/24\"]. [\"0.0.0.0/0\"] opens the API to the whole internet."
  }

  # Some versions of Terraform and OpenTofu compute both sides of "&&". try()
  # turns the error of a malformed version into false, so the plan stops with
  # the message below.
  validation {
    condition = try(
      can(regex("^1\\.[0-9]+", var.kubernetes.min_version)) &&
      tonumber(split(".", var.kubernetes.min_version)[1]) >= 35,
      false
    )
    error_message = "kubernetes.min_version must be 1.35 or later."
  }
}

variable "node_pools" {
  type = object({
    system = optional(object({
      machine_type       = optional(string, "e2-standard-4")
      min_size           = optional(number, 1)
      max_size           = optional(number, 3)
      spot               = optional(bool, false)
      boot_disk_type     = optional(string)
      boot_disk_size_gib = optional(number, 100)
    }), {})
    backend = optional(object({
      machine_type       = optional(string, "n4-standard-8")
      min_size           = optional(number, 1)
      max_size           = optional(number, 1)
      boot_disk_type     = optional(string)
      boot_disk_size_gib = optional(number, 100)
      allocatable        = optional(object({ cpu = number, memory_gib = number }))
    }), {})
    ui = optional(object({
      node_groups = optional(list(object({
        name               = string
        machine_type       = string
        min_size           = optional(number, 0)
        max_size           = number
        zones              = optional(list(string))
        boot_disk_type     = optional(string)
        boot_disk_size_gib = optional(number, 100)
        allocatable        = optional(object({ cpu = number, memory_gib = number }))
        })), [
        { name = "ui-2c-8g", machine_type = "n4-standard-2", max_size = 4 },
        { name = "ui-4c-16g", machine_type = "n4-standard-4", max_size = 4 },
      ])
      quota = optional(object({ cpu = number, memory_gib = number }))
    }), {})
    batch = optional(object({
      node_groups = optional(list(object({
        name               = string
        machine_type       = string
        min_size           = optional(number, 0)
        max_size           = number
        zones              = optional(list(string))
        boot_disk_type     = optional(string)
        boot_disk_size_gib = optional(number, 200)
        allocatable        = optional(object({ cpu = number, memory_gib = number }))
        })), [
        { name = "batch-4c-16g", machine_type = "n4-standard-4", max_size = 8 },
        { name = "batch-16c-64g", machine_type = "n4-standard-16", max_size = 4 },
        { name = "batch-32c-256g", machine_type = "n4-highmem-32", max_size = 8 },
      ])
      quota = optional(object({ cpu = number, memory_gib = number }))
    }), {})
    gpu = optional(object({
      node_groups = optional(list(object({
        name               = string
        machine_type       = string
        min_size           = optional(number, 0)
        max_size           = number
        zones              = optional(list(string))
        boot_disk_type     = optional(string)
        boot_disk_size_gib = optional(number, 200)
        allocatable        = optional(object({ cpu = number, memory_gib = number }))
        gpu = object({
          type           = string
          gpus_per_node  = number
          gpu_memory_gib = number
        })
      })), [])
      quota = optional(object({ cpu = number, memory_gib = number, gpus = number }))
    }), {})
  })
  nullable = false
  default  = {}

  validation {
    condition     = length(var.node_pools.ui.node_groups) > 0 && length(var.node_pools.batch.node_groups) > 0
    error_message = "node_pools: the pools ui and batch are required: give node groups to each."
  }

  validation {
    condition = alltrue([
      for p in local.job_pool_names : length(var.node_pools[p].node_groups) == 0 || length(distinct([for g in var.node_pools[p].node_groups : g.machine_type])) >= 2
    ])
    error_message = "node_pools: give node groups of 2 or more machine types to each job pool (ui, batch, and gpu when it has node groups). With one machine type of the size of the largest job, each small job starts a large node, and the jobs cost much more."
  }

  # The name of a job node group is the name of its GKE node pool and the value
  # of the label platforma.bio/node-group. GKE needs a node pool name that
  # starts with a letter and ends with a letter or a digit.
  validation {
    condition = alltrue(flatten([
      for p in local.job_pool_names : [
        for g in var.node_pools[p].node_groups : can(regex("^[a-z]([a-z0-9-]{0,21}[a-z0-9])?$", g.name))
      ]
    ]))
    error_message = "node_pools: node group names are lowercase letters, digits and '-', at most 23 characters; they start with a letter and end with a letter or a digit (the name of the GKE node pool and the value of the label platforma.bio/node-group)."
  }

  # The module keys the node groups by name: a name must be unique. The system
  # and backend node groups have the names "system" and "backend".
  validation {
    condition = (
      length(distinct(flatten([for p in local.job_pool_names : [for g in var.node_pools[p].node_groups : g.name]]))) ==
      length(flatten([for p in local.job_pool_names : var.node_pools[p].node_groups])) &&
      !anytrue(flatten([for p in local.job_pool_names : [for g in var.node_pools[p].node_groups : contains(["system", "backend"], g.name)]]))
    )
    error_message = "node_pools: each job node group needs its own name in all pools, and the names system and backend are not available."
  }

  validation {
    condition = alltrue([
      for g in concat(
        [var.node_pools.system, var.node_pools.backend],
        flatten([for p in local.job_pool_names : var.node_pools[p].node_groups]),
      ) : g.min_size >= 0 && g.max_size >= g.min_size && g.max_size >= 1
    ])
    error_message = "node_pools: each node group must have 0 <= min_size <= max_size and max_size >= 1."
  }

  validation {
    condition     = var.node_pools.system.min_size >= 1
    error_message = "node_pools.system.min_size must be 1 or more: the cluster components need a node without taints."
  }
}

variable "allocatable_reserve" {
  type = object({
    cpu             = optional(number, 0.7)
    memory_gib      = optional(number, 1.0)
    memory_fraction = optional(number, 0.03)
  })
  nullable = false
  default  = {}
}

variable "provisioning_request" {
  type = object({
    cpu = optional(string)
    gpu = optional(string)
  })
  default  = { cpu = "best-effort-atomic-scale-up.autoscaling.x-k8s.io", gpu = "best-effort-atomic-scale-up.autoscaling.x-k8s.io" }
  nullable = false

  # queued-provisioning.gke.io needs node pools made for queued provisioning.
  # This module does not make them, so it accepts only the two classes that
  # work on its node pools. The condition uses "? :" and not "||": "||" also
  # calculates contains() for null, and contains() refuses a null value.
  validation {
    condition = alltrue([
      for c in [var.provisioning_request.cpu, var.provisioning_request.gpu] :
      c == null ? true : contains(["best-effort-atomic-scale-up.autoscaling.x-k8s.io", "check-capacity.autoscaling.x-k8s.io"], c)
    ])
    error_message = "provisioning_request: cpu and gpu must be null, best-effort-atomic-scale-up.autoscaling.x-k8s.io or check-capacity.autoscaling.x-k8s.io."
  }
}

variable "node_service_account" {
  type = object({
    email               = optional(string)
    grant_project_roles = optional(bool, true)
  })
  nullable = false
  default  = {}
}

variable "existing_storages" {
  type = object({
    bucket = optional(string)
    workspace = optional(object({
      ip_address   = string
      share_name   = string
      capacity_gib = number
    }))
    database_volume = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.existing_storages.bucket != ""
    error_message = "existing_storages.bucket: give the name of the primary storage bucket, or null."
  }
}

variable "primary_storage" {
  type = object({
    prefix                          = optional(string, "")
    abort_incomplete_multipart_days = optional(number, 7)
  })
  nullable = false
  default  = {}
}

variable "data_libraries" {
  type = list(object({
    bucket = string
    prefix = optional(string, "")
  }))
  nullable = false
  default  = []
}

variable "workspace" {
  type = object({
    tier                = optional(string, "ZONAL")
    capacity_gib        = optional(number, 1024)
    share_name          = optional(string, "workspace")
    deletion_protection = optional(bool, true)
  })
  nullable = false
  default  = {}

  validation {
    condition     = contains(["BASIC_HDD", "BASIC_SSD", "ZONAL", "REGIONAL"], var.workspace.tier)
    error_message = "workspace.tier must be BASIC_HDD, BASIC_SSD, ZONAL or REGIONAL."
  }

  # The minimum capacity of each tier. The message lists the same numbers:
  # change both together.
  validation {
    condition = var.workspace.capacity_gib >= lookup({
      BASIC_HDD = 1024, BASIC_SSD = 2560, ZONAL = 1024, REGIONAL = 1024
    }, var.workspace.tier, 1024)
    error_message = "workspace.capacity_gib is below the minimum of the tier (BASIC_HDD 1024, BASIC_SSD 2560, ZONAL 1024, REGIONAL 1024)."
  }
}

variable "disks" {
  type = object({
    database = optional(object({
      type             = optional(string, "hyperdisk-balanced")
      iops             = optional(number, 3000)
      throughput_mibps = optional(number, 140)
    }), {})
    logs = optional(object({
      type             = optional(string, "hyperdisk-balanced")
      iops             = optional(number, 3000)
      throughput_mibps = optional(number, 140)
      reclaim_policy   = optional(string, "Delete")
    }), {})
    scratch = optional(object({
      enabled          = optional(bool, true)
      type             = optional(string, "hyperdisk-balanced")
      iops             = optional(number, 16000)
      throughput_mibps = optional(number, 1000)
    }), {})
  })
  nullable = false
  default  = {}

  validation {
    condition = alltrue([
      for d in [var.disks.database, var.disks.logs, var.disks.scratch] :
      contains(["hyperdisk-balanced", "pd-ssd", "pd-balanced"], d.type)
    ])
    error_message = "disks.*.type must be hyperdisk-balanced, pd-ssd or pd-balanced."
  }

  validation {
    condition     = contains(["Delete", "Retain"], var.disks.logs.reclaim_policy)
    error_message = "disks.logs.reclaim_policy: use Delete or Retain."
  }

  # The limits of Hyperdisk Balanced: 3000 to 160000 IOPS. The throughput in
  # MiB/s is from max(140, IOPS / 256) to min(2400, IOPS / 4).
  validation {
    condition = alltrue([
      for d in [var.disks.database, var.disks.logs, var.disks.scratch] :
      d.type != "hyperdisk-balanced" || (
        d.iops >= 3000 && d.iops <= 160000 &&
        d.throughput_mibps >= max(140, d.iops / 256) && d.throughput_mibps <= min(2400, d.iops / 4)
      )
    ])
    error_message = "Hyperdisk Balanced needs 3000 <= iops <= 160000 and max(140, iops/256) <= throughput_mibps <= min(2400, iops/4)."
  }
}

variable "gateway" {
  type = object({
    scheme        = optional(string, "external")
    allowed_cidrs = optional(list(string), ["0.0.0.0/0"])
  })
  nullable = false
  default  = {}

  validation {
    condition     = contains(["external", "internal"], var.gateway.scheme)
    error_message = "gateway.scheme must be external or internal."
  }

  validation {
    condition = try(
      length(var.gateway.allowed_cidrs) > 0 &&
      alltrue([for c in var.gateway.allowed_cidrs : can(cidrhost(c, 0))]),
      false
    )
    error_message = "gateway.allowed_cidrs must hold at least one CIDR, for example [\"203.0.113.0/24\"]. [\"0.0.0.0/0\"] (the default) = the entry point is open to the whole internet."
  }
}

variable "tls" {
  type = object({
    mode         = optional(string, "managed")
    certificates = optional(list(string), [])
  })
  nullable = false
  default  = {}

  validation {
    condition     = contains(["managed", "existing", "none"], var.tls.mode)
    error_message = "tls.mode must be managed, existing or none."
  }

  validation {
    condition     = var.tls.mode != "existing" || length(var.tls.certificates) > 0
    error_message = "tls.mode = existing needs the names of the certificates in tls.certificates."
  }

  validation {
    condition     = var.tls.mode == "existing" || length(var.tls.certificates) == 0
    error_message = "tls.certificates is only for tls.mode = existing. The other modes do not use it."
  }
}

variable "dns" {
  type = object({
    managed_zone = optional(string)
    project_id   = optional(string)
  })
  nullable = false
  default  = {}
}

variable "registry_mirrors" {
  type = object({
    software = optional(object({
      enabled  = optional(bool, true)
      upstream = optional(string, "https://containers.pl-open.science")
    }), {})
    backend = optional(object({
      enabled  = optional(bool, true)
      upstream = optional(string, "https://quay.io")
    }), {})
    grant_node_access = optional(bool, true)
  })
  nullable = false
  default  = {}

  validation {
    condition     = startswith(var.registry_mirrors.software.upstream, "https://") && startswith(var.registry_mirrors.backend.upstream, "https://")
    error_message = "registry_mirrors.software.upstream and registry_mirrors.backend.upstream must start with https://, for example https://quay.io."
  }
}

variable "registries" {
  type = object({
    default_docker_registry   = optional(string, "")
    trusted_docker_registries = optional(list(string), [])
    assets_registry_url       = optional(string, "")
  })
  nullable = false
  default  = {}
}
