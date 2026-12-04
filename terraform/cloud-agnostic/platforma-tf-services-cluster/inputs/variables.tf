# =============================================================================
# Inputs of the submodule: the types, the default values and the checks
# =============================================================================
# The main module gives each object input two times: as var.raw (before the
# type conversion) and as a typed variable (after it). The descriptions of the
# inputs are in ../variables.tf. A null value gets the default value.
#
# The validations read the lists of pools from the locals below.
# =============================================================================

locals {
  # The job pools. A job pool has node groups and a quota.
  job_pools = ["ui", "batch", "gpu"]
  # The job pools that always exist. The pool gpu is optional.
  required_job_pools = ["ui", "batch"]
  # All pools: the pool of the backend pod and the job pools.
  all_pools = concat(["backend"], local.job_pools)
}

variable "raw" {
  description = "The object inputs before the type conversion. unknown-keys.tf compares them with the inputs after the conversion."
  type        = any
}

variable "cluster_config" {
  type = object({
    contract_version = number
    namespaces       = list(string)

    # node_selector and tolerations are Kubernetes objects. They use the field names
    # and the shape of Kubernetes, so that the module can give them unchanged to Kubernetes.
    node_pools = object({
      # The pool of the backend pod. If it is not set, the chart uses its default pool
      # (the label platforma.bio/pool=backend). An empty node_selector and empty tolerations
      # put the backend pod on shared nodes.
      backend = optional(object({
        node_selector = map(string)
        tolerations = list(object({
          key               = optional(string)
          operator          = optional(string)
          value             = optional(string)
          effect            = optional(string)
          tolerationSeconds = optional(number)
        }))
      }))

      ui = object({
        node_selector = map(string)
        tolerations = list(object({
          key               = optional(string)
          operator          = optional(string)
          value             = optional(string)
          effect            = optional(string)
          tolerationSeconds = optional(number)
        }))
        node_groups = list(object({
          name     = string
          max_size = number
          # What one job can use on one node: the allocatable of the node minus the requests of
          # the DaemonSets. The module uses it as is.
          allocatable = optional(object({ cpu = number, memory_gib = number }))
        }))
        quota = optional(object({ cpu = number, memory_gib = number }))
      })

      batch = object({
        node_selector = map(string)
        tolerations = list(object({
          key               = optional(string)
          operator          = optional(string)
          value             = optional(string)
          effect            = optional(string)
          tolerationSeconds = optional(number)
        }))
        node_groups = list(object({
          name     = string
          max_size = number
          # What one job can use on one node: the allocatable of the node minus the requests of
          # the DaemonSets. The module uses it as is.
          allocatable = optional(object({ cpu = number, memory_gib = number }))
        }))
        quota = optional(object({ cpu = number, memory_gib = number }))
      })

      gpu = optional(object({
        node_selector = map(string)
        tolerations = list(object({
          key               = optional(string)
          operator          = optional(string)
          value             = optional(string)
          effect            = optional(string)
          tolerationSeconds = optional(number)
        }))
        node_groups = list(object({
          name           = string
          max_size       = number
          gpu_memory_gib = number
          gpus_per_node  = optional(number, 1)
          # The allocatable of the node minus the requests of the DaemonSets, as in ui and batch.
          allocatable = optional(object({ cpu = number, memory_gib = number }))
        }))
        quota = optional(object({ cpu = number, memory_gib = number, gpus = number }))
      }))
    })

    # enabled: true when a cluster autoscaler adds and removes the nodes of the job pools.
    # It selects the quota rule. With true, the quota is max_size x allocatable. With false,
    # the quota is the value that you set, or the capacity of the nodes that exist now.
    # provisioning_request: the ProvisioningRequest class of CPU jobs (flavors ui and batch)
    # and of GPU jobs (flavor gpu). With null, Kueue admits these jobs by quota only.
    # A class needs enabled = true.
    autoscaling = object({
      enabled = bool
      provisioning_request = object({
        cpu = optional(string)
        gpu = optional(string)
      })
    })

    # The module copies these values to the output `infrastructure`. It reads only the backend
    # ServiceAccount and the Gateway implementations of the entry points (rbac.tf).
    # A value that is not set stays null, and platforma-tf-services applies its default.
    cloud_values = object({
      # The user and the group of the backend pod and the job pods. They also own the workspace.
      # With null, platforma-tf-services applies its default.
      run_as = optional(object({
        user  = number
        group = number
      }))
      jobs = object({
        service_account = object({
          create      = optional(bool)
          name        = string
          annotations = optional(map(string))
        })
      })
      registries = optional(object({
        default_docker_registry   = optional(string)
        trusted_docker_registries = optional(list(string))
        assets_registry_url       = optional(string)
        backend_image_repository  = optional(string)
      }))
      backend = object({
        service_account = object({
          create      = optional(bool)
          name        = string
          annotations = optional(map(string))
        })
        # The CPU (cores) and the memory (GiB) that the backend pod can use on its node.
        # platforma-tf-services gives the pod this value when the administrator sets no
        # resources. null: the infrastructure does not know it.
        allocatable = optional(object({
          cpu        = number
          memory_gib = number
        }))
      })
      # hosts: the hosts that DNS and TLS of the infrastructure cover. '*' matches exactly one
      # label of a DNS name.
      # entry_points: one entry point for each host, with exactly one of gateway and ingress.
      # An empty list gives no external access.
      network = optional(object({
        hosts = list(string)
        entry_points = list(object({
          host = string
          gateway = optional(object({
            name           = string
            namespace      = string
            section_name   = string
            implementation = string
            annotations    = optional(map(string), {})
          }))
          ingress = optional(object({
            class_name  = string
            annotations = optional(map(string), {})
            tls_secret = optional(object({
              name = string
            }))
          }))
        }))
        backend_security_policy = optional(string)
      }))
      ca_bundle = optional(object({
        config_map = optional(object({
          name = optional(string)
          key  = optional(string)
        }))
        file_path = optional(string)
      }))
      volumes = optional(object({
        database = optional(object({
          storage_class = optional(string)
          volume_name   = optional(string)
        }))
        logs = optional(object({
          storage_class = optional(string)
          volume_name   = optional(string)
        }))
        workspace = optional(object({
          storage_class = optional(string)
          volume_name   = optional(string)
        }))
        scratch = optional(object({
          enabled       = optional(bool)
          storage_class = optional(string)
          min_size      = optional(string)
          max_size      = optional(string)
        }))
      }))
      primary_storage = object({
        s3 = optional(object({
          bucket                = optional(string)
          region                = optional(string)
          prefix                = optional(string)
          endpoint              = optional(string)
          external_endpoint     = optional(string)
          data_integrity_checks = optional(bool)
          secret = optional(object({
            access_key = optional(object({ name = optional(string), key = optional(string) }))
            secret_key = optional(object({ name = optional(string), key = optional(string) }))
          }))
        }))
        gcs = optional(object({
          bucket          = optional(string)
          project_id      = optional(string)
          prefix          = optional(string)
          service_account = optional(string)
        }))
      })
    })
  })

  # ---------------------------------------------------------------------------
  # Contract version: a version in the list of this release.
  # ---------------------------------------------------------------------------
  validation {
    condition     = contains([1], var.cluster_config.contract_version)
    error_message = "cluster_config.contract_version: this release of platforma-tf-services-cluster supports the contract versions [1] only."
  }

  # ---------------------------------------------------------------------------
  # Namespaces
  # ---------------------------------------------------------------------------
  validation {
    condition     = length(var.cluster_config.namespaces) > 0
    error_message = "cluster_config.namespaces: set at least one namespace of Platforma."
  }
  validation {
    condition     = length(distinct(var.cluster_config.namespaces)) == length(var.cluster_config.namespaces)
    error_message = "cluster_config.namespaces: each namespace must be in the list one time only."
  }
  validation {
    condition = alltrue([
      for ns in var.cluster_config.namespaces :
      length(ns) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", ns))
    ])
    error_message = "cluster_config.namespaces: each namespace must be an RFC 1123 label (lowercase letters, digits and '-', at most 63 characters)."
  }

  # ---------------------------------------------------------------------------
  # Node pools
  # ---------------------------------------------------------------------------
  validation {
    condition = alltrue([
      length(var.cluster_config.node_pools.ui.node_groups) > 0,
      length(var.cluster_config.node_pools.batch.node_groups) > 0,
      var.cluster_config.node_pools.gpu == null ? true : length(var.cluster_config.node_pools.gpu.node_groups) > 0,
    ])
    error_message = "cluster_config.node_pools: ui.node_groups and batch.node_groups (and gpu.node_groups when gpu is set) must have at least one node group."
  }
  # allocatable is optional. Some versions of Terraform and OpenTofu evaluate both
  # sides of && and ||, so the
  # expression "ng.allocatable == null || ng.allocatable.cpu > 0" gives an error
  # when allocatable is null. Here, try() catches this error and gives the result
  # for a null allocatable: true. Examples:
  #   allocatable = null                       -> error -> try() gives true
  #   allocatable = { cpu = 4, memory_gib = 16 } -> true
  #   allocatable = { cpu = 4, memory_gib = 0 }  -> false (the plan stops)
  validation {
    condition = alltrue(flatten([
      for pool in local.job_pools : [
        for ng in try(var.cluster_config.node_pools[pool].node_groups, []) :
        ng.max_size >= 0 && floor(ng.max_size) == ng.max_size && try(ng.allocatable.cpu > 0 && ng.allocatable.memory_gib > 0, ng.allocatable == null)
      ]
    ]))
    error_message = "cluster_config.node_pools.<pool>.node_groups: max_size must be a whole number >= 0, and allocatable.cpu and allocatable.memory_gib must be > 0."
  }

  # Allocatable. With autoscaling.enabled = true, each node group must have allocatable.
  # With autoscaling.enabled = false, each job pool has one of two modes. In the first mode,
  # quota and the allocatable of each node group are set. In the second mode, none of them is
  # set, and the module reads the nodes.
  validation {
    condition = !var.cluster_config.autoscaling.enabled || alltrue(flatten([
      for pool in local.job_pools : [
        for ng in try(var.cluster_config.node_pools[pool].node_groups, []) : ng.allocatable != null
      ]
    ]))
    error_message = "cluster_config.node_pools.<pool>.node_groups: with autoscaling.enabled = true, each node group must have allocatable."
  }
  validation {
    condition = var.cluster_config.autoscaling.enabled || alltrue([
      for pool in local.job_pools : (
        try(var.cluster_config.node_pools[pool].quota, null) != null
        ? alltrue([for ng in try(var.cluster_config.node_pools[pool].node_groups, []) : ng.allocatable != null])
        : alltrue([for ng in try(var.cluster_config.node_pools[pool].node_groups, []) : ng.allocatable == null])
      )
    ])
    error_message = "cluster_config.node_pools.<pool>: with autoscaling.enabled = false, set quota and the allocatable of each node group of the pool, or set none of them (the module then reads the nodes of the pool)."
  }
  validation {
    condition = alltrue([
      for pool in local.job_pools :
      length(distinct([for ng in try(var.cluster_config.node_pools[pool].node_groups, []) : ng.name])) == length(try(var.cluster_config.node_pools[pool].node_groups, []))
    ])
    error_message = "cluster_config.node_pools.<pool>.node_groups: the names of the node groups of one pool must be unique."
  }
  validation {
    condition = var.cluster_config.node_pools.gpu == null ? true : alltrue([
      for ng in var.cluster_config.node_pools.gpu.node_groups :
      ng.gpu_memory_gib > 0 && ng.gpus_per_node >= 1 && floor(ng.gpus_per_node) == ng.gpus_per_node
    ])
    error_message = "cluster_config.node_pools.gpu.node_groups: gpu_memory_gib must be > 0, and gpus_per_node a whole number >= 1."
  }
  # platforma-tf-services has the same check of the tolerations. This
  # module accepts input that is written by hand too, so it checks again.
  # try(..., []) gives an empty list for a pool that is not set (backend, gpu).
  validation {
    condition = alltrue(flatten([
      for pool in local.all_pools : [
        for t in try(var.cluster_config.node_pools[pool].tolerations, []) : alltrue([
          t.operator == null ? true : contains(["Equal", "Exists"], t.operator),
          t.effect == null ? true : contains(["NoSchedule", "PreferNoSchedule", "NoExecute"], t.effect),
        ])
      ]
    ]))
    error_message = "cluster_config.node_pools.<pool>.tolerations: operator must be Equal or Exists, and effect must be NoSchedule, PreferNoSchedule or NoExecute."
  }

  # Quotas. With autoscaling.enabled = true, a quota must not be more than the sum of
  # max_size x allocatable of the node groups. A larger quota admits jobs that cannot start.
  # With autoscaling.enabled = false, the module does not compare a quota with the nodes.
  # The quota that you set is the value that the module uses.
  validation {
    condition = alltrue(concat(
      [
        for pool in local.required_job_pools :
        var.cluster_config.node_pools[pool].quota == null ? true : (var.cluster_config.node_pools[pool].quota.cpu > 0 && var.cluster_config.node_pools[pool].quota.memory_gib > 0)
      ],
      [
        try(var.cluster_config.node_pools.gpu.quota, null) == null ? true : (
          var.cluster_config.node_pools.gpu.quota.cpu > 0 && var.cluster_config.node_pools.gpu.quota.memory_gib > 0 && var.cluster_config.node_pools.gpu.quota.gpus >= 0
        )
      ],
    ))
    error_message = "cluster_config.node_pools.<pool>.quota: cpu and memory_gib must be > 0, and gpus >= 0."
  }
  validation {
    condition = !var.cluster_config.autoscaling.enabled || alltrue([
      for pool in local.required_job_pools :
      var.cluster_config.node_pools[pool].quota == null ? true : alltrue([
        var.cluster_config.node_pools[pool].quota.cpu <= sum(concat([0], [for ng in var.cluster_config.node_pools[pool].node_groups : ng.max_size * try(ng.allocatable.cpu, 0)])),
        var.cluster_config.node_pools[pool].quota.memory_gib <= sum(concat([0], [for ng in var.cluster_config.node_pools[pool].node_groups : ng.max_size * try(ng.allocatable.memory_gib, 0)])),
      ])
    ])
    error_message = "cluster_config.node_pools.<ui|batch>.quota: with autoscaling.enabled = true, cpu and memory_gib must not be more than the sum of max_size x allocatable of the node groups of the pool."
  }
  validation {
    condition = (!var.cluster_config.autoscaling.enabled || try(var.cluster_config.node_pools.gpu.quota, null) == null) ? true : alltrue([
      var.cluster_config.node_pools.gpu.quota.cpu <= sum(concat([0], [for ng in var.cluster_config.node_pools.gpu.node_groups : ng.max_size * try(ng.allocatable.cpu, 0)])),
      var.cluster_config.node_pools.gpu.quota.memory_gib <= sum(concat([0], [for ng in var.cluster_config.node_pools.gpu.node_groups : ng.max_size * try(ng.allocatable.memory_gib, 0)])),
      var.cluster_config.node_pools.gpu.quota.gpus <= sum(concat([0], [for ng in var.cluster_config.node_pools.gpu.node_groups : ng.max_size * ng.gpus_per_node])),
    ])
    error_message = "cluster_config.node_pools.gpu.quota: with autoscaling.enabled = true, cpu, memory_gib and gpus must not be more than the sum of max_size x allocatable (and max_size x gpus_per_node) of the GPU node groups."
  }

  # ---------------------------------------------------------------------------
  # Autoscaling
  # ---------------------------------------------------------------------------
  validation {
    condition     = var.cluster_config.autoscaling.enabled || (var.cluster_config.autoscaling.provisioning_request.cpu == null && var.cluster_config.autoscaling.provisioning_request.gpu == null)
    error_message = "cluster_config.autoscaling: a class in provisioning_request needs enabled = true. ProvisioningRequest needs a cluster autoscaler that adds the nodes of a job. Set provisioning_request.cpu and gpu to null, or enabled = true when a cluster autoscaler runs."
  }
  validation {
    condition = alltrue([
      for c in [var.cluster_config.autoscaling.provisioning_request.cpu, var.cluster_config.autoscaling.provisioning_request.gpu] : c == null || try(length(c) > 0, false)
    ])
    error_message = "cluster_config.autoscaling.provisioning_request: cpu and gpu must be a class or null, not an empty string."
  }
  validation {
    condition     = var.cluster_config.autoscaling.provisioning_request.gpu == null || try(var.cluster_config.node_pools.gpu, null) != null
    error_message = "cluster_config.autoscaling.provisioning_request.gpu: a class for GPU jobs needs node_pools.gpu. Set gpu = null, or add the GPU pool."
  }

  # ---------------------------------------------------------------------------
  # Cloud values: only the values without a default in platforma-tf-services
  # ---------------------------------------------------------------------------
  validation {
    condition     = length(var.cluster_config.cloud_values.jobs.service_account.name) > 0 && length(var.cluster_config.cloud_values.backend.service_account.name) > 0
    error_message = "cluster_config.cloud_values.jobs.service_account.name and cluster_config.cloud_values.backend.service_account.name are required. Set the names that the infrastructure binds to its cloud identity."
  }
  validation {
    condition     = (var.cluster_config.cloud_values.primary_storage.s3 == null) != (var.cluster_config.cloud_values.primary_storage.gcs == null)
    error_message = "cluster_config.cloud_values.primary_storage: set exactly one of s3 and gcs."
  }

  # ---------------------------------------------------------------------------
  # Network: the entry points and the hosts that DNS and TLS cover
  # ---------------------------------------------------------------------------
  # platforma-tf-services has the same checks of the network. This
  # module accepts input that is written by hand too, so it checks again.
  # The two modules use the same expressions. try(..., []) is necessary here,
  # because the network can be null.
  validation {
    condition = alltrue([
      for h in concat(try(var.cluster_config.cloud_values.network.hosts, []), [for ep in try(var.cluster_config.cloud_values.network.entry_points, []) : ep.host]) :
      can(regex("^(\\*\\.)?([a-z0-9]([-a-z0-9]*[a-z0-9])?\\.)*[a-z0-9]([-a-z0-9]*[a-z0-9])?$", lower(h)))
    ])
    error_message = "cluster_config.cloud_values.network: each host (in hosts and in entry_points) must be a DNS name, for example platforma.example.com. Only the first label can be '*'."
  }
  validation {
    condition = length(distinct([
      for ep in try(var.cluster_config.cloud_values.network.entry_points, []) : lower(ep.host)
    ])) == length(try(var.cluster_config.cloud_values.network.entry_points, []))
    error_message = "cluster_config.cloud_values.network.entry_points: each host must be in the list one time only."
  }
  validation {
    condition = alltrue([
      for ep in try(var.cluster_config.cloud_values.network.entry_points, []) : (ep.gateway == null) != (ep.ingress == null)
    ])
    error_message = "cluster_config.cloud_values.network.entry_points: each entry point must set exactly one of gateway and ingress."
  }
  validation {
    condition = alltrue([
      for ep in try(var.cluster_config.cloud_values.network.entry_points, []) :
      ep.gateway == null ? true : contains(["aws-load-balancer-controller", "gke-gateway", "azure-agc", "generic"], coalesce(ep.gateway.implementation, "-"))
    ])
    error_message = "cluster_config.cloud_values.network.entry_points[].gateway.implementation is required: aws-load-balancer-controller, gke-gateway, azure-agc or generic."
  }
  validation {
    condition = alltrue([
      for ep in try(var.cluster_config.cloud_values.network.entry_points, []) :
      ep.gateway == null ? true : length(ep.gateway.name) > 0
    ])
    error_message = "cluster_config.cloud_values.network.entry_points[].gateway.name must not be empty."
  }
  validation {
    condition = alltrue([
      for ep in try(var.cluster_config.cloud_values.network.entry_points, []) :
      ep.ingress == null ? true : try(length(ep.ingress.class_name), 0) > 0
    ])
    error_message = "cluster_config.cloud_values.network.entry_points[].ingress.class_name is required: the IngressClass."
  }
  # A host of an entry point is covered when hosts has it, or has the wildcard
  # of its parent domain. "*.example.com" covers "a.example.com". It does not
  # cover "example.com" or "a.b.example.com". TLS certificates use the same
  # rule.
  validation {
    condition = length([
      for ep in try(var.cluster_config.cloud_values.network.entry_points, []) : ep.host
      if !contains([for h in try(var.cluster_config.cloud_values.network.hosts, []) : lower(h)], lower(ep.host)) &&
      !contains([for h in try(var.cluster_config.cloud_values.network.hosts, []) : lower(h)], replace(lower(ep.host), "/^[^.*]+\\./", "*."))
    ]) == 0
    error_message = "cluster_config.cloud_values.network.entry_points: DNS and TLS must work for the host of each entry point. network.hosts must have the host, or the wildcard '*.<parent domain>' of the host ('*' matches exactly one label)."
  }
}

