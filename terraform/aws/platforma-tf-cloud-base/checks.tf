# =============================================================================
# Plan-time checks that need more than one input or a value of the cloud
# =============================================================================
# The checks of the inputs are validations in inputs/variables.tf, for example
# the rules of the node group names. The checks below need a value that the
# module computes (the allocatable of the backend node) or reads from AWS (the
# name of a DNS zone). The checks of an existing VPC are in network.tf, on the
# data source of the VPC. Each precondition stops the plan with a message that names the input
# to change.
# =============================================================================

locals {
  # The smallest allocatable of the backend node: the backend pod needs it.
  # platforma-tf-services gives the pod the allocatable of the backend node.
  backend_min_cpu        = 7
  backend_min_memory_gib = 24
}

resource "terraform_data" "checks" {
  lifecycle {
    # ---------------------------------------------------------------------------
    # Node pools
    # ---------------------------------------------------------------------------

    # A smaller backend node is too small for the backend pod.
    precondition {
      condition     = local.allocatable["backend"].cpu >= local.backend_min_cpu && local.allocatable["backend"].memory_gib >= local.backend_min_memory_gib
      error_message = "node_pools.backend.instance_type: the backend node is too small. The backend pod needs ${local.backend_min_cpu} CPU and ${local.backend_min_memory_gib} GiB allocatable; ${module.inputs.node_pools.backend.instance_type} gives ${local.allocatable["backend"].cpu} CPU and ${local.allocatable["backend"].memory_gib} GiB. Use a larger instance type, for example m7i.2xlarge."
    }

    # The backend node group is in one zone of the VPC.
    precondition {
      condition     = contains(local.azs, local.backend_zone)
      error_message = "node_pools.backend.zone: ${local.backend_zone} is not a zone of the VPC. Zones of the VPC: ${join(", ", local.azs)}."
    }

    # ---------------------------------------------------------------------------
    # DNS
    # ---------------------------------------------------------------------------

    # external-dns writes records only in the zone of the installation.
    precondition {
      condition     = length(local.hosts_outside_zone) == 0
      error_message = "hosts: each host must be in the DNS zone ${coalesce(local.zone_name, "-")} (${local.create_zone ? "dns.create_zone_name" : "dns.zone_id"}). external-dns writes records only in this zone. Hosts outside it: ${join(", ", local.hosts_outside_zone)}."
    }
  }
}
