# =============================================================================
# The nodes that exist now: the capacity of a pool without an autoscaler
# =============================================================================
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
# =============================================================================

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
