# =============================================================================
# From the nodes to the quotas and the job limits
# =============================================================================
# This file computes, for each job pool (ui, batch, gpu):
#   1. the nodes that exist now (only with autoscaling.enabled = false);
#   2. the node groups with their allocatable;
#   3. the capacity of the pool and its quota;
#   4. the largest job: the job limits that the backend gets;
#   5. the quotas and the job limits as Kubernetes quantities.
# The helpers of quantities.tf parse the quantities of the nodes (section 1).
# queues.tf writes the quotas into the ClusterQueues, and outputs.tf gives the
# job limits to the backend.
#
# Terms:
#   - allocatable: the CPU and the memory of a node that pods can use. It is the
#     size of the node minus what the system of the node keeps for itself.
#   - node group: a group of nodes of the same size in one pool
#     (cluster_config.node_pools.<pool>.node_groups). An autoscaler adds and
#     removes the nodes of a node group, up to max_size.
#   - quota: the amount of CPU, memory and GPUs that Kueue admits in a pool at
#     the same time (nominalQuota of the ClusterQueue, see queues.tf).
#   - quantity: the way Kubernetes writes an amount of CPU or memory, for
#     example "3920m" (3.92 CPU) or "16Gi" (see quantities.tf).
#   - counted node: a node that the module uses for the capacity. It is Ready
#     and schedulable, and its label names a node group of its pool.
# =============================================================================

# -----------------------------------------------------------------------------
# 1. The nodes that exist now
# -----------------------------------------------------------------------------
# With autoscaling.enabled = false, no autoscaler adds nodes. Each job pool has
# one of two modes (inputs/variables.tf refuses a mix):
#   - quota and the allocatable of each node group are set: the module uses
#     them and does not read the nodes of the pool;
#   - quota and allocatable are not set: the module reads the nodes of the pool
#     at plan, with the node_selector of the pool. The nodes that it reads give
#     the quota and the allocatable.
#
# The room of a node is what one job can use on it: the allocatable that the
# node reports, minus a margin for the DaemonSets (node_margin). The margin is
# simple and too large on purpose: it must hold the DaemonSets, the device
# plugin and the node agents of any cluster. For example, on GKE 1.36
# (n4-standard-2) the default DaemonSets request 0.48 CPU and 0.85 GiB. GPUs
# have no margin, because DaemonSets do not request GPUs.
#
# The module uses only the counted nodes (Ready, schedulable, with a known
# node group):
#   - the capacity of the pool is the sum of the room of its nodes;
#   - the allocatable of a node group is the smallest room of its nodes.
#
# The plan stops at a node that does not meet the rules of the module, and the
# error gives the name of the node. A node must have the label
# platforma.bio/node-group, and the label must name a node group of the pool.
# terraform_data.node_contract at the end of this section does the check.
#
# With autoscaling.enabled = true, the module does not read the nodes.
# -----------------------------------------------------------------------------

locals {
  # true for each job pool whose nodes the module reads.
  pools_read_from_nodes = {
    for pool, p in local.job_pools : pool => !local.autoscaling && p.quota == null
  }

  # The node_selector of each job pool as a Kubernetes label selector:
  # "key1=value1,key2=value2". An empty node_selector gives "".
  pool_label_selector = {
    for pool, p in local.job_pools : pool => join(",", [
      for k in sort(keys(p.node_selector)) : "${k}=${p.node_selector[k]}"
    ])
  }
}

data "kubernetes_resources" "pool_nodes" {
  for_each = {
    for pool, selector in local.pool_label_selector : pool => selector
    if local.pools_read_from_nodes[pool]
  }

  api_version = "v1"
  kind        = "Node"
  # An empty selector reads all nodes of the cluster.
  label_selector = each.value == "" ? null : each.value
}