variable "components" {
  type = object({
    # Queue statistics in the Desktop App. With true, the backend gets read rights on the two
    # ClusterQueues (rbac.tf). With false, it gets no rights, and the Desktop App shows no
    # queue statistics.
    queue_statistics = optional(object({
      enabled = optional(bool, true)
    }), {})
    kueue = optional(object({
      # The names of the queues and the priority classes that the module creates,
      # or (with create_queues = false) that the cluster has. The output gives
      # them to platforma-tf-services.
      cluster_queues = optional(object({
        ui    = optional(string, "platforma-ui")
        batch = optional(string, "platforma-batch")
      }), {})
      priority_classes = optional(object({
        ui     = optional(string, "platforma-ui")
        low    = optional(string, "platforma-low")
        normal = optional(string, "platforma-normal")
        high   = optional(string, "platforma-high")
      }), {})

      # true: the module installs the Kueue controller, its CRDs and its configuration.
      install = optional(bool, true)
      # true: the module creates the ResourceFlavors, the ClusterQueues, the
      # WorkloadPriorityClasses and the admission checks.
      create_queues = optional(bool, true)
      # true: the two ClusterQueues are in one cohort, and the UI queue can use the idle quota of
      # the batch flavor. The UI queue lends nothing. The batch queue borrows nothing.
      # false: the two queues are separate.
      ui_borrows_batch_quota = optional(bool, true)
      chart_repository       = optional(string, "oci://registry.k8s.io/kueue/charts")
      image = optional(object({
        repository  = optional(string, "registry.k8s.io/kueue/kueue")
        pull_policy = optional(string, "IfNotPresent")
      }), {})
    }), {})

    appwrapper = optional(object({
      # true: the module installs the AppWrapper controller and its CRD.
      install = optional(bool, true)
      # The source of the chart `appwrapper`: an OCI or HTTP(S) repository (the default, or a
      # mirror), or a local directory that holds the chart directory `appwrapper` (for example
      # helm/charts of a checkout, for an install with no internet access). null gives the
      # default. A mirror and a local directory must hold the pinned version.
      chart_repository = optional(string, "oci://ghcr.io/milaboratory/platforma-install")
      image = optional(object({
        repository  = optional(string, "containers.pl-open.science/milaboratories/pl-containers")
        pull_policy = optional(string, "IfNotPresent")
      }), {})
      # true: the chart installs the admission webhooks of AppWrapper (chart value
      # webhooks.enabled). Platforma does not need them: only the backend creates
      # AppWrappers. Set true when other users can create AppWrappers in the
      # cluster: then the validating webhook stops a user who puts objects into an
      # AppWrapper that the user cannot create directly.
      webhooks_enabled = optional(bool, false)
    }), {})

    namespaces = optional(object({
      # true: the module creates the namespaces of cluster_config.namespaces.
      create = optional(bool, true)
    }), {})

    rbac = optional(object({
      # The name of the ClusterRole that adds the rights on the Kueue and AppWrapper objects to
      # the role admin. ClusterRoles are not in a namespace: two installations of this module in
      # one cluster need two different names.
      namespace_admin_role = optional(string, "platforma-namespace-admin")
      # The name of the ClusterRole that lets the backend read its two ClusterQueues
      # (components.queue_statistics). Its ClusterRoleBindings are <name>-<namespace>. Two
      # installations of this module in one cluster need two different names: each installation
      # writes the names of its own queues into the role.
      queue_reader_role = optional(string, "platforma-queue-reader")
    }), {})
  })
  default  = {}
  nullable = false

  validation {
    condition     = !var.components.kueue.install || var.components.kueue.create_queues
    error_message = "components.kueue: create_queues = false with install = true is not supported. A new Kueue has no queues: set create_queues = true, or set install = false when the cluster has Kueue and the queues already."
  }
  validation {
    condition     = length(var.components.rbac.namespace_admin_role) <= 253 && can(regex("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$", var.components.rbac.namespace_admin_role))
    error_message = "components.rbac.namespace_admin_role: the name must be a DNS subdomain name (lowercase letters, digits, '-' and '.', at most 253 characters)."
  }
  # The ClusterRoleBinding of a namespace is <queue_reader_role>-<namespace>, and a namespace name
  # has at most 63 characters. Thus the role name has at most 253 - 64 = 189 characters.
  validation {
    condition     = length(var.components.rbac.queue_reader_role) <= 189 && can(regex("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$", var.components.rbac.queue_reader_role))
    error_message = "components.rbac.queue_reader_role: the name must be a DNS subdomain name (lowercase letters, digits, '-' and '.') of at most 189 characters."
  }
  validation {
    condition = alltrue([
      for n in concat(values(var.components.kueue.cluster_queues), values(var.components.kueue.priority_classes)) :
      length(n) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", n))
    ])
    error_message = "components.kueue.cluster_queues and components.kueue.priority_classes: each name must be an RFC 1123 label (lowercase letters, digits and '-')."
  }
  validation {
    condition     = var.components.kueue.cluster_queues.ui != var.components.kueue.cluster_queues.batch
    error_message = "components.kueue.cluster_queues: ui and batch must be two different ClusterQueues."
  }
  validation {
    condition     = length(distinct(values(var.components.kueue.priority_classes))) == 4
    error_message = "components.kueue.priority_classes: ui, low, normal and high must be four different WorkloadPriorityClasses. The UI tasks need their own class."
  }
  # platforma-tf-services checks the pull policy of its images in the
  # same way.
  validation {
    condition = alltrue([
      for p in [var.components.kueue.image.pull_policy, var.components.appwrapper.image.pull_policy] :
      contains(["Always", "IfNotPresent", "Never"], p)
    ])
    error_message = "components.<kueue|appwrapper>.image.pull_policy must be Always, IfNotPresent or Never."
  }
}
