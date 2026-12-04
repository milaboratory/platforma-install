# =============================================================================
# Network: the VPC and its subnets
# =============================================================================
# Two modes (input network):
#   - The module creates the VPC: public subnets for the load balancers and the
#     NAT gateways, private subnets for the nodes, routes, NAT gateways and an
#     S3 gateway endpoint.
#   - network.existing_vpc: the module uses the VPC and the subnets of the
#     administrator. It creates none of the resources in this file. It only reads
#     the VPC and the subnets.
# The other files read the network only through the locals vpc_id,
# vpc_cidr_block, azs, private_subnet_ids and public_subnet_ids.
# The checks of an existing VPC are postconditions of data.aws_vpc.existing.
# =============================================================================

# The zones of the region where the module can create subnets.
data "aws_availability_zones" "available" {
  state = "available"
}

# An existing VPC and its subnets. Each subnet tells its zone and its VPC.
data "aws_vpc" "existing" {
  count = local.create_vpc ? 0 : 1
  id    = local.existing_vpc_id

  # The checks of the subnets of the administrator. A failed postcondition
  # stops the plan.
  lifecycle {
    postcondition {
      condition     = local.create_vpc || length(local.existing_public_azs) > 0 || module.inputs.gateway.scheme == "internal"
      error_message = "network.existing_vpc: an external Gateway load balancer needs public subnets. Give public_subnet_ids, or set gateway.scheme = internal for a load balancer in the private subnets only (the users reach it through a VPN or another private connection)."
    }
    postcondition {
      condition     = length(local.subnets_outside_vpc) == 0
      error_message = "network.existing_vpc: these subnets are not in the VPC ${coalesce(local.existing_vpc_id, "-")}: ${join(", ", local.subnets_outside_vpc)}."
    }
    postcondition {
      condition     = local.create_vpc || (length(distinct(local.existing_private_azs)) == length(local.existing_private_azs) && length(distinct(local.existing_public_azs)) == length(local.existing_public_azs))
      error_message = "network.existing_vpc: give one private subnet in each zone, and at most one public subnet in each zone. Zones of private_subnet_ids: ${join(", ", local.existing_private_azs)}. Zones of public_subnet_ids: ${join(", ", local.existing_public_azs)}."
    }
    postcondition {
      condition     = local.create_vpc || length(local.existing_public_azs) == 0 || sort(local.existing_private_azs) == sort(local.existing_public_azs)
      error_message = "network.existing_vpc: each zone with a private subnet must have a public subnet, and each zone with a public subnet must have a private subnet. Zones of private_subnet_ids: ${join(", ", local.existing_private_azs)}. Zones of public_subnet_ids: ${join(", ", local.existing_public_azs)}."
    }
  }
}

data "aws_subnet" "existing" {
  for_each = toset(local.create_vpc ? [] : concat(module.inputs.network.existing_vpc.private_subnet_ids, module.inputs.network.existing_vpc.public_subnet_ids))
  id       = each.value
}

locals {
  create_vpc      = module.inputs.network.existing_vpc == null
  existing_vpc_id = local.create_vpc ? null : module.inputs.network.existing_vpc.id

  # The settings of a created VPC.
  vpc_cidr           = coalesce(module.inputs.network.vpc_cidr, "10.42.0.0/16")
  az_count           = coalesce(module.inputs.network.az_count, 2)
  single_nat_gateway = coalesce(module.inputs.network.single_nat_gateway, true)

  # The subnets of network.existing_vpc that are in another VPC.
  subnets_outside_vpc = [
    for s in values(data.aws_subnet.existing) : "${s.id} (${s.vpc_id})" if s.vpc_id != local.existing_vpc_id
  ]

  # The zones of the subnets of the administrator, in the order of the lists.
  existing_private_azs = local.create_vpc ? [] : [for id in module.inputs.network.existing_vpc.private_subnet_ids : data.aws_subnet.existing[id].availability_zone]
  existing_public_azs  = local.create_vpc ? [] : [for id in module.inputs.network.existing_vpc.public_subnet_ids : data.aws_subnet.existing[id].availability_zone]

  # The zones of the cluster: one private subnet in each zone.
  azs = local.create_vpc ? slice(data.aws_availability_zones.available.names, 0, local.az_count) : local.existing_private_azs

  # Each subnet has 4 more mask bits than the VPC (a /16 VPC gives /20 subnets).
  # The public subnets use the indexes 0-3, the private subnets 8-11. Thus the
  # VPC has room for at most 4 zones.
  public_subnet_cidrs  = [for i, _ in local.azs : cidrsubnet(local.vpc_cidr, 4, i)]
  private_subnet_cidrs = [for i, _ in local.azs : cidrsubnet(local.vpc_cidr, 4, i + 8)]

  # One NAT gateway for all zones, or one in each zone. An existing VPC has
  # the NAT of the administrator.
  nat_gateways_in_vpc = local.single_nat_gateway ? 1 : length(local.azs)
  nat_count           = local.create_vpc ? local.nat_gateways_in_vpc : 0

  # The network as the other files see it, in both modes.
  vpc_id             = local.create_vpc ? aws_vpc.this[0].id : data.aws_vpc.existing[0].id
  vpc_cidr_block     = local.create_vpc ? aws_vpc.this[0].cidr_block : data.aws_vpc.existing[0].cidr_block
  private_subnet_ids = local.create_vpc ? aws_subnet.private[*].id : module.inputs.network.existing_vpc.private_subnet_ids
  public_subnet_ids  = local.create_vpc ? aws_subnet.public[*].id : module.inputs.network.existing_vpc.public_subnet_ids
}

