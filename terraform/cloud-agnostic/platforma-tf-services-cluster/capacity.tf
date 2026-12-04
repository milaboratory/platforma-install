# =============================================================================
# From the nodes to the quotas and the job limits
# =============================================================================
# This file computes, for each job pool (ui, batch, gpu):
#   1. the nodes that exist now (only with autoscaling.enabled = false):
#      capacity-nodes.tf reads them and checks them;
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
