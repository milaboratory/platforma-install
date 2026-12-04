# =============================================================================
# Helper: the allocatable of one job on one node
# =============================================================================
# "Allocatable" is the CPU and the memory of a node that pods can use: the size
# of the node minus what the system of the node keeps for itself. This file
# calculates, for each instance type of the backend and job node groups, what
# one pod can use on one node.
#
# Result: local.allocatable, by node group name ("backend" and the job node
# groups). outputs.tf gives the values of all node groups to
# platforma-tf-cloud-cluster. checks.tf checks the backend node.
#
# A node group with node_pools.<pool>.node_groups[].allocatable uses that value
# and not the calculation.
#
# The calculation follows the reservation of the EKS AL2023 (Amazon Linux 2023)
# node image:
#   1. Max pods: the number of pod IP addresses of the instance type,
#      ENIs x (IPv4 addresses per ENI - 1) + 2. EKS limits it to 110 on an
#      instance type with less than 30 vCPUs, and to 250 on a larger one.
#      (ENI: elastic network interface.)
#   2. The kubelet keeps CPU: a percentage of each range of the cores (the
#      table kubelet_cpu_reservation).
#   3. The kubelet keeps memory: 11 MiB for each pod of max pods, plus 255 MiB.
#      The eviction threshold keeps 100 MiB more.
#   4. The memory size of EC2 is the nominal size. The kernel keeps about 7%,
#      so the node has 93% of it.
#   5. The DaemonSets of the cluster use allocatable_reserve on each node.
# The value is rounded down: CPU to 0.1 CPU, memory to whole GiB. A value that
# is rounded down is never more than the node has. The GCP module rounds in the
# same way.
# =============================================================================

# The vCPUs, the memory and the network limits of each instance type of the backend and job
# node groups.
data "aws_ec2_instance_type" "node" {
  for_each      = toset(concat([module.inputs.node_pools.backend.instance_type], [for g in local.job_groups : g.instance_type]))
  instance_type = each.value
}

locals {
  # Step 1: max pods of each instance type.
  node_max_pods = {
    for t, it in data.aws_ec2_instance_type.node : t => min(
      it.maximum_network_interfaces * (it.maximum_ipv4_addresses_per_interface - 1) + 2,
      it.default_vcpus < 30 ? 110 : 250,
    )
  }

  # Step 2: the CPU that the kubelet keeps, in millicores (1000 = one CPU). For
  # each range of the cores: the number of cores of the instance type in the
  # range, times the millicores that the kubelet keeps of each core in the
  # range. A range without "to" ends at the number of cores.
  kubelet_cpu_reservation = [
    { from = 0, to = 1, millicores_per_core = 60 },     # 6 % of the first core
    { from = 1, to = 2, millicores_per_core = 10 },     # 1 % of the second core
    { from = 2, to = 4, millicores_per_core = 5 },      # 0.5 % of the cores 3 and 4
    { from = 4, to = null, millicores_per_core = 2.5 }, # 0.25 % of each core above 4
  ]
  kubelet_cpu_reserved_millicores = {
    for t, it in data.aws_ec2_instance_type.node : t => sum([
      for r in local.kubelet_cpu_reservation :
      r.millicores_per_core * max(min(it.default_vcpus, coalesce(r.to, it.default_vcpus)) - r.from, 0)
    ])
  }

  # Step 3: the memory that the kubelet keeps, and the eviction threshold, in MiB.
  kubelet_memory_reserved_mib = {
    for t, n in local.node_max_pods : t => 11 * n + 255
  }
  eviction_threshold_mib = 100

  # Step 4: the part of the nominal memory that the kernel leaves to the node.
  node_memory_fraction = 0.93

  # Step 5 and the result: what one job can use on one node of each instance type.
  computed_allocatable = {
    for t, it in data.aws_ec2_instance_type.node : t => {
      cpu = floor((
        it.default_vcpus * 1000 -
        local.kubelet_cpu_reserved_millicores[t] -
        module.inputs.allocatable_reserve.cpu * 1000
      ) / 100) / 10
      memory_gib = floor((
        it.memory_size * local.node_memory_fraction -
        local.kubelet_memory_reserved_mib[t] -
        local.eviction_threshold_mib -
        module.inputs.allocatable_reserve.memory_gib * 1024
      ) / 1024)
    }
  }

  # The allocatable of each node group. A job node group: the input value, or the calculated
  # value. The backend node group: the calculated value (the module has no input for it).
  allocatable = merge(
    { backend = local.computed_allocatable[module.inputs.node_pools.backend.instance_type] },
    {
      for g in local.job_groups : g.name => (
        g.allocatable != null ? g.allocatable : local.computed_allocatable[g.instance_type]
      )
    },
  )
}
