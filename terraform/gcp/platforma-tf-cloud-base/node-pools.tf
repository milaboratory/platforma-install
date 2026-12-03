# =============================================================================
# Node pools
# =============================================================================
# One GKE node pool for each node group. The node groups come from the input
# node_pools:
#   - system: the components of the cluster. No label and no taint.
#   - backend: the backend pod. Label and taint platforma.bio/pool=backend.
#   - ui, batch, gpu: the job pools. Each job pool is a list of node groups.
# This file makes one list of all node groups, finds the zones of each group,
# and creates the node pools. allocatable.tf computes what one job can use on
# one node of each group.
#
# The GKE cluster autoscaler scales each node pool between min_size and
# max_size (in all its zones). A node pool with min_size = 0 scales from zero.
# When several node pools can hold the waiting pods, the autoscaler adds a node
# of the cheapest one.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Node labels and taints
  # ---------------------------------------------------------------------------
  # Each node of the backend pool and of the job pools has the label and the
  # taint platforma.bio/pool=<pool>. Only pods that tolerate the taint run on
  # these nodes.
  pool_label_key = "platforma.bio/pool"

  # Each node of a job pool has the label platforma.bio/node-group=<name>.
  # <name> is the name of its node group: node_groups[].name in cluster_config,
  # and the name of its GKE node pool.
  node_group_label_key = "platforma.bio/node-group"

  # Each GPU node has the label platforma.bio/gpu-memory-gib=<memory of one GPU
  # in GiB>. Jobs select GPU nodes with enough GPU memory by this label.
  gpu_vram_label_key = "platforma.bio/gpu-memory-gib"

  # The job pools. ui and batch are required. gpu is optional.
  job_pool_names = ["ui", "batch", "gpu"]

  # ---------------------------------------------------------------------------
  # Machine series
  # ---------------------------------------------------------------------------
  # The machine series is the first part of a machine type, for example "n4"
  # of "n4-standard-4". Source of the disk lists:
  # https://cloud.google.com/compute/docs/disks/hyperdisks
  # - hyperdisk_only_series: series that support only Hyperdisk, no Persistent
  #   Disk. Their boot disk must be hyperdisk-balanced.
  # - hyperdisk_series: series that support Hyperdisk Balanced.
  # - pd_series: series that support Persistent Disk (pd-ssd, pd-balanced).
  # - arm_series: Arm series. The job nodes must be amd64 (checks.tf).
  hyperdisk_only_series = ["n4", "n4a", "n4d", "c4", "c4a", "c4d", "x4", "m4", "h4d", "a4", "a4x", "g4"]
  hyperdisk_series      = concat(local.hyperdisk_only_series, ["c3", "c3d", "h3", "m1", "m2", "m3", "z3", "a3"])
  pd_series             = ["e2", "n1", "n2", "n2d", "c2", "c2d", "c3", "c3d", "t2d", "t2a", "m1", "m2", "m3", "a2", "a3", "g2", "z3", "h3"]
  arm_series            = ["t2a", "c4a", "n4a", "a4x"]

  # ---------------------------------------------------------------------------
  # Node groups
  # ---------------------------------------------------------------------------
  # The zones that the job node groups can use: job_zones, or all zones of the
  # region that are up.
  job_zones = length(var.job_zones) > 0 ? var.job_zones : sort(data.google_compute_zones.region.names)

  # All node groups in one list, all with the same attributes. One GKE node
  # pool for each group. system and backend are in var.zone. A job node group
  # is in its own zones, or in job_zones.
  group_list = concat(
    [{
      name               = "system"
      pool               = "system"
      machine_type       = module.inputs.node_pools.system.machine_type
      min_size           = module.inputs.node_pools.system.min_size
      max_size           = module.inputs.node_pools.system.max_size
      spot               = module.inputs.node_pools.system.spot
      boot_disk_type     = module.inputs.node_pools.system.boot_disk_type
      boot_disk_size_gib = module.inputs.node_pools.system.boot_disk_size_gib
      allocatable        = null
      gpu                = null
      wanted_zones       = [var.zone]
    }],
    [{
      name               = "backend"
      pool               = "backend"
      machine_type       = module.inputs.node_pools.backend.machine_type
      min_size           = module.inputs.node_pools.backend.min_size
      max_size           = module.inputs.node_pools.backend.max_size
      spot               = false
      boot_disk_type     = module.inputs.node_pools.backend.boot_disk_type
      boot_disk_size_gib = module.inputs.node_pools.backend.boot_disk_size_gib
      allocatable        = module.inputs.node_pools.backend.allocatable
      gpu                = null
      wanted_zones       = [var.zone]
    }],
    flatten([
      for p in local.job_pool_names : [
        for g in module.inputs.node_pools[p].node_groups : {
          name               = g.name
          pool               = p
          machine_type       = g.machine_type
          min_size           = g.min_size
          max_size           = g.max_size
          spot               = false
          boot_disk_type     = g.boot_disk_type
          boot_disk_size_gib = g.boot_disk_size_gib
          allocatable        = g.allocatable
          gpu                = try(g.gpu, null)
          wanted_zones       = g.zones != null ? g.zones : local.job_zones
        }
      ]
    ]),
  )

  # The pools that have node groups. gpu is optional.
  pool_names = distinct([for g in local.group_list : g.pool])

  # The taint of each pool, in the form of the GKE API. The system pool has no
  # taint.
  pool_taints = {
    for p in local.pool_names : p => p == "system" ? [] : [
      { key = local.pool_label_key, value = p, effect = "NO_SCHEDULE" }
    ]
  }

  # The machine series of each node group.
  group_series = { for g in local.group_list : g.name => split("-", g.machine_type)[0] }

  # The node groups by name, with their series, boot disk type, node labels
  # and taints. A null boot_disk_type selects hyperdisk-balanced for a series
  # that supports only Hyperdisk, else pd-balanced.
  node_groups = {
    for g in local.group_list : g.name => merge(g, {
      series = local.group_series[g.name]
      boot_disk_type = g.boot_disk_type != null ? g.boot_disk_type : (
        contains(local.hyperdisk_only_series, local.group_series[g.name]) ? "hyperdisk-balanced" : "pd-balanced"
      )
      labels = g.pool == "system" ? {} : merge(
        { (local.pool_label_key) = g.pool },
        contains(local.job_pool_names, g.pool) ? { (local.node_group_label_key) = g.name } : {},
        g.gpu != null ? { (local.gpu_vram_label_key) = tostring(g.gpu.gpu_memory_gib) } : {}
      )
      taints = local.pool_taints[g.pool]
    })
  }

  # ---------------------------------------------------------------------------
  # Zones of the node groups
  # ---------------------------------------------------------------------------
  # The zones of the region that are up. A wanted zone that is not in this
  # list stops the plan (checks.tf).
  region_zones = data.google_compute_zones.region.names

  # One lookup for each node group and each of its wanted zones in the region:
  # is the machine type of the group in the zone? The key is "<group>|<zone>".
  machine_checks = {
    for c in flatten([
      for n, g in local.node_groups : [
        for z in g.wanted_zones : {
          key          = "${n}|${z}"
          group        = n
          zone         = z
          machine_type = g.machine_type
        } if contains(local.region_zones, z)
      ]
    ]) : c.key => c
  }

  # The lookups that found the machine type, by the same key. The value is the
  # machine type data: its CPU count and its memory.
  machine_found = {
    for k, d in data.google_compute_machine_types.group : k => d.machine_types[0]
    if length(d.machine_types) == 1
  }

  # The zones of each node group: the wanted zones where its machine type
  # exists. The order of wanted_zones stays.
  group_zones = {
    for n, g in local.node_groups : n => [
      for z in g.wanted_zones : z if contains(keys(local.machine_found), "${n}|${z}")
    ]
  }

  # ---------------------------------------------------------------------------
  # Selectors and tolerations for the hand-off
  # ---------------------------------------------------------------------------
  # The Kubernetes API names the taint effects in another form than the GKE
  # API.
  kubernetes_taint_effect = {
    NO_SCHEDULE        = "NoSchedule"
    PREFER_NO_SCHEDULE = "PreferNoSchedule"
    NO_EXECUTE         = "NoExecute"
  }

  # GKE puts this taint on each GPU node.
  gpu_node_toleration = { key = "nvidia.com/gpu", operator = "Equal", value = "present", effect = "NoSchedule" }

  # The node selector and the tolerations of each pool, in the Kubernetes form
  # (platforma_infrastructure.node_pools). The tolerations match the taints of
  # the pool.
  pool_selectors = {
    for p in local.pool_names : p => {
      node_selector = p == "system" ? {} : { (local.pool_label_key) = p }
      tolerations = concat(
        [for t in local.pool_taints[p] : {
          key      = t.key
          operator = "Equal"
          value    = t.value
          effect   = local.kubernetes_taint_effect[t.effect]
        }],
        p == "gpu" ? [local.gpu_node_toleration] : []
      )
    }
  }
}