# =============================================================================
# The created VPC
# =============================================================================

# DNS support and DNS host names are necessary for EKS and for the EFS mount targets.
resource "aws_vpc" "this" {
  count = local.create_vpc ? 1 : 0

  cidr_block           = local.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = merge(local.component_tags["network"], { Name = var.name })
}

# The internet gateway: the public subnets reach the internet through it.
resource "aws_internet_gateway" "this" {
  count  = local.create_vpc ? 1 : 0
  vpc_id = aws_vpc.this[0].id
  tags   = merge(local.component_tags["network"], { Name = var.name })
}

resource "aws_subnet" "public" {
  count = local.create_vpc ? length(local.azs) : 0

  vpc_id                  = aws_vpc.this[0].id
  cidr_block              = local.public_subnet_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = false

  # The AWS Load Balancer Controller finds the subnets of internet-facing load balancers by these tags.
  tags = merge(local.component_tags["network"], {
    Name                                = "${var.name}-public-${local.azs[count.index]}"
    "kubernetes.io/role/elb"            = "1"
    "kubernetes.io/cluster/${var.name}" = "shared"
  })
}

# The nodes, the EKS control plane and the EFS mount targets are in the private subnets.
# Internal load balancers find these subnets by the tag kubernetes.io/role/internal-elb.
resource "aws_subnet" "private" {
  count = local.create_vpc ? length(local.azs) : 0

  vpc_id            = aws_vpc.this[0].id
  cidr_block        = local.private_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]

  tags = merge(local.component_tags["network"], {
    Name                                = "${var.name}-private-${local.azs[count.index]}"
    "kubernetes.io/role/internal-elb"   = "1"
    "kubernetes.io/cluster/${var.name}" = "shared"
  })
}

# NAT gateways: the nodes in the private subnets reach the internet through them (for
# example the image registries and the license server). Each NAT gateway is in a public subnet
# and has a public IP address.
resource "aws_eip" "nat" {
  count  = local.nat_count
  domain = "vpc"
  tags   = merge(local.component_tags["network"], { Name = "${var.name}-nat-${count.index}" })
}

resource "aws_nat_gateway" "this" {
  count = local.nat_count

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id
  tags          = merge(local.component_tags["network"], { Name = "${var.name}-nat-${count.index}" })

  depends_on = [aws_internet_gateway.this]
}

# Routes of the public subnets: all outbound traffic goes to the internet gateway.
resource "aws_route_table" "public" {
  count  = local.create_vpc ? 1 : 0
  vpc_id = aws_vpc.this[0].id
  tags   = merge(local.component_tags["network"], { Name = "${var.name}-public" })
}

resource "aws_route" "public_internet" {
  count                  = local.create_vpc ? 1 : 0
  route_table_id         = aws_route_table.public[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this[0].id
}

resource "aws_route_table_association" "public" {
  count          = local.create_vpc ? length(local.azs) : 0
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public[0].id
}

# Routes of the private subnets: one route table in each zone. All outbound traffic goes to the
# NAT gateway of the zone, or to the single NAT gateway.
resource "aws_route_table" "private" {
  count  = local.create_vpc ? length(local.azs) : 0
  vpc_id = aws_vpc.this[0].id
  tags   = merge(local.component_tags["network"], { Name = "${var.name}-private-${local.azs[count.index]}" })
}

resource "aws_route" "private_nat" {
  count                  = local.create_vpc ? length(local.azs) : 0
  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[local.single_nat_gateway ? 0 : count.index].id
}

resource "aws_route_table_association" "private" {
  count          = local.create_vpc ? length(local.azs) : 0
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# An S3 gateway endpoint: the traffic of the backend and of the jobs to S3 does not go through NAT.
# The bucket policy does not depend on it, so the Desktop App can download from any network.
# Not in an existing VPC: the route tables belong to the administrator, and a route table can have only
# one S3 gateway endpoint.
resource "aws_vpc_endpoint" "s3" {
  count             = local.create_vpc ? 1 : 0
  vpc_id            = aws_vpc.this[0].id
  service_name      = "com.amazonaws.${local.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = aws_route_table.private[*].id
  tags              = merge(local.component_tags["network"], { Name = "${var.name}-s3" })
}
