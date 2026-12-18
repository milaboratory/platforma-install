# =============================================================================
# Types, default values and checks of the object inputs
# =============================================================================
# The descriptions of the inputs are in ../variables.tf. A null value gets the
# default value.
#
# Some required keys have the type optional(...) without a default. The
# reason: a missing key then does not give a general type error. A
# validation below finds it and tells which key to set and why. Use the same
# pattern when you add a required key.
#
# A key with the type optional(<type>) without a default can be null. When
# you add such a key, read "Rule for a new key" in ../chart-values.tf.
#
# In Terraform 1.5, a validation can read only its own variable. Thus some
# lists (for example the supported contract versions) are written here again.
# =============================================================================

variable "raw" {
  description = "The object inputs before the type conversion. unknown-keys.tf compares them with the inputs after the conversion."
  type        = any
}

variable "infrastructure" {
  type = object({
    contract_version = number
    namespaces       = optional(list(string), ["platforma"])

    # The owner of the workspace. The backend pod and all job pods run as this user and group.
    run_as = optional(object({
      user  = optional(number, 1010)
      group = optional(number, 1010)
    }), {})

    jobs = object({
      cluster_queues = optional(object({
        ui = optional(object({
          name           = optional(string, "platforma-ui")
          priority_class = optional(string, "platforma-ui")
        }), {})
        batch = optional(object({
          name = optional(string, "platforma-batch")
          priority_classes = optional(object({
            low    = optional(string, "platforma-low")
            normal = optional(string, "platforma-normal")
            high   = optional(string, "platforma-high")
          }), {})
        }), {})
      }), {})
      queue_statistics = optional(bool, true)
      # Required: cpu and memory. They are the allocatable resources of one
      # batch node ("allocatable" is the part of a node that pods can use).
      # cpu is a whole number of cores (for example 15). memory is a string
      # with a unit (for example "55Gi"). The GPU keys use the same types.
      # gpu = {} means: the cluster has no GPU jobs.
      max_request = object({
        cpu    = optional(number)
        memory = optional(string)
        gpu = optional(object({
          vram   = optional(string)
          cpu    = optional(number)
          memory = optional(string)
        }), {})
      })
      # Required: name. The infrastructure binds its cloud identity to this
      # name.
      service_account = object({
        create      = optional(bool, true)
        name        = optional(string)
        annotations = optional(map(string), {})
      })
    })

    registries = optional(object({
      default_docker_registry   = optional(string, "")
      trusted_docker_registries = optional(list(string), [])
      assets_registry_url       = optional(string, "")
      # The cache of the backend image in the cloud. "" = no cache. The backend
      # uses it when backend_service.backend.image.repository is not set.
      backend_image_repository = optional(string, "")
    }), {})

    backend = object({
      # null: the chart puts the backend pod on its pool `backend`.
      # {} and []: the backend pod runs on shared nodes.
      # These are Kubernetes objects. They use the Kubernetes field names and
      # go to the chart unchanged.
      node_selector = optional(map(string))
      tolerations = optional(list(object({
        key               = optional(string)
        operator          = optional(string)
        value             = optional(string)
        effect            = optional(string)
        tolerationSeconds = optional(number)
      })))
      # Required: name. The infrastructure binds its cloud identity to this
      # name.
      service_account = object({
        create      = optional(bool, true)
        name        = optional(string)
        annotations = optional(map(string), {})
      })
      # The CPU and the memory that the backend pod can use on its node (the allocatable of the
      # node). cpu is in cores (for example 7.2), memory_gib is in GiB (for example 26). null:
      # the infrastructure does not know it. Without backend_service.backend.resources, the
      # backend pod requests this value. A larger explicit value stops the plan (backend.tf).
      allocatable = optional(object({
        cpu        = number
        memory_gib = number
      }))
    })

    network = optional(object({
      # The host names that have DNS records and a TLS certificate. '*'
      # matches exactly one label.
      hosts = optional(list(string), [])
      # [] means: no access from outside the cluster. Each entry point has a
      # host and exactly one of gateway and ingress.
      entry_points = optional(list(object({
        host = string
        gateway = optional(object({
          name         = optional(string, "platforma-gateway")
          namespace    = optional(string, "platforma-gateway")
          section_name = optional(string, "platforma")
          # Required. The Gateway controller: aws-load-balancer-controller,
          # gke-gateway, azure-agc or generic (any other controller).
          implementation = optional(string)
          annotations    = optional(map(string), {})
        }))
        ingress = optional(object({
          # Required: the IngressClass.
          class_name  = optional(string)
          annotations = optional(map(string), {})
          tls_secret = optional(object({
            name = optional(string, "")
          }), {})
        }))
      })), [])
      # A reference to a security object of the cloud that the Gateway
      # implementation attaches to the backend Service, for example an
      # allow-list of addresses. Its meaning depends on the implementation of
      # the entry points:
      # - gke-gateway: the name of a Cloud Armor security policy. The
      #   GCPBackendPolicy of the backend Service gets it.
      # The other implementations do not support it: the chart refuses it.
      # "" = no policy.
      backend_security_policy = optional(string, "")
    }), {})

    ca_bundle = optional(object({
      config_map = optional(object({
        name = optional(string, "")
        key  = optional(string, "ca-certificates.crt")
      }), {})
      file_path = optional(string, "/etc/ssl/certs/ca-certificates.crt")
    }), {})

    volumes = optional(object({
      database = optional(object({
        storage_class = optional(string, "platforma-database")
        volume_name   = optional(string, "")
      }), {})
      logs = optional(object({
        storage_class = optional(string, "platforma-logs")
        volume_name   = optional(string, "")
      }), {})
      workspace = optional(object({
        storage_class = optional(string, "platforma-workspace")
        volume_name   = optional(string, "")
      }), {})
      scratch = optional(object({
        enabled       = optional(bool, false)
        storage_class = optional(string, "platforma-scratch")
        min_size      = optional(string, "")
        max_size      = optional(string, "16Ti")
      }), {})
    }), {})

    # Set exactly one of s3 and gcs.
    primary_storage = object({
      s3 = optional(object({
        bucket                = optional(string, "")
        region                = optional(string, "")
        prefix                = optional(string, "")
        endpoint              = optional(string, "")
        external_endpoint     = optional(string, "")
        data_integrity_checks = optional(bool, true)
        # Empty names: the backend uses its cloud identity, not a Secret.
        secret = optional(object({
          access_key = optional(object({
            name = optional(string, "")
            key  = optional(string, "access-key")
          }), {})
          secret_key = optional(object({
            name = optional(string, "")
            key  = optional(string, "secret-key")
          }), {})
        }), {})
      }))
      gcs = optional(object({
        bucket          = optional(string, "")
        project_id      = optional(string, "")
        prefix          = optional(string, "")
        service_account = optional(string, "")
      }))
    })
  })
  nullable = false

  # The contract version is checked in outputs.tf (output infrastructure): the
  # check reads local.supported_contract_versions, and a validation of
  # Terraform 1.5 cannot read a local value.

  # ---------------------------------------------------------------------------
  # Namespaces and the user of the pods
  # ---------------------------------------------------------------------------
  validation {
    condition     = length(var.infrastructure.namespaces) > 0
    error_message = "infrastructure.namespaces: the infrastructure must give at least one namespace."
  }
  validation {
    condition     = var.infrastructure.run_as.user >= 1 && var.infrastructure.run_as.group >= 1 && floor(var.infrastructure.run_as.user) == var.infrastructure.run_as.user && floor(var.infrastructure.run_as.group) == var.infrastructure.run_as.group
    error_message = "infrastructure.run_as: user and group must be whole numbers above 0. The pods run as a non-root user."
  }

  # ---------------------------------------------------------------------------
  # Jobs
  # ---------------------------------------------------------------------------
  validation {
    # try() gives false when cpu is null: a null value cannot be compared.
    condition     = try(var.infrastructure.jobs.max_request.cpu >= 1 && floor(var.infrastructure.jobs.max_request.cpu) == var.infrastructure.jobs.max_request.cpu, false)
    error_message = "infrastructure.jobs.max_request.cpu is required: the allocatable CPU of one batch node, a whole number of cores, at least 1 (for example 15). It has no default."
  }
  validation {
    # The backend reads this value as a size, not as a Kubernetes quantity. The chart accepts
    # the same form (platforma-backend.validate.size).
    condition     = var.infrastructure.jobs.max_request.memory != null && can(regex("^[0-9]+(\\.[0-9]+)?([KMGTPE]i?)?$", coalesce(var.infrastructure.jobs.max_request.memory, "x")))
    error_message = "infrastructure.jobs.max_request.memory is required: the allocatable memory of the same batch node (for example 55Gi). It has no default."
  }
  validation {
    condition = (
      length([for v in values(var.infrastructure.jobs.max_request.gpu) : v if v != null]) == 0 ||
      alltrue([
        can(regex("^[0-9]+(\\.[0-9]+)?([KMGTPE]i?)?$", coalesce(var.infrastructure.jobs.max_request.gpu.vram, "x"))),
        try(var.infrastructure.jobs.max_request.gpu.cpu >= 1 && floor(var.infrastructure.jobs.max_request.gpu.cpu) == var.infrastructure.jobs.max_request.gpu.cpu, false),
        can(regex("^[0-9]+(\\.[0-9]+)?([KMGTPE]i?)?$", coalesce(var.infrastructure.jobs.max_request.gpu.memory, "x"))),
      ])
    )
    error_message = "infrastructure.jobs.max_request.gpu: set vram, cpu (a whole number of cores, at least 1) and memory of one GPU node together, or set {} for no GPU jobs."
  }
  validation {
    condition = alltrue([
      for n in [
        var.infrastructure.jobs.cluster_queues.ui.name,
        var.infrastructure.jobs.cluster_queues.ui.priority_class,
        var.infrastructure.jobs.cluster_queues.batch.name,
        var.infrastructure.jobs.cluster_queues.batch.priority_classes.low,
        var.infrastructure.jobs.cluster_queues.batch.priority_classes.normal,
        var.infrastructure.jobs.cluster_queues.batch.priority_classes.high,
      ] : length(n) > 0
    ])
    error_message = "infrastructure.jobs.cluster_queues: each name of a ClusterQueue and of a WorkloadPriorityClass must not be empty."
  }

  # ---------------------------------------------------------------------------
  # ServiceAccounts: the names come from the infrastructure
  # ---------------------------------------------------------------------------
  validation {
    condition     = try(length(var.infrastructure.jobs.service_account.name), 0) > 0 && try(length(var.infrastructure.backend.service_account.name), 0) > 0
    error_message = "infrastructure.jobs.service_account.name and infrastructure.backend.service_account.name are required: the names that the infrastructure binds to its cloud identity."
  }
  # platforma-tf-services-cluster has the same check of the tolerations. This
  # module accepts input that is written by hand too, so it checks again.
  validation {
    condition = alltrue([
      for t in(var.infrastructure.backend.tolerations == null ? [] : var.infrastructure.backend.tolerations) : alltrue([
        t.operator == null ? true : contains(["Equal", "Exists"], t.operator),
        t.effect == null ? true : contains(["NoSchedule", "PreferNoSchedule", "NoExecute"], t.effect),
      ])
    ])
    error_message = "infrastructure.backend.tolerations: operator must be Equal or Exists, and effect must be NoSchedule, PreferNoSchedule or NoExecute."
  }
  validation {
    condition     = var.infrastructure.backend.allocatable == null || try(var.infrastructure.backend.allocatable.cpu > 0 && var.infrastructure.backend.allocatable.memory_gib > 0, false)
    error_message = "infrastructure.backend.allocatable: cpu and memory_gib must be more than 0."
  }

  # ---------------------------------------------------------------------------
  # Primary storage
  # ---------------------------------------------------------------------------
  validation {
    condition     = (var.infrastructure.primary_storage.s3 == null) != (var.infrastructure.primary_storage.gcs == null)
    error_message = "infrastructure.primary_storage: set exactly one of s3 and gcs."
  }
  validation {
    condition = (
      length(try(var.infrastructure.primary_storage.s3.bucket, "")) > 0 ||
      length(try(var.infrastructure.primary_storage.gcs.bucket, "")) > 0
    )
    error_message = "infrastructure.primary_storage.<s3|gcs>.bucket is required."
  }

  # ---------------------------------------------------------------------------
  # Network: the entry points and the hosts that DNS and TLS cover
  # ---------------------------------------------------------------------------
  # platforma-tf-services-cluster has the same checks of the network. This
  # module accepts input that is written by hand too, so it checks again.
  # The two modules use the same expressions. try(..., []) is necessary only
  # in platforma-tf-services-cluster, where the network can be null. Here the
  # network has default values, so try() does not change the result.
  validation {
    condition = alltrue([
      for h in concat(try(var.infrastructure.network.hosts, []), [for ep in try(var.infrastructure.network.entry_points, []) : ep.host]) :
      can(regex("^(\\*\\.)?([a-z0-9]([-a-z0-9]*[a-z0-9])?\\.)*[a-z0-9]([-a-z0-9]*[a-z0-9])?$", lower(h)))
    ])
    error_message = "infrastructure.network: each host (in hosts and in entry_points) must be a DNS name, for example platforma.example.com. Only the first label can be '*'."
  }
  validation {
    condition = length(distinct([
      for ep in try(var.infrastructure.network.entry_points, []) : lower(ep.host)
    ])) == length(try(var.infrastructure.network.entry_points, []))
    error_message = "infrastructure.network.entry_points: each host must be in the list one time only."
  }
  validation {
    condition = alltrue([
      for ep in try(var.infrastructure.network.entry_points, []) : (ep.gateway == null) != (ep.ingress == null)
    ])
    error_message = "infrastructure.network.entry_points: each entry point must set exactly one of gateway and ingress."
  }
  validation {
    condition = alltrue([
      for ep in try(var.infrastructure.network.entry_points, []) :
      ep.gateway == null ? true : contains(["aws-load-balancer-controller", "gke-gateway", "azure-agc", "generic"], coalesce(ep.gateway.implementation, "-"))
    ])
    error_message = "infrastructure.network.entry_points[].gateway.implementation is required: aws-load-balancer-controller, gke-gateway, azure-agc or generic."
  }
  validation {
    condition = alltrue([
      for ep in try(var.infrastructure.network.entry_points, []) :
      ep.gateway == null ? true : length(ep.gateway.name) > 0
    ])
    error_message = "infrastructure.network.entry_points[].gateway.name must not be empty."
  }
  validation {
    condition = alltrue([
      for ep in try(var.infrastructure.network.entry_points, []) :
      ep.ingress == null ? true : try(length(ep.ingress.class_name), 0) > 0
    ])
    error_message = "infrastructure.network.entry_points[].ingress.class_name is required: the IngressClass."
  }
  # A host of an entry point is covered when hosts has it, or has the wildcard
  # of its parent domain. "*.example.com" covers "a.example.com". It does not
  # cover "example.com" or "a.b.example.com". TLS certificates use the same
  # rule.
  validation {
    condition = length([
      for ep in try(var.infrastructure.network.entry_points, []) : ep.host
      if !contains([for h in try(var.infrastructure.network.hosts, []) : lower(h)], lower(ep.host)) &&
      !contains([for h in try(var.infrastructure.network.hosts, []) : lower(h)], replace(lower(ep.host), "/^[^.*]+\\./", "*."))
    ]) == 0
    error_message = "infrastructure.network.entry_points: DNS and TLS must work for the host of each entry point. network.hosts must have the host, or the wildcard '*.<parent domain>' of the host ('*' matches exactly one label)."
  }

  # ---------------------------------------------------------------------------
  # Volumes
  # ---------------------------------------------------------------------------
  validation {
    condition = alltrue([
      for v in [
        var.infrastructure.volumes.database.storage_class,
        var.infrastructure.volumes.logs.storage_class,
        var.infrastructure.volumes.workspace.storage_class,
      ] : length(v) > 0
    ])
    error_message = "infrastructure.volumes.<database|logs|workspace>.storage_class must not be empty."
  }
  validation {
    condition     = !var.infrastructure.volumes.scratch.enabled || (length(var.infrastructure.volumes.scratch.storage_class) > 0 && length(var.infrastructure.volumes.scratch.max_size) > 0)
    error_message = "infrastructure.volumes.scratch: storage_class and max_size are required with enabled = true."
  }
}