# The zones of the region that are up.
data "google_compute_zones" "region" {
  project = var.project_id
  region  = var.region
  status  = "UP"
}

# The machine type of each node group in each of its wanted zones. The list is
# empty when the zone does not have the machine type.
data "google_compute_machine_types" "group" {
  for_each = local.machine_checks

  project = var.project_id
  zone    = each.value.zone
  filter  = "name = \"${each.value.machine_type}\""
}

# =============================================================================
# The node pools
# =============================================================================

resource "google_container_node_pool" "this" {
  for_each = local.node_groups

  project  = var.project_id
  name     = each.key
  cluster  = google_container_cluster.this.id
  location = var.zone

  # A job node group can be in more zones than the zone of the cluster. When
  # one zone has no free machines, the autoscaler adds the node in another zone
  # (location_policy ANY).
  node_locations = local.group_zones[each.key]

  initial_node_count = each.value.min_size

  # The nodes get the version of the control plane at create.
  # lifecycle.ignore_changes keeps a later plan from an upgrade of the nodes.
  version = google_container_cluster.this.master_version

  autoscaling {
    total_min_node_count = each.value.min_size
    total_max_node_count = each.value.max_size
    location_policy      = "ANY"
  }

  # The cloud does not upgrade the nodes on its own: a node upgrade drains the
  # node, and a job fails at its first disruption. Automatic repair stays on.
  # In a release channel GKE needs auto_upgrade = true: there the maintenance
  # exclusion of the cluster stops the node upgrades
  # (kubernetes.block_node_upgrades, cluster.tf).
  management {
    auto_repair  = true
    auto_upgrade = local.in_channel
  }

  # A node upgrade adds one new node before it drains an old one. During an
  # upgrade GKE waits at most 1 hour for a pod with safe-to-evict=false. So the
  # administrator upgrades the nodes in a planned window, when no job runs.
  upgrade_settings {
    strategy        = "SURGE"
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type    = each.value.machine_type
    image_type      = "COS_CONTAINERD"
    disk_type       = each.value.boot_disk_type
    disk_size_gb    = each.value.boot_disk_size_gib
    spot            = each.value.spot
    service_account = local.node_service_account
    oauth_scopes    = local.node_oauth_scopes
    tags            = [local.node_tag]
    # The labels of the node VMs. GKE also puts the labels of the cluster on
    # them. A node pool label wins over a cluster label with the same key.
    resource_labels = local.node_pool_labels[each.value.pool]
    labels          = each.value.labels

    dynamic "taint" {
      for_each = each.value.taints
      content {
        key    = taint.value.key
        value  = taint.value.value
        effect = taint.value.effect
      }
    }

    # The GKE metadata server gives the pods their Workload Identity.
    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }

    # GPU: GKE installs the NVIDIA driver and the device plugin, puts the taint
    # nvidia.com/gpu=present:NoSchedule on the nodes, and counts a node as
    # ready only when it advertises nvidia.com/gpu.
    dynamic "guest_accelerator" {
      for_each = each.value.gpu != null ? [each.value.gpu] : []
      content {
        type  = guest_accelerator.value.type
        count = guest_accelerator.value.gpus_per_node
        gpu_driver_installation_config {
          gpu_driver_version = "LATEST"
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [initial_node_count, version]
  }
}
