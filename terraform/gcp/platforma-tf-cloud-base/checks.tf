# =============================================================================
# Plan-time checks across inputs
# =============================================================================
# A check of one input, or of inputs that the module reads as they are, is a
# validation of the variable (variables.tf, inputs/variables.tf). The checks in
# this file need a value that the module computes, a value that it reads from
# Google Cloud, or the typed inputs together with a variable of the root. A precondition that fails stops the
# plan with its message. The GKE cluster also depends on terraform_data.checks.
# =============================================================================

locals {
  # The smallest allocatable of the backend node: the backend pod needs it.
  # platforma-tf-services gives the pod the allocatable of the backend node.
  backend_min_cpu        = 7
  backend_min_memory_gib = 24

  # The version check: the major and the minor number of the version of a new
  # cluster (cluster.tf) and of kubernetes.min_version, for example [1, 36].
  # null when a version cannot be read.
  cluster_version_parts = try([for s in slice(split(".", local.kubernetes_version), 0, 2) : tonumber(s)], null)
  min_version_parts     = try([for s in slice(split(".", module.inputs.kubernetes.min_version), 0, 2) : tonumber(s)], null)

  # true when the version of a new cluster is min_version or later.
  cluster_version_supported = try(
    local.cluster_version_parts[0] > local.min_version_parts[0] || (
      local.cluster_version_parts[0] == local.min_version_parts[0] &&
      local.cluster_version_parts[1] >= local.min_version_parts[1]
    ),
    false
  )
}

resource "terraform_data" "checks" {
  lifecycle {
    # ---------------------------------------------------------------------------
    # Node pools
    # ---------------------------------------------------------------------------

    precondition {
      condition     = alltrue([for n, g in local.node_groups : alltrue([for z in g.wanted_zones : contains(local.region_zones, z)])])
      error_message = "job_zones or node_pools: these zones are not zones of the region ${var.region} that are up: ${join(", ", distinct(flatten([for n, g in local.node_groups : [for z in g.wanted_zones : z if !contains(local.region_zones, z)]])))}. Zones of the region: ${join(", ", sort(local.region_zones))}."
    }

    precondition {
      condition     = alltrue([for n, z in local.group_zones : length(z) > 0])
      error_message = "node_pools: these node groups have a machine type that is in none of their zones (system and backend: zone; job node groups: their zones or job_zones): ${join(", ", [for n, z in local.group_zones : "${n} (${local.node_groups[n].machine_type})" if length(z) == 0])}."
    }

    precondition {
      condition     = local.allocatable["backend"].cpu >= local.backend_min_cpu && local.allocatable["backend"].memory_gib >= local.backend_min_memory_gib
      error_message = "The backend pool is too small: the backend pod needs ${local.backend_min_cpu} CPU and ${local.backend_min_memory_gib} GiB allocatable. Set a larger machine type, or node_pools.backend.allocatable when you know better."
    }

    # The jobs run amd64 images.
    precondition {
      condition     = !anytrue([for n, g in local.node_groups : contains(local.arm_series, g.series) if contains(local.job_pool_names, g.pool)])
      error_message = "The node groups of the ui, batch and gpu pools must use amd64 machine types."
    }

    # ---------------------------------------------------------------------------
    # Disks
    # ---------------------------------------------------------------------------

    # The backend pool mounts the database and the logs volumes.
    precondition {
      condition = alltrue([
        for d in [module.inputs.disks.database, module.inputs.disks.logs] :
        d.type == "hyperdisk-balanced" ? contains(local.hyperdisk_series, local.node_groups["backend"].series) : contains(local.pd_series, local.node_groups["backend"].series)
      ])
      error_message = "The machine series of the backend pool does not support the disk type of disks.database or disks.logs."
    }

    # The job pools mount the scratch volumes.
    precondition {
      condition = !module.inputs.disks.scratch.enabled || alltrue([
        for n, g in local.node_groups : (
          module.inputs.disks.scratch.type == "hyperdisk-balanced" ? contains(local.hyperdisk_series, g.series) : contains(local.pd_series, g.series)
        ) if contains(local.job_pool_names, g.pool)
      ])
      error_message = "The machine series of a job node group (ui, batch, gpu) does not support disks.scratch.type."
    }

    # ---------------------------------------------------------------------------
    # Entry point: hosts, TLS, DNS
    # ---------------------------------------------------------------------------

    precondition {
      condition     = module.inputs.tls.mode != "managed" || (length(var.hosts) > 0 && local.dns_enabled)
      error_message = "tls.mode = managed needs hosts and dns.managed_zone."
    }

    # The CA reads the DNS authorization records over public DNS.
    precondition {
      condition     = module.inputs.tls.mode != "managed" || !local.dns_enabled || try(data.google_dns_managed_zone.this[0].visibility, "public") == "public"
      error_message = "tls.mode = managed needs a public dns.managed_zone: the CA checks the DNS authorization records over public DNS. With a private zone, use tls.mode = existing."
    }

    # The Gateway has a listener for the hosts of Platforma only. A listener
    # without hostname takes all hosts. So it is accepted only in the test mode
    # tls.mode = none.
    precondition {
      condition     = length(var.hosts) > 0 || module.inputs.tls.mode == "none"
      error_message = "hosts must hold at least one host: the Gateway has one listener for each host. Only tls.mode = none (tests) accepts no hosts."
    }

    # ---------------------------------------------------------------------------
    # Kubernetes version
    # ---------------------------------------------------------------------------

    # The version of a new cluster must be min_version or later.
    precondition {
      condition     = local.cluster_version_supported
      error_message = "GKE offers no version for kubernetes.version_prefix, or the version is below kubernetes.min_version."
    }
  }
}

# -----------------------------------------------------------------------------
# Warning: no logs and metrics of the nodes
# -----------------------------------------------------------------------------
# A check block gives a warning at plan and at apply. It does not stop the
# apply. The module creates the node service account (node_service_account.email
# is null), but grant_project_roles = false: the account does not get
# roles/container.defaultNodeServiceAccount (identity.tf). The nodes and the
# jobs still run, but GKE writes no node logs to Cloud Logging and no node
# metrics to Cloud Monitoring. The e-mail of the created account is known at
# plan (the provider builds it from the account ID and the project).
check "node_service_account_role" {
  assert {
    condition     = module.inputs.node_service_account.email != null || module.inputs.node_service_account.grant_project_roles
    error_message = <<-EOT
      The node service account ${local.node_service_account} does not get the role roles/container.defaultNodeServiceAccount (node_service_account.grant_project_roles = false). Without it, the nodes write no logs to Cloud Logging and no metrics to Cloud Monitoring. A project admin must grant the role:
        gcloud projects add-iam-policy-binding ${var.project_id} --member="serviceAccount:${local.node_service_account}" --role="roles/container.defaultNodeServiceAccount"
    EOT
  }
}