locals {
  # Each node of a job pool has this label. Its value is the name of the node
  # group of the node.
  node_group_label = "platforma.bio/node-group"

  # The room for the DaemonSets on one node: a fixed part, and a part that grows
  # with the size of the node.
  node_margin = {
    cpu_fixed           = 0.7
    cpu_fraction        = 0.03
    memory_gib_fixed    = 1
    memory_gib_fraction = 0.05
  }

  # The names of the node groups of each job pool.
  group_names = {
    for pool, p in local.job_pools : pool => [for ng in p.node_groups : ng.name]
  }

  # Step 1: the nodes of each job pool, as the API gives them. The quantities
  # of CPU and memory are split into a number and a suffix (quantity_regex,
  # quantities.tf). A pool whose nodes the module does not read has no nodes.
  node_reports = {
    for pool in local.job_pool_names : pool => [
      for n in try(data.kubernetes_resources.pool_nodes[pool].objects, []) : {
        name   = n.metadata.name
        group  = try(n.metadata.labels[local.node_group_label], null)
        cpu    = regex(local.quantity_regex, n.status.allocatable.cpu)
        memory = regex(local.quantity_regex, n.status.allocatable.memory)
        gpus   = tonumber(try(n.status.allocatable["nvidia.com/gpu"], "0"))
        ready = !try(n.spec.unschedulable, false) && anytrue([
          for c in try(n.status.conditions, []) : c.type == "Ready" && c.status == "True"
        ])
      }
    ]
  }

  # Step 2: the nodes with CPU in cores and memory in GiB (quantity_factor,
  # quantities.tf). known_group is true when the label of the node names a node
  # group of the pool.
  pool_nodes = {
    for pool, nodes in local.node_reports : pool => [
      for n in nodes : {
        name        = n.name
        group       = n.group
        known_group = contains(local.group_names[pool], coalesce(n.group, "-"))
        cpu         = tonumber(n.cpu[0]) * local.quantity_factor[n.cpu[1]]
        memory_gib  = tonumber(n.memory[0]) * local.quantity_factor[n.memory[1]] / local.quantity_factor["Gi"]
        gpus        = n.gpus
        ready       = n.ready
      }
    ]
  }

  # Step 3: the room of each Ready and schedulable node with a known node
  # group: the allocatable that the node reports, minus the margin. CPU is
  # rounded down to millicores, memory to MiB.
  node_room = {
    for pool, nodes in local.pool_nodes : pool => [
      for n in nodes : {
        group      = n.group
        cpu        = max(0, floor((n.cpu * (1 - local.node_margin.cpu_fraction) - local.node_margin.cpu_fixed) * 1000) / 1000)
        memory_gib = max(0, floor((n.memory_gib * (1 - local.node_margin.memory_gib_fraction) - local.node_margin.memory_gib_fixed) * 1024) / 1024)
        gpus       = n.gpus
      }
      if n.ready && n.known_group
    ]
  }

  # The allocatable of each node group that the module reads: the smallest room
  # of its nodes. A node group without a counted node has no value.
  observed_allocatable = {
    for pool, rooms in local.node_room : pool => {
      for g in distinct([for r in rooms : r.group]) : g => {
        cpu        = min([for r in rooms : r.cpu if r.group == g]...)
        memory_gib = min([for r in rooms : r.memory_gib if r.group == g]...)
      }
    }
  }

  # The capacity of the nodes that exist now, for each job pool: the sum of the
  # room of the counted nodes. Zero for a pool whose nodes the module does not
  # read.
  capacity_now = {
    for pool, rooms in local.node_room : pool => {
      cpu        = sum(concat([0], [for r in rooms : r.cpu]))
      memory_gib = sum(concat([0], [for r in rooms : r.memory_gib]))
      gpus       = sum(concat([0], [for r in rooms : r.gpus]))
    }
  }

  # The checks of the nodes, as text for the error messages below.
  nodes_without_group = flatten([
    for pool, nodes in local.pool_nodes : [
      for n in nodes : "${n.name} (pool ${pool})" if n.group == null
    ]
  ])
  nodes_with_unknown_group = flatten([
    for pool, nodes in local.pool_nodes : [
      for n in nodes : "${n.name} (pool ${pool}, ${local.node_group_label}=${n.group})"
      if n.group != null && !n.known_group
    ]
  ])
  pools_without_nodes = [
    for pool, read in local.pools_read_from_nodes : pool if read && length(local.node_room[pool]) == 0
  ]
}

