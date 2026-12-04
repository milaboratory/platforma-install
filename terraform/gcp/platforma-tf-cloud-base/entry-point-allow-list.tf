# =============================================================================
# Entry point: address allow-list (gateway.allowed_cidrs)
# =============================================================================
# The load balancer is a proxy: a firewall rule cannot see the address of a
# user. A Cloud Armor backend security policy can. The GCPBackendPolicy of the
# backend Service (platforma-tf-services) names the policy. The load balancer
# then answers HTTP 403 to all other addresses. The external load balancer is
# global and needs a global policy. The internal load balancer is regional and
# needs a regional policy in var.region.
# =============================================================================

locals {
  # true when gateway.allowed_cidrs restricts the addresses of the users.
  # ["0.0.0.0/0"] in the list = all addresses: the module then creates no
  # Cloud Armor policy (a policy has a cost). The address of the entry point
  # is IPv4 only, so ::/0 is not necessary.
  gateway_restricted = !contains(module.inputs.gateway.allowed_cidrs, "0.0.0.0/0")

  # A Cloud Armor rule takes at most 10 address ranges.
  gateway_allowed_cidr_chunks = chunklist(module.inputs.gateway.allowed_cidrs, 10)

  gateway_allowed_rules = [
    for i, cidrs in local.gateway_allowed_cidr_chunks : {
      priority    = 1000 + i
      description = "The networks of the users (part ${i + 1})"
      cidrs       = cidrs
    }
  ]

  # The name of the policy that exists, or null.
  gateway_security_policy = (
    !local.gateway_restricted ? null :
    local.internal_gateway ? one(google_compute_region_security_policy.gateway[*].name) :
    one(google_compute_security_policy.gateway[*].name)
  )
}

resource "google_compute_security_policy" "gateway" {
  count = local.gateway_restricted && !local.internal_gateway ? 1 : 0

  project     = var.project_id
  name        = "${var.name}-gateway"
  description = "Platforma entry point: allow only the networks of gateway.allowed_cidrs"
  type        = "CLOUD_ARMOR"

  dynamic "rule" {
    for_each = local.gateway_allowed_rules
    content {
      action      = "allow"
      priority    = rule.value.priority
      description = rule.value.description
      match {
        versioned_expr = "SRC_IPS_V1"
        config {
          src_ip_ranges = rule.value.cidrs
        }
      }
    }
  }

  # The default rule: the lowest priority. It must match all addresses.
  rule {
    action      = "deny(403)"
    priority    = 2147483647
    description = "All other addresses"
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }

  depends_on = [google_project_service.this]
}

resource "google_compute_region_security_policy" "gateway" {
  count = local.gateway_restricted && local.internal_gateway ? 1 : 0

  project     = var.project_id
  region      = var.region
  name        = "${var.name}-gateway"
  description = "Platforma entry point: allow only the networks of gateway.allowed_cidrs"
  type        = "CLOUD_ARMOR"

  dynamic "rules" {
    for_each = local.gateway_allowed_rules
    content {
      action      = "allow"
      priority    = rules.value.priority
      description = rules.value.description
      match {
        versioned_expr = "SRC_IPS_V1"
        config {
          src_ip_ranges = rules.value.cidrs
        }
      }
    }
  }

  # The default rule: the lowest priority. It must match all addresses.
  rules {
    action      = "deny(403)"
    priority    = 2147483647
    description = "All other addresses"
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }

  depends_on = [google_project_service.this]
}
