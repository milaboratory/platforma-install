# =============================================================================
# Entry point: DNS, TLS and the security group of the Gateway load balancer
# =============================================================================
# The users (Desktop App) reach Platforma through the Gateway. The Gateway is an
# ALB (Application Load Balancer) that platforma-tf-cloud-cluster creates with
# the AWS Load Balancer Controller. This module gives what the load balancer
# needs from the cloud:
#   - DNS (optional): the Route 53 zone of the hosts. external-dns
#     (platforma-tf-cloud-cluster) writes the records of all hosts in it. It
#     writes records only in this zone, so each host must be in the zone.
#   - TLS: one ACM (AWS Certificate Manager) certificate for all hosts
#     (tls.mode = managed), or certificates of the administrator
#     (tls.mode = existing). The load balancer terminates TLS.
#   - The security group of the load balancer and the rules between the load
#     balancer and the nodes.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # DNS
  # ---------------------------------------------------------------------------
  create_zone = module.inputs.dns.create_zone_name != null
  dns_enabled = module.inputs.dns.zone_id != null || local.create_zone
  zone_id     = local.create_zone ? aws_route53_zone.this[0].zone_id : module.inputs.dns.zone_id

  # The zone name without the final dot. null when DNS is off.
  existing_zone_name = module.inputs.dns.zone_id != null ? trimsuffix(data.aws_route53_zone.existing[0].name, ".") : null
  zone_name          = local.create_zone ? aws_route53_zone.this[0].name : local.existing_zone_name

  # The hosts that are not in the zone. A host is in a zone when it is the zone
  # name or ends with ".<zone name>". checks.tf stops the plan when the list is
  # not empty.
  hosts_outside_zone = local.dns_enabled ? [
    for h in var.hosts : h if !(h == local.zone_name || endswith(h, ".${local.zone_name}"))
  ] : []

  # ---------------------------------------------------------------------------
  # TLS
  # ---------------------------------------------------------------------------
  # tls.mode = managed: the module creates the certificate. existing: the
  # certificates of the administrator. none: no certificate, and the Gateway
  # listeners are plain HTTP.
  create_certificate = module.inputs.tls.mode == "managed"
  tls_enabled        = module.inputs.tls.mode != "none"

  # The ACM certificate ARNs of the HTTPS listener: the certificate of the
  # module, or the certificates of the administrator. The first one is the
  # default certificate. The ALB selects one of the others by the host (SNI).
  # Empty without TLS.
  certificates = (
    local.create_certificate ? [aws_acm_certificate_validation.this[0].certificate_arn] :
    module.inputs.tls.mode == "existing" ? module.inputs.tls.certificates : []
  )

  # ---------------------------------------------------------------------------
  # Ports
  # ---------------------------------------------------------------------------
  # The ports of the backend pod that the load balancer sends traffic to:
  # 6345 is the gRPC API, 9090 is the HTTP health check.
  backend_ports = [6345, 9090]
}

# =============================================================================
# DNS zone
# =============================================================================

# A public zone that the module creates (dns.create_zone_name). force_destroy =
# false: the destroy fails while the zone has records that the module did not
# create.
resource "aws_route53_zone" "this" {
  count = local.create_zone ? 1 : 0

  name          = module.inputs.dns.create_zone_name
  comment       = "Platforma installation ${var.name}"
  force_destroy = false
  tags          = merge(local.component_tags["entry-point"], { Name = "${var.name}-zone" })
}

# An existing zone (dns.zone_id). The module reads its name.
data "aws_route53_zone" "existing" {
  count   = module.inputs.dns.zone_id != null ? 1 : 0
  zone_id = module.inputs.dns.zone_id
}

# =============================================================================
# TLS certificate
# =============================================================================