# -----------------------------------------------------------------------------
# Check of the nodes
# -----------------------------------------------------------------------------
# The plan stops at a node that does not meet the rules of the module, or at a
# pool without a counted node. A check block is not enough: its failed assert
# gives only a warning. A failed precondition of a resource stops the plan.
resource "terraform_data" "node_contract" {
  count = anytrue(values(local.pools_read_from_nodes)) ? 1 : 0

  lifecycle {
    precondition {
      condition     = length(local.nodes_without_group) == 0
      error_message = "autoscaling.enabled = false: these nodes of a job pool have no label ${local.node_group_label}, so the module cannot find their node group: ${join("; ", local.nodes_without_group)}. Add the label with the name of a node group of cluster_config.node_pools.<pool>.node_groups."
    }
    precondition {
      condition     = length(local.nodes_with_unknown_group) == 0
      error_message = "autoscaling.enabled = false: the label ${local.node_group_label} of these nodes names a node group that is not in cluster_config.node_pools.<pool>.node_groups: ${join("; ", local.nodes_with_unknown_group)}. Correct the label, or add the node group."
    }
    precondition {
      condition     = length(local.pools_without_nodes) == 0
      error_message = "autoscaling.enabled = false: these job pools have no Ready and schedulable node with a node group of node_groups, so their quota would be 0: ${join(", ", local.pools_without_nodes)}. Add the nodes, or correct node_selector."
    }
  }
}