variable "backend_service" {
  type = object({
    # Terraform only. The name of the Helm release of the backend. The chart names the objects of
    # the instance after it: the Service, the volume claims (<name>-database, <name>-logs, and
    # <name>-workspace when the chart creates it) and the LocalQueues (<name>-ui-tasks,
    # <name>-batch-tasks). Set a different name for each instance when one namespace holds
    # several instances.
    release_name = optional(string, "platforma")
    # Terraform only. The source of the chart platforma-backend: an OCI or HTTP(S) repository (the
    # default, or a mirror), or a local directory that holds the chart directory
    # platforma-backend (for example helm/charts of a checkout, for an install with no internet
    # access). null gives the default. The module pins the chart version. A mirror and a local
    # directory must hold the same version.
    chart_repository = optional(string, "oci://ghcr.io/milaboratory/platforma-install")

    debug = optional(bool, false)

    jobs = optional(object({
      image_pull_max_retries = optional(number, 2)
      image = optional(object({
        pull_secrets = optional(list(object({ name = string })), [])
      }), {})
      pod_annotations = optional(map(string), {})
      # max_attempts: the number of runs of one job, the first run included.
      # warmup_timeout: after Kueue admits a job, all its pods must be ready
      # in this time. Else the job fails.
      # gpu_timeout: a GPU job fails when its pod is not on a GPU node in this
      # time. Then the workflow can run the CPU variant of the job. "0" sets
      # this limit off.
      # default_time_limit: a job whose block sets no time limit of its own is
      # stopped when its software ran this long, and fails as TimeIsUp. A
      # block's own limit always wins. "0" sets this limit off.
      # The time limits are Go durations, for example "30m". gpu_timeout must
      # be lower than warmup_timeout. The chart checks this rule.
      scheduling = optional(object({
        max_attempts       = optional(number, 3)
        warmup_timeout     = optional(string, "30m")
        gpu_timeout        = optional(string, "10m")
        default_time_limit = optional(string, "30h")
      }), {})
      # The Secret with the values that a job can ask for, for example the
      # license key MI_LICENSE. A job pod gets only the keys that it asks
      # for. "" means: the license Secret.
      secrets = optional(object({
        name = optional(string, "")
      }), {})
    }), {})

    network = optional(object({
      service = optional(object({
        annotations = optional(map(string), {})
        # null: the chart selects the protocol. It sets kubernetes.io/h2c
        # when an entry point is a Gateway and TLS is off. Else it sets none.
        app_protocol = optional(string)
      }), {})
      tls = optional(object({
        enabled = optional(bool, false)
        secret = optional(object({
          name = optional(string, "platforma-backend-tls")
        }), {})
      }), {})
    }), {})

    secrets = optional(object({
      license = optional(object({
        name = optional(string, "platforma-license")
        key  = optional(string, "MI_LICENSE")
      }), {})
      master_secret = optional(object({
        name = optional(string, "platforma-master-secret")
        key  = optional(string, "master-secret")
      }), {})
    }), {})

    volumes = optional(object({
      database = optional(object({
        size = optional(string, "50Gi")
      }), {})
      logs = optional(object({
        enabled = optional(bool, true)
        size    = optional(string, "30Gi")
      }), {})
      workspace = optional(object({
        size           = optional(string, "1Ti")
        existing_claim = optional(string, "")
        sub_path       = optional(string, "")
      }), {})
    }), {})

    # Each library has an id and exactly one of s3, gcs and pvc.
    data_libraries = optional(list(object({
      id   = string
      name = optional(string, "")
      s3 = optional(object({
        bucket                = string
        region                = optional(string, "")
        prefix                = optional(string, "")
        endpoint              = optional(string, "")
        external_endpoint     = optional(string, "")
        data_integrity_checks = optional(bool, true)
        # Not set: the backend uses its cloud identity, not a Secret.
        secret = optional(object({
          access_key = object({ name = string, key = string })
          secret_key = object({ name = string, key = string })
        }))
      }))
      gcs = optional(object({
        bucket          = string
        prefix          = optional(string, "")
        project_id      = optional(string, "")
        service_account = optional(string, "")
      }))
      pvc = optional(object({
        existing_claim = string
        sub_path       = optional(string, "")
      }))
    })), [])

    backend = optional(object({
      image = optional(object({
        # null: the cache of the backend image from the infrastructure, else
        # the default image (local.backend_image_repository, chart-values.tf).
        repository   = optional(string)
        tag          = optional(string, "")
        pull_policy  = optional(string, "IfNotPresent")
        pull_secrets = optional(list(object({ name = string })), [])
      }), {})
      pod_annotations = optional(map(string), {})
      pod_labels      = optional(map(string), {})
      # affinity and resources are Kubernetes objects. They use the
      # Kubernetes field names and go to the chart.
      affinity = optional(any, {})
      # No default here: backend.tf must know if the administrator set the value. Not set:
      # requests = limits = infrastructure.backend.allocatable, or 8 CPU and 32Gi without it.
      # Only requests or only limits: the other one gets the same value.
      resources = optional(object({
        requests = optional(map(string))
        limits   = optional(map(string))
      }))
    }), {})

    auth = optional(object({
      # Who can get the list of users: "users" (all users), "admins" (only
      # administrators) or "nobody". Use "admins" on instances with many tenants.
      show_user_list_to = optional(string, "users")
      single_user = optional(object({
        enabled = optional(bool, false)
        token = optional(object({
          name = optional(string, "platforma-single-user-token")
          key  = optional(string, "token")
        }), {})
      }), {})
      # Each provider has a unique name and exactly one of sso, ldap and
      # htpasswd.
      providers = optional(list(object({
        name        = string
        title       = optional(string)
        description = optional(string)
        sso = optional(object({
          issuer               = string
          client_id            = string
          client_secret        = optional(object({ name = string, key = optional(string, "client-secret") }))
          scopes               = optional(string)
          user_id_claim        = optional(string)
          redirect_ports       = optional(list(number))
          resource             = optional(string)
          prompt               = optional(string)
          access_type          = optional(string)
          subject_token_source = optional(string)
          jwt_algorithms       = optional(list(string))
        }))
        google = optional(object({
          group_fetch = optional(bool)
          api_timeout = optional(string)
          api_retries = optional(number)
        }))
        ldap = optional(object({
          url           = string
          user_dn       = optional(string)
          bind_dn       = optional(string)
          bind_password = optional(object({ name = string, key = optional(string, "bind-password") }))
          base_dn       = optional(string)
          user_filter   = optional(string)
          search_rules  = optional(list(string))
          group_base_dn = optional(string)
          start_tls     = optional(bool)
          insecure_tls  = optional(bool)
          trusted_ca    = optional(object({ name = string, key = optional(string, "ca.crt") }))
          client_cert = optional(object({
            cert = object({ name = string, key = optional(string, "tls.crt") })
            key  = object({ name = string, key = optional(string, "tls.key") })
          }))
        }))
        htpasswd = optional(object({
          secret = object({ name = string, key = optional(string, "htpasswd") })
        }))
        map = optional(object({
          login        = optional(string)
          email        = optional(string)
          display_name = optional(string)
          full_name    = optional(string)
          groups       = optional(string)
        }))
        # Each item is <custom field> = <claim>. The keys are the names in
        # auth.extension_fields.
        map_fields             = optional(map(string))
        look_up_attr           = optional(string)
        trust_unverified_email = optional(bool)
        create_users           = optional(bool)
        admin_users            = optional(list(string))
        roles = optional(object({
          groups        = optional(list(string))
          group_regexps = optional(list(string))
          attr_regexps  = optional(list(string))
        }))
      })), [])
      extension_fields = optional(list(string), [])
    }), {})

    extra_args = optional(list(string), [])

    env = optional(object({
      variables = optional(map(string), {})
      secret_variables = optional(list(object({
        name   = string
        secret = object({ name = string, key = string })
      })), [])
      config_map_variables = optional(list(object({
        name       = string
        config_map = object({ name = string, key = string })
      })), [])
    }), {})

    logging = optional(object({
      rotation = optional(object({
        size  = optional(string, "1Gi")
        count = optional(number, 10)
      }), {})
      tree_changelog = optional(object({
        enabled     = optional(bool, true)
        max_size    = optional(string, "1Gi")
        max_backups = optional(number, 200)
      }), {})
    }), {})

    cleanup = optional(object({
      app_wrappers = optional(object({
        enabled  = optional(bool, true)
        schedule = optional(string, "0 3 * * *")
        max_age  = optional(string, "120h")
        # The CronJob needs an image with kubectl and jq. The default comes from
        # quay.io/milaboratories/pl-containers, through the registry address
        # containers.pl-open.science.
        image = optional(object({
          repository   = optional(string, "containers.pl-open.science/milaboratories/pl-containers")
          tag          = optional(string, "alpine.k8s.1.35.10")
          pull_policy  = optional(string, "IfNotPresent")
          pull_secrets = optional(list(object({ name = string })), [])
        }), {})
      }), {})
    }), {})
  })
  default  = {}
  nullable = false

  # ---------------------------------------------------------------------------
  # Release
  # ---------------------------------------------------------------------------
  # The longest object name is the CronJob <name>-cleanup-appwrappers, and a CronJob name has at
  # most 52 characters. Thus the release name has at most 32 characters.
  validation {
    condition     = length(var.backend_service.release_name) <= 32 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.backend_service.release_name))
    error_message = "backend_service.release_name must have lowercase letters, digits and '-' only, start and end with a letter or a digit, and have at most 32 characters."
  }
  validation {
    condition     = length(trimspace(var.backend_service.chart_repository)) > 0
    error_message = "backend_service.chart_repository must not be empty."
  }

  # ---------------------------------------------------------------------------
  # Jobs
  # ---------------------------------------------------------------------------
  validation {
    condition     = var.backend_service.jobs.scheduling.max_attempts >= 1 && floor(var.backend_service.jobs.scheduling.max_attempts) == var.backend_service.jobs.scheduling.max_attempts
    error_message = "backend_service.jobs.scheduling.max_attempts must be a whole number, 1 or more."
  }
  validation {
    condition     = var.backend_service.jobs.scheduling.default_time_limit == "0" || can(regex("^([0-9]+(\\.[0-9]+)?(ns|us|µs|μs|ms|s|m|h))+$", var.backend_service.jobs.scheduling.default_time_limit))
    error_message = "backend_service.jobs.scheduling.default_time_limit must be a Go duration such as \"30h\" or \"90m\", or \"0\" for no default time limit."
  }

  # ---------------------------------------------------------------------------
  # Sign-in
  # ---------------------------------------------------------------------------
  validation {
    condition     = contains(["users", "admins", "nobody"], var.backend_service.auth.show_user_list_to)
    error_message = "backend_service.auth.show_user_list_to must be \"users\", \"admins\" or \"nobody\"."
  }
  validation {
    condition     = var.backend_service.auth.single_user.enabled != (length(var.backend_service.auth.providers) > 0)
    error_message = "backend_service.auth: set exactly one sign-in mode: single_user.enabled = true, or a non-empty providers list."
  }
  validation {
    condition = alltrue([
      for p in var.backend_service.auth.providers :
      length(p.name) <= 40 && can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", p.name))
    ])
    error_message = "backend_service.auth.providers[].name must be a lowercase RFC 1123 name (a-z, 0-9, '-') of at most 40 characters."
  }
  validation {
    condition     = length(distinct([for p in var.backend_service.auth.providers : p.name])) == length(var.backend_service.auth.providers)
    error_message = "backend_service.auth.providers: each name must be in the list one time only."
  }
  validation {
    condition = alltrue([
      for p in var.backend_service.auth.providers :
      length([for t in [p.sso, p.ldap, p.htpasswd] : t if t != null]) == 1
    ])
    error_message = "backend_service.auth.providers: each provider must set exactly one of sso, ldap and htpasswd."
  }

  # ---------------------------------------------------------------------------
  # References to the Secrets. The types accept only {name, key}. Thus a
  # secret value in the input stops the plan. These checks refuse empty names.
  # ---------------------------------------------------------------------------
  validation {
    condition = alltrue([
      for r in concat(
        [var.backend_service.secrets.license, var.backend_service.secrets.master_secret],
        var.backend_service.auth.single_user.enabled ? [var.backend_service.auth.single_user.token] : [],
        [for p in var.backend_service.auth.providers : p.htpasswd.secret if p.htpasswd != null],
        [for v in var.backend_service.env.secret_variables : v.secret],
      ) : length(r.name) > 0 && length(r.key) > 0
    ])
    error_message = "backend_service: each Secret reference {name, key} must have a name and a key: secrets.license, secrets.master_secret, auth.single_user.token (single-user mode), auth.providers[].htpasswd.secret and env.secret_variables[].secret."
  }
  validation {
    condition     = !var.backend_service.network.tls.enabled || length(var.backend_service.network.tls.secret.name) > 0
    error_message = "backend_service.network.tls.secret.name is required with network.tls.enabled = true: a Secret of type kubernetes.io/tls."
  }

  # ---------------------------------------------------------------------------
  # Data libraries
  # ---------------------------------------------------------------------------
  validation {
    condition = alltrue([
      for l in var.backend_service.data_libraries :
      can(regex("^[A-Za-z0-9]([A-Za-z0-9_-]*[A-Za-z0-9])?$", l.id)) && length([for t in [l.s3, l.gcs, l.pvc] : t if t != null]) == 1
    ])
    error_message = "backend_service.data_libraries: each library needs an id (letters, digits, '-' and '_') and exactly one of s3, gcs and pvc."
  }
  validation {
    condition     = length(distinct([for l in var.backend_service.data_libraries : l.id])) == length(var.backend_service.data_libraries)
    error_message = "backend_service.data_libraries: each id must be in the list one time only."
  }

  # ---------------------------------------------------------------------------
  # Images and the backend pod
  # ---------------------------------------------------------------------------
  # platforma-tf-services-cluster checks the pull policy of its images in the
  # same way.
  validation {
    condition = alltrue([
      for p in [var.backend_service.backend.image.pull_policy, var.backend_service.cleanup.app_wrappers.image.pull_policy] :
      contains(["Always", "IfNotPresent", "Never"], p)
    ])
    error_message = "backend_service.<backend|cleanup.app_wrappers>.image.pull_policy must be Always, IfNotPresent or Never."
  }
  validation {
    condition     = length(setintersection(keys(var.backend_service.backend.pod_labels), ["app.kubernetes.io/name", "app.kubernetes.io/instance"])) == 0
    error_message = "backend_service.backend.pod_labels must not set app.kubernetes.io/name or app.kubernetes.io/instance: the selector of the Deployment uses them."
  }
}
