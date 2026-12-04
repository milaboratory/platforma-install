# =============================================================================
# Types, default values and checks of the object inputs
# =============================================================================
# The descriptions of the inputs are in ../variables.tf. A null value gets the
# default value.
#
# A check that needs a value that the main module computes, or a value of the
# cloud, is in ../checks.tf.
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

variable "run_as" {
  type = object({
    user  = optional(number, 1010)
    group = optional(number, 1010)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.run_as.user >= 1 && var.run_as.group >= 1 && floor(var.run_as.user) == var.run_as.user && floor(var.run_as.group) == var.run_as.group
    error_message = "run_as: use whole numbers of 1 or more. The pods run as a non-root user and group."
  }
}

variable "service_account_names" {
  type = object({
    backend = optional(string, "platforma-backend")
    jobs    = optional(string, "platforma-jobs")
  })
  default  = {}
  nullable = false
}

variable "network" {
  type = object({
    vpc_cidr           = optional(string)
    az_count           = optional(number)
    single_nat_gateway = optional(bool)
    existing_vpc = optional(object({
      id                 = string
      private_subnet_ids = list(string)
      public_subnet_ids  = optional(list(string), [])
    }))
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.network.az_count == null || try(var.network.az_count >= 2 && var.network.az_count <= 4, false)
    error_message = "network.az_count: use 2 to 4 zones."
  }

  validation {
    condition = var.network.existing_vpc == null || (
      var.network.vpc_cidr == null && var.network.az_count == null && var.network.single_nat_gateway == null
    )
    error_message = "network: with existing_vpc, do not set vpc_cidr, az_count or single_nat_gateway. The existing VPC and subnets set them."
  }

  validation {
    condition = var.network.existing_vpc == null || try(
      can(regex("^vpc-[0-9a-f]+$", var.network.existing_vpc.id)) &&
      alltrue([for id in concat(var.network.existing_vpc.private_subnet_ids, var.network.existing_vpc.public_subnet_ids) : can(regex("^subnet-[0-9a-f]+$", id))]),
      false
    )
    error_message = "network.existing_vpc: give a VPC ID (vpc-...) and subnet IDs (subnet-...)."
  }

  validation {
    condition = var.network.existing_vpc == null || try(
      length(var.network.existing_vpc.private_subnet_ids) >= 2 &&
      (length(var.network.existing_vpc.public_subnet_ids) == 0 || length(var.network.existing_vpc.private_subnet_ids) == length(var.network.existing_vpc.public_subnet_ids)) &&
      length(distinct(concat(var.network.existing_vpc.private_subnet_ids, var.network.existing_vpc.public_subnet_ids))) == length(var.network.existing_vpc.private_subnet_ids) + length(var.network.existing_vpc.public_subnet_ids),
      false
    )
    error_message = "network.existing_vpc: give one private subnet in each zone, in 2 or more zones, and either no public subnets or one public subnet in each of these zones. No subnet can be in the lists two times."
  }
}

variable "kubernetes" {
  type = object({
    version              = optional(string, "1.35")
    api_allowed_cidrs    = optional(list(string))
    admin_principal_arns = optional(list(string), [])
    log_types            = optional(list(string), [])
    log_retention_days   = optional(number, 30)
  })
  default  = {}
  nullable = false

  validation {
    condition = (
      can(regex("^1\\.[0-9]+$", var.kubernetes.version)) &&
      try(tonumber(split(".", var.kubernetes.version)[1]) >= 35, false)
    )
    error_message = "kubernetes.version: the backend requires Kubernetes 1.35 or later."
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
    error_message = "kubernetes.api_allowed_cidrs: give one or more CIDR blocks, for example [\"203.0.113.0/24\"]. [\"0.0.0.0/0\"] opens the API to the whole internet."
  }
}

variable "node_pools" {
  type = object({
    system = optional(object({
      instance_type      = optional(string, "m7i.large")
      min_size           = optional(number, 2)
      max_size           = optional(number, 3)
      desired_size       = optional(number, 2)
      boot_disk_size_gib = optional(number, 50)
    }), {})
    backend = optional(object({
      zone               = optional(string)
      instance_type      = optional(string, "m7i.2xlarge")
      min_size           = optional(number, 1)
      max_size           = optional(number, 1)
      desired_size       = optional(number, 1)
      boot_disk_size_gib = optional(number, 100)
    }), {})
    ui = optional(object({
      node_groups = optional(list(object({
        name               = string
        instance_type      = string
        min_size           = optional(number, 0)
        max_size           = number
        boot_disk_size_gib = optional(number, 100)
        allocatable        = optional(object({ cpu = number, memory_gib = number }))
        })), [
        { name = "ui-2c-8g", instance_type = "m7i.large", max_size = 4 },
        { name = "ui-4c-16g", instance_type = "m7i.xlarge", max_size = 4 },
      ])
      quota = optional(object({ cpu = number, memory_gib = number }))
    }), {})
    batch = optional(object({
      node_groups = optional(list(object({
        name               = string
        instance_type      = string
        min_size           = optional(number, 0)
        max_size           = number
        boot_disk_size_gib = optional(number, 200)
        allocatable        = optional(object({ cpu = number, memory_gib = number }))
        })), [
        { name = "batch-4c-16g", instance_type = "m7i.xlarge", max_size = 8 },
        { name = "batch-16c-64g", instance_type = "m7i.4xlarge", max_size = 4 },
        { name = "batch-32c-256g", instance_type = "r7i.8xlarge", max_size = 8 },
      ])
      quota = optional(object({ cpu = number, memory_gib = number }))
    }), {})
    gpu = optional(object({
      node_groups = optional(list(object({
        name               = string
        instance_type      = string
        min_size           = optional(number, 0)
        max_size           = number
        boot_disk_size_gib = optional(number, 200)
        gpu = object({
          type           = optional(string)
          gpus_per_node  = number
          gpu_memory_gib = number
        })
        allocatable = optional(object({ cpu = number, memory_gib = number }))
      })), [])
      quota = optional(object({ cpu = number, memory_gib = number, gpus = number }))
    }), {})
  })
  default  = {}
  nullable = false

  validation {
    condition     = length(var.node_pools.ui.node_groups) > 0 && length(var.node_pools.batch.node_groups) > 0
    error_message = "node_pools: the pools ui and batch are required: give at least one node group to each."
  }

  # A pool without node groups is not checked here: the validation above
  # refuses an empty ui or batch pool, and an empty gpu pool means "no GPU".
  validation {
    condition = alltrue([
      for p in local.job_pool_names :
      length(var.node_pools[p].node_groups) == 0 || length(distinct([for g in var.node_pools[p].node_groups : g.instance_type])) >= 2
    ])
    error_message = "node_pools: give node groups of 2 or more instance types to each job pool (ui, batch, and gpu when it has node groups). With one instance type of the size of the largest job, each small job starts a large node, and the jobs cost much more."
  }

  # A node group name is also the value of the label platforma.bio/node-group, so it must be
  # a valid label value: it starts and ends with a letter or a digit.
  validation {
    condition = alltrue([
      for g in flatten([for p in local.job_pool_names : var.node_pools[p].node_groups]) :
      can(regex("^[a-z0-9]([a-z0-9-]{0,21}[a-z0-9])?$", g.name)) && g.max_size >= 1 && g.min_size <= g.max_size
    ])
    error_message = "node_pools: node group names are lowercase letters, digits and '-', at most 23 characters, and start and end with a letter or a digit (the name is the value of the label platforma.bio/node-group); max_size >= 1 and min_size <= max_size."
  }

  # The label platforma.bio/node-group names one node group. Thus each name is used one time in
  # all pools, and the names of the pools system and backend are not available. The module uses
  # the names as map keys, so this check must stop the plan before the module reads the names.
  validation {
    condition = (
      length(distinct(flatten([for p in local.job_pool_names : var.node_pools[p].node_groups[*].name]))) ==
      length(flatten([for p in local.job_pool_names : var.node_pools[p].node_groups[*].name])) &&
      !contains(flatten([for p in local.job_pool_names : var.node_pools[p].node_groups[*].name]), "system") &&
      !contains(flatten([for p in local.job_pool_names : var.node_pools[p].node_groups[*].name]), "backend")
    )
    error_message = "node_pools: each job node group needs its own name in all pools, and the names system and backend are not available (the label platforma.bio/node-group names one node group)."
  }
}

variable "allocatable_reserve" {
  type = object({
    cpu        = optional(number, 0.7)
    memory_gib = optional(number, 1)
  })
  default  = {}
  nullable = false
}

# null (not set) gets the default: both classes on. An object that is set gets no default for a
# key that it does not set: that key is null (off).
variable "provisioning_request" {
  type = object({
    cpu = optional(string)
    gpu = optional(string)
  })
  default  = { cpu = "best-effort-atomic-scale-up.autoscaling.x-k8s.io", gpu = "best-effort-atomic-scale-up.autoscaling.x-k8s.io" }
  nullable = false

  # The upstream cluster autoscaler supports these two classes. Another class (for example
  # queued-provisioning.gke.io of GKE) needs support that the modules do not give.
  # The condition uses "? :" and not "||": "||" also calculates contains() for null, and
  # contains() refuses a null value.
  validation {
    condition = alltrue([
      for c in [var.provisioning_request.cpu, var.provisioning_request.gpu] :
      c == null ? true : contains(["best-effort-atomic-scale-up.autoscaling.x-k8s.io", "check-capacity.autoscaling.x-k8s.io"], c)
    ])
    error_message = "provisioning_request: cpu and gpu must be null, best-effort-atomic-scale-up.autoscaling.x-k8s.io or check-capacity.autoscaling.x-k8s.io."
  }
}

variable "existing_storages" {
  type = object({
    bucket = optional(string)
    workspace = optional(object({
      file_system_id = string
    }))
    database_volume = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.existing_storages.bucket != ""
    error_message = "existing_storages.bucket: give the name of the primary storage bucket, or null."
  }

  validation {
    condition     = var.existing_storages.workspace == null ? true : can(regex("^fs-[0-9a-f]+$", var.existing_storages.workspace.file_system_id))
    error_message = "existing_storages.workspace.file_system_id: give an EFS ID, for example fs-0123456789abcdef0."
  }

  validation {
    condition     = var.existing_storages.database_volume == null ? true : can(regex("^vol-[0-9a-f]+$", var.existing_storages.database_volume))
    error_message = "existing_storages.database_volume: give an EBS volume ID, for example vol-0123456789abcdef0, or null."
  }
}

variable "primary_storage" {
  type = object({
    prefix                          = optional(string, "")
    abort_incomplete_multipart_days = optional(number, 7)
    intelligent_tiering             = optional(bool, true)
  })
  default  = {}
  nullable = false
}

variable "workspace" {
  type = object({
    throughput_mode = optional(string, "elastic")
    base_path       = optional(string, "/platforma")
  })
  default  = {}
  nullable = false
}

variable "disks" {
  type = object({
    database = optional(object({
      iops             = optional(number, 3000)
      throughput_mibps = optional(number, 125)
    }), {})
    logs = optional(object({
      iops             = optional(number, 3000)
      throughput_mibps = optional(number, 125)
      reclaim_policy   = optional(string, "Delete")
    }), {})
    scratch = optional(object({
      type             = optional(string, "gp3")
      iops             = optional(number, 16000)
      throughput_mibps = optional(number, 1000)
      max_size         = optional(string, "16Ti")
      encrypted        = optional(bool, true)
    }), {})
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["gp3", "io1", "io2"], var.disks.scratch.type)
    error_message = "disks.scratch.type: use gp3, io1 or io2."
  }

  validation {
    condition     = contains(["Delete", "Retain"], var.disks.logs.reclaim_policy)
    error_message = "disks.logs.reclaim_policy: use Delete or Retain."
  }

  # max_size: "<number>Gi" or "<number>Ti" (1Ti = 1024Gi), at least 16Ti. The largest EBS
  # volume is 16Ti for gp3 and io1, 64Ti for io2. The condition converts the size to GiB two times
  # (for the minimum and for the maximum): a validation cannot keep it in a local value.
  validation {
    condition = can(regex("^[0-9]+(Gi|Ti)$", var.disks.scratch.max_size)) && try(
      tonumber(regex("^[0-9]+", var.disks.scratch.max_size)) * (endswith(var.disks.scratch.max_size, "Ti") ? 1024 : 1) >= 16384 &&
      tonumber(regex("^[0-9]+", var.disks.scratch.max_size)) * (endswith(var.disks.scratch.max_size, "Ti") ? 1024 : 1) <= (var.disks.scratch.type == "io2" ? 65536 : 16384),
      false
    )
    error_message = "disks.scratch.max_size: give a size in Gi or Ti, at least 16Ti, and not more than the volume type allows (gp3 and io1: 16Ti; io2: 64Ti)."
  }
}

variable "data_libraries" {
  type = list(object({
    bucket = string
    prefix = optional(string, "")
  }))
  default  = []
  nullable = false
}

variable "dns" {
  type = object({
    zone_id          = optional(string)
    create_zone_name = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = !(var.dns.zone_id != null && var.dns.create_zone_name != null)
    error_message = "dns: set zone_id or create_zone_name, not both."
  }
}

variable "tls" {
  type = object({
    mode         = optional(string, "managed")
    certificates = optional(list(string), [])
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["managed", "existing", "none"], var.tls.mode)
    error_message = "tls.mode: use managed, existing or none."
  }

  validation {
    condition     = var.tls.mode != "existing" || length(var.tls.certificates) > 0
    error_message = "tls.mode = existing needs at least one ACM certificate ARN in tls.certificates."
  }

  validation {
    condition     = var.tls.mode == "existing" || length(var.tls.certificates) == 0
    error_message = "tls.certificates: set them only with tls.mode = existing."
  }

  validation {
    condition     = alltrue([for c in var.tls.certificates : can(regex("^arn:[a-z-]+:acm:[a-z0-9-]+:[0-9]{12}:certificate/.+$", c))])
    error_message = "tls.certificates: give ACM certificate ARNs (arn:<partition>:acm:<region>:<account>:certificate/<id>)."
  }
}

variable "gateway" {
  type = object({
    allowed_cidrs        = optional(list(string), ["0.0.0.0/0"])
    scheme               = optional(string, "external")
    idle_timeout_seconds = optional(number, 3600)
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["external", "internal"], var.gateway.scheme)
    error_message = "gateway.scheme: use external or internal."
  }

  validation {
    condition = try(
      length(var.gateway.allowed_cidrs) > 0 &&
      alltrue([for c in var.gateway.allowed_cidrs : can(cidrhost(c, 0))]),
      false
    )
    error_message = "gateway.allowed_cidrs: give one or more CIDR blocks, for example [\"203.0.113.0/24\"]. [\"0.0.0.0/0\"] (the default) = the entry point is open to the whole internet."
  }

  validation {
    condition     = var.gateway.idle_timeout_seconds >= 300 && var.gateway.idle_timeout_seconds <= 4000 && floor(var.gateway.idle_timeout_seconds) == var.gateway.idle_timeout_seconds
    error_message = "gateway.idle_timeout_seconds: use a whole number from 300 to 4000. The gRPC streams need at least 300 s; the ALB accepts at most 4000 s."
  }
}

variable "registries" {
  type = object({
    default_docker_registry   = optional(string, "")
    trusted_docker_registries = optional(list(string), [])
    assets_registry_url       = optional(string, "")
  })
  default  = {}
  nullable = false
}

variable "registry_mirrors" {
  type = object({
    software = optional(object({
      enabled  = optional(bool, true)
      upstream = optional(string, "https://quay.io")
    }), {})
    backend = optional(object({
      enabled  = optional(bool, true)
      upstream = optional(string, "https://quay.io")
    }), {})
  })
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for c in [var.registry_mirrors.software, var.registry_mirrors.backend] :
      contains(["https://quay.io", "https://public.ecr.aws", "https://registry.k8s.io"], c.upstream)
    ])
    error_message = "registry_mirrors: upstream must be https://quay.io, https://public.ecr.aws or https://registry.k8s.io: ECR pull-through caches without credentials support only these registries."
  }
}