# tls.mode = managed: one certificate for all hosts. The ALB has one HTTPS listener for all
# Gateway listeners. The first host is the domain name, the other hosts are the subject
# alternative names.
resource "aws_acm_certificate" "this" {
  count = local.create_certificate ? 1 : 0

  domain_name               = var.hosts[0]
  subject_alternative_names = slice(var.hosts, 1, length(var.hosts))
  validation_method         = "DNS"
  tags                      = merge(local.component_tags["entry-point"], { Name = "${var.name}-tls" })

  lifecycle {
    # A new certificate is ready before the old one goes, so the listener always has one.
    create_before_destroy = true

    # The check is here and not in checks.tf: it must stop the plan before the module reads
    # var.hosts[0].
    precondition {
      condition     = length(var.hosts) > 0 && local.dns_enabled
      error_message = "tls.mode = managed needs hosts and a DNS zone (dns.zone_id or dns.create_zone_name): ACM validates the certificate by DNS. Without a DNS zone, use tls.mode = existing or none."
    }
  }
}

# ACM validates the certificate when it finds one DNS record for each name of the certificate.
# ACM gives the same record to "*.a.example.com" and "a.example.com", so the key is the name
# without "*.": one record for both.
resource "aws_route53_record" "certificate_validation" {
  for_each = local.create_certificate ? {
    for o in aws_acm_certificate.this[0].domain_validation_options : trimprefix(o.domain_name, "*.") => o...
  } : {}

  zone_id         = local.zone_id
  name            = each.value[0].resource_record_name
  type            = each.value[0].resource_record_type
  records         = [each.value[0].resource_record_value]
  ttl             = 300
  allow_overwrite = true
}

# Waits until ACM has validated the certificate. The Gateway uses the certificate only after that.
resource "aws_acm_certificate_validation" "this" {
  count = local.create_certificate ? 1 : 0

  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [for r in aws_route53_record.certificate_validation : r.fqdn]
}

# =============================================================================
# Security group of the Gateway load balancer
# =============================================================================
# The Gateway (platforma-tf-cloud-cluster) gives this security group to the AWS
# Load Balancer Controller. Thus the controller creates no security groups of
# its own, and it leaves none at destroy.

resource "aws_security_group" "gateway" {
  name        = "${var.name}-gateway"
  description = "Load balancer of the Platforma Gateway"
  vpc_id      = local.vpc_id
  tags        = merge(local.component_tags["entry-point"], { Name = "${var.name}-gateway" })
}

# HTTPS from the networks of the users.
resource "aws_vpc_security_group_ingress_rule" "gateway_https" {
  for_each = toset(module.inputs.gateway.allowed_cidrs)

  security_group_id = aws_security_group.gateway.id
  description       = "HTTPS from the users"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
  tags              = local.component_tags["entry-point"]
}

# HTTP from the networks of the users, only without a TLS certificate.
resource "aws_vpc_security_group_ingress_rule" "gateway_http" {
  for_each = local.tls_enabled ? toset([]) : toset(module.inputs.gateway.allowed_cidrs)

  security_group_id = aws_security_group.gateway.id
  description       = "HTTP from the users (no TLS certificate)"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = each.value
  tags              = local.component_tags["entry-point"]
}

# The load balancer sends traffic to the backend pods. The pods are on the nodes, and the nodes
# are in the cluster security group.
resource "aws_vpc_security_group_egress_rule" "gateway_to_backend" {
  for_each = toset([for p in local.backend_ports : tostring(p)])

  security_group_id            = aws_security_group.gateway.id
  description                  = "To the backend pods: gRPC 6345, HTTP health 9090"
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
  referenced_security_group_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  tags                         = local.component_tags["entry-point"]
}

# The nodes (the cluster security group) accept the traffic of the Gateway load balancer.
resource "aws_vpc_security_group_ingress_rule" "nodes_from_gateway" {
  for_each = toset([for p in local.backend_ports : tostring(p)])

  security_group_id            = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  description                  = "From the Platforma Gateway load balancer"
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
  referenced_security_group_id = aws_security_group.gateway.id
  tags                         = local.component_tags["entry-point"]
}
