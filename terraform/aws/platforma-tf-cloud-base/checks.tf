# =============================================================================
# Plan-time checks that need more than one input or a value of the cloud
# =============================================================================
# The checks of one input are validations in inputs/variables.tf, for example
# the rules of the node group names. A validation
# can read only its own variable. The checks below need more: several inputs,
# the zones and the VPC of the subnets of the administrator, or the name of a DNS
# zone. Each precondition stops the plan with a message that names the input
# to change.
# =============================================================================

locals {
  # The subnets of network.existing_vpc that are in another VPC.
  subnets_outside_vpc = [
    for s in values(data.aws_subnet.existing) : "${s.id} (${s.vpc_id})" if s.vpc_id != local.existing_vpc_id
  ]
}

resource "terraform_data" "checks" {
  lifecycle {
    # ---------------------------------------------------------------------------
    # Node pools
    # ---------------------------------------------------------------------------

    # The backend pod needs at least 7 CPU and 24 GiB. platforma-tf-services gives it the
    # allocatable of the backend node. A smaller backend node is too small for the backend.
    precondition {
      condition     = local.allocatable["backend"].cpu >= 7 && local.allocatable["backend"].memory_gib >= 24
      error_message = "node_pools.backend.instance_type: the backend node is too small. The backend pod needs 7 CPU and 24 GiB allocatable; ${module.inputs.node_pools.backend.instance_type} gives ${local.allocatable["backend"].cpu} CPU and ${local.allocatable["backend"].memory_gib} GiB. Use a larger instance type, for example m7i.2xlarge."
    }

    # The backend node group is in one zone of the VPC.
    precondition {
      condition     = contains(local.azs, local.backend_zone)
      error_message = "node_pools.backend.zone: ${local.backend_zone} is not a zone of the VPC. Zones of the VPC: ${join(", ", local.azs)}."
    }

    # ---------------------------------------------------------------------------
    # Existing VPC
    # ---------------------------------------------------------------------------

    precondition {
      condition     = local.create_vpc || length(local.existing_public_azs) > 0 || module.inputs.gateway.scheme == "internal"
      error_message = "network.existing_vpc: an external Gateway load balancer needs public subnets. Give public_subnet_ids, or set gateway.scheme = internal for a load balancer in the private subnets only (the users reach it through a VPN or another private connection)."
    }
    precondition {
      condition     = length(local.subnets_outside_vpc) == 0
      error_message = "network.existing_vpc: these subnets are not in the VPC ${coalesce(local.existing_vpc_id, "-")}: ${join(", ", local.subnets_outside_vpc)}."
    }
    precondition {
      condition     = local.create_vpc || (length(distinct(local.existing_private_azs)) == length(local.existing_private_azs) && length(distinct(local.existing_public_azs)) == length(local.existing_public_azs))
      error_message = "network.existing_vpc: give one private subnet in each zone, and at most one public subnet in each zone. Zones of private_subnet_ids: ${join(", ", local.existing_private_azs)}. Zones of public_subnet_ids: ${join(", ", local.existing_public_azs)}."
    }
    precondition {
      condition     = local.create_vpc || length(local.existing_public_azs) == 0 || sort(local.existing_private_azs) == sort(local.existing_public_azs)
      error_message = "network.existing_vpc: each zone with a private subnet must have a public subnet, and each zone with a public subnet must have a private subnet. Zones of private_subnet_ids: ${join(", ", local.existing_private_azs)}. Zones of public_subnet_ids: ${join(", ", local.existing_public_azs)}."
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