locals {
  # ---------------------------------------------------------------------------
  # 2. The node groups with their allocatable
  # ---------------------------------------------------------------------------
  # The allocatable of a node group is the value of cluster_config, or else the
  # value that the module read from the nodes (section 1).
  node_groups_all = {
    for pool, p in local.job_pools : pool => [
      for ng in p.node_groups : merge(ng, {
        allocatable = ng.allocatable != null ? ng.allocatable : try(local.observed_allocatable[pool][ng.name], null)
      })
    ]
  }

  # The node groups that have an allocatable value. A node group without it (no
  # counted node and no value in cluster_config) is left out.
  node_groups = {
    for pool, groups in local.node_groups_all : pool => [for ng in groups : ng if ng.allocatable != null]
  }

  # ---------------------------------------------------------------------------
  # 3. Capacity and quota of each job pool
  # ---------------------------------------------------------------------------
  # The capacity when the autoscaler grows each node group to its max_size:
  # the sum of max_size x the resources of one node. Only the node groups of
  # the gpu pool have gpus_per_node.
  capacity_max = {
    for pool, groups in local.node_groups : pool => {
      cpu        = sum(concat([0], [for ng in groups : ng.max_size * ng.allocatable.cpu]))
      memory_gib = sum(concat([0], [for ng in groups : ng.max_size * ng.allocatable.memory_gib]))
      gpus       = sum(concat([0], [for ng in groups : ng.max_size * try(ng.gpus_per_node, 0)]))
    }
  }

  # The capacity of each job pool. autoscaling.enabled selects the rule:
  #   true:  capacity_max (the nodes that the autoscaler can add);
  #   false: capacity_now (the nodes that exist now, section 1).
  pool_capacity = local.autoscaling ? local.capacity_max : local.capacity_now

  # The quota of each job pool: the quota of cluster_config, or else the
  # capacity of the pool. The quota of ui and batch has no gpus, so the capacity
  # gives it.
  quota = {
    for pool, p in local.job_pools : pool => {
      cpu        = coalesce(try(p.quota.cpu, null), local.pool_capacity[pool].cpu)
      memory_gib = coalesce(try(p.quota.memory_gib, null), local.pool_capacity[pool].memory_gib)
      gpus       = coalesce(try(p.quota.gpus, null), local.pool_capacity[pool].gpus)
    }
  }

  # ---------------------------------------------------------------------------
  # 4. The largest job
  # ---------------------------------------------------------------------------
  # The backend makes the request of a job smaller when it is larger than these
  # limits, so that a job can always start on one node. The limits are the size
  # of one node of one node group: never the CPU of one group and the memory of
  # another.
  #   batch: the batch group with the most memory (the first one of equal groups);
  #   gpu:   the GPU group with the most VRAM, then the most memory.
  # A pool where no node group has an allocatable value (no counted node) has no
  # largest group. Then the plan stops at terraform_data.node_contract (section 1).
  # node_groups has no gpu key when the gpu pool is not set.
  gpu_groups      = local.gpu_enabled ? local.node_groups.gpu : []
  gpu_max_vram    = length(local.gpu_groups) > 0 ? max([for g in local.gpu_groups : g.gpu_memory_gib]...) : 0
  gpu_vram_groups = [for g in local.gpu_groups : g if g.gpu_memory_gib == local.gpu_max_vram]

  # The candidates of each kind of job, and the candidate with the most memory.
  largest_group_candidates = {
    batch = local.node_groups.batch
    gpu   = local.gpu_vram_groups
  }
  largest_group = {
    for kind, groups in local.largest_group_candidates : kind => length(groups) == 0 ? null : [
      for g in groups : g
      if g.allocatable.memory_gib == max([for x in groups : x.allocatable.memory_gib]...)
    ][0]
  }

  # ---------------------------------------------------------------------------
  # 5. The quotas and the job limits as Kubernetes quantities
  # ---------------------------------------------------------------------------
  # Kubernetes objects need a quantity ("16Gi", "3500m"), not a number of GiB or
  # cores. queues.tf writes quota_quantity into the ClusterQueues, and
  # outputs.tf gives max_request to the backend.
  # All memory values that the module writes as quantities, in GiB: the quota
  # of each job pool and the memory of the largest jobs (section 4). One map
  # lets the rule below exist only one time.
  memory_gib_to_format = merge(
    { for pool, q in local.quota : "quota_${pool}" => q.memory_gib },
    { max_request_batch = try(local.largest_group.batch.allocatable.memory_gib, 0) },
    local.largest_group.gpu == null ? {} : { max_request_gpu = local.largest_group.gpu.allocatable.memory_gib },
  )

  # Memory: whole GiB as "<n>Gi", else "<n>Mi". The rounding goes down, so that
  # a value never becomes larger than the capacity.
  memory_quantity = {
    for key, gib in local.memory_gib_to_format : key => floor(gib) == gib ? "${gib}Gi" : "${floor(gib * 1024)}Mi"
  }

  # The quota of each job pool as quantities, for the ClusterQueues (queues.tf).
  # CPU: whole cores as "<n>", else millicores as "<n>m". GPUs: a whole number.
  # The rounding goes down, so that a quota never becomes larger than the
  # capacity.
  quota_quantity = {
    for pool, q in local.quota : pool => {
      cpu    = floor(q.cpu) == q.cpu ? tostring(q.cpu) : "${floor(q.cpu * 1000)}m"
      memory = local.memory_quantity["quota_${pool}"]
      gpus   = tostring(floor(q.gpus))
    }
  }

  # The job limits for the output `infrastructure`. CPU is in whole cores,
  # rounded down, because the backend accepts whole cores only. memory and
  # gpu.memory are quantities (quantities.tf). gpu is {} without a GPU pool.
  #
  # cpu and gpu.cpu are whole numbers. The jsondecode(jsonencode(...)) is still
  # necessary to keep gpu.cpu a number: a conditional between an object and {}
  # needs one type for both results, and without jsondecode Terraform converts
  # both results to a map of strings (gpu.cpu becomes "7").
  max_request = {
    cpu    = floor(try(local.largest_group.batch.allocatable.cpu, 0))
    memory = local.memory_quantity.max_request_batch
    gpu = jsondecode(local.largest_group.gpu == null ? "{}" : jsonencode({
      vram   = "${local.largest_group.gpu.gpu_memory_gib}Gi"
      cpu    = floor(local.largest_group.gpu.allocatable.cpu)
      memory = local.memory_quantity.max_request_gpu
    }))
  }
}
