# =============================================================================
# Helper: the allocatable of one node
# =============================================================================
# "Allocatable" is the CPU and the memory of a node that pods can use. GKE
# keeps a part of each node for the kubelet and the system. The module computes
# what one job can use on one node of each node group:
#
#   allocatable = machine size - GKE reservation - allocatable_reserve
#
# - The GKE reservation is the formula of GKE Standard, GKE 1.36 and earlier:
#   https://cloud.google.com/kubernetes-engine/docs/concepts/plan-node-sizes
# - allocatable_reserve (an input) is the requests of the GKE DaemonSets, and
#   the part of the memory that the kernel keeps.
# A node group with allocatable set by hand uses that value.
#
# Result: local.allocatable, by node group name. The hand-off gives it to
# platforma-tf-cloud-cluster, and checks.tf checks the backend node.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # The GKE reservation formula
  # ---------------------------------------------------------------------------
  # GKE keeps a percentage of each range of the CPU cores and of the memory.
  # A range without "to" has no upper limit.
  gke_cpu_reservation = [
    { from = 0, to = 1, fraction = 0.06 },      # 6 % of the first core
    { from = 1, to = 2, fraction = 0.01 },      # 1 % of the second core
    { from = 2, to = 4, fraction = 0.005 },     # 0.5 % of the cores 3 and 4
    { from = 4, to = null, fraction = 0.0025 }, # 0.25 % of each core above 4
  ]
  gke_memory_reservation_gib = [
    { from = 0, to = 4, fraction = 0.25 },      # 25 % of the first 4 GiB
    { from = 4, to = 8, fraction = 0.20 },      # 20 % of the next 4 GiB
    { from = 8, to = 16, fraction = 0.10 },     # 10 % of the next 8 GiB
    { from = 16, to = 128, fraction = 0.06 },   # 6 % of the next 112 GiB
    { from = 128, to = null, fraction = 0.02 }, # 2 % of each GiB above 128
  ]
  # GKE also keeps 100 MiB of memory for the eviction threshold of the kubelet.
  gke_eviction_threshold_gib = 100 / 1024

  # ---------------------------------------------------------------------------
  # Steps
  # ---------------------------------------------------------------------------
  # Step 1: the size of the machine type of each node group. The machine type
  # is the same in all zones: take it from the first zone of the group. A group
  # without zones gets 0 (checks.tf stops the plan for it).
  machine = {
    for n, g in local.node_groups : n => {
      cpu        = try(local.machine_found["${n}|${local.group_zones[n][0]}"].guest_cpus, 0)
      memory_gib = try(local.machine_found["${n}|${local.group_zones[n][0]}"].memory_mb / 1024, 0)
    }
  }

  # Step 2: the GKE reservation of each machine. For each range: the part of
  # the machine in the range, times the percentage of the range. A range
  # without "to" ends at the size of the machine.
  gke_reserved = {
    for n, m in local.machine : n => {
      cpu = sum([
        for r in local.gke_cpu_reservation :
        r.fraction * max(min(m.cpu, coalesce(r.to, m.cpu)) - r.from, 0)
      ])
      memory_gib = local.gke_eviction_threshold_gib + sum([
        for r in local.gke_memory_reservation_gib :
        r.fraction * max(min(m.memory_gib, coalesce(r.to, m.memory_gib)) - r.from, 0)
      ])
    }
  }

  # Step 3: what one job can use.
  # The value is rounded down: CPU to 0.1 CPU, memory to whole GiB. A value that
  # is rounded down is never more than the node has. The AWS module rounds in the
  # same way.
  allocatable = {
    for n, m in local.machine : n => local.node_groups[n].allocatable != null ? local.node_groups[n].allocatable : {
      cpu = floor(10 * (
        m.cpu
        -local.gke_reserved[n].cpu
        -module.inputs.allocatable_reserve.cpu
      )) / 10
      memory_gib = floor(
        m.memory_gib
        -local.gke_reserved[n].memory_gib
        -module.inputs.allocatable_reserve.memory_gib
        -module.inputs.allocatable_reserve.memory_fraction * m.memory_gib
      )
    }
  }
}
