# =============================================================================
# Entry point: address, TLS certificate, DNS records
# =============================================================================
# The entry point of the users is a GKE Gateway. platforma-tf-cloud-cluster
# creates the Gateway, and the GKE Gateway controller creates the load
# balancer for it. This file creates what the Gateway needs from the cloud:
# - a static address:
#   - gateway.scheme = external: a global external address (GatewayClass
#     gke-l7-global-external-managed);
#   - gateway.scheme = internal: a regional internal address in the subnet of
#     the nodes (GatewayClass gke-l7-rilb). The proxy-only subnet is in
#     network.tf.
# - with tls.mode = managed: a Google-managed certificate of
#   Certificate Manager, and its DNS authorizations;
# - with dns.managed_zone: an A record for each host.
# - with gateway.allowed_cidrs other than ["0.0.0.0/0"]: a Cloud Armor
#   security policy that allows only these networks.
# =============================================================================

locals {
  internal_gateway = module.inputs.gateway.scheme == "internal"

  gateway_class_name   = local.internal_gateway ? "gke-l7-rilb" : "gke-l7-global-external-managed"
  gateway_address_name = local.internal_gateway ? one(google_compute_address.gateway[*].name) : one(google_compute_global_address.gateway[*].name)
  gateway_address      = local.internal_gateway ? one(google_compute_address.gateway[*].address) : one(google_compute_global_address.gateway[*].address)

  use_certificate_manager = module.inputs.tls.mode == "managed"

  # The global external load balancer takes Certificate Manager certificates
  # only through a certificate map (the Gateway annotation
  # networking.gke.io/certmap). The regional internal load balancer takes the
  # certificate in a listener option, without a map.
  use_certificate_map = local.use_certificate_manager && !local.internal_gateway

  # The zone can be in another project.
  dns_project = module.inputs.dns.project_id != null ? module.inputs.dns.project_id : var.project_id

  # The regional internal load balancer needs a regional certificate. A
  # regional certificate needs a regional DNS authorization of the type
  # PER_PROJECT_RECORD. null = the global defaults.
  certificate_location = local.internal_gateway ? var.region : null
  dns_auth_type        = local.internal_gateway ? "PER_PROJECT_RECORD" : null

  # A DNS authorization covers a domain and its wildcard: "*.a.example.com" and
  # "a.example.com" both need the authorization of "a.example.com".
  dns_auth_domains = toset([for h in var.hosts : trimprefix(h, "*.")])

  # The resource name for a host or a domain: "<name>-<first 8 hex characters
  # of sha1(host)>". A host can hold "*" and ".", which a resource name cannot
  # hold. The name does not change when other hosts change.
  host_resource_names = {
    for h in setunion(toset(var.hosts), local.dns_auth_domains) : h => "${var.name}-${substr(sha1(h), 0, 8)}"
  }

  # true when gateway.allowed_cidrs restricts the addresses of the users.
  # ["0.0.0.0/0"] in the list = all addresses: the module then creates no
  # Cloud Armor policy (a policy has a cost). The address of the entry point
  # is IPv4 only, so ::/0 is not necessary.
  gateway_restricted = !contains(module.inputs.gateway.allowed_cidrs, "0.0.0.0/0")

  # A Cloud Armor rule takes at most 10 address ranges.
  gateway_allowed_cidr_chunks = chunklist(module.inputs.gateway.allowed_cidrs, 10)
}

# -----------------------------------------------------------------------------
# Static address
# -----------------------------------------------------------------------------

resource "google_compute_global_address" "gateway" {
  count = local.internal_gateway ? 0 : 1

  project      = var.project_id
  name         = "${var.name}-gateway"
  address_type = "EXTERNAL"
  ip_version   = "IPV4"
  labels       = local.component_labels["entry-point"]

  depends_on = [google_project_service.this]
}

# The GKE documentation reserves the address of an internal Gateway with the
# purpose SHARED_LOADBALANCER_VIP.
resource "google_compute_address" "gateway" {
  count = local.internal_gateway ? 1 : 0

  project      = var.project_id
  name         = "${var.name}-gateway"
  region       = var.region
  address_type = "INTERNAL"
  purpose      = "SHARED_LOADBALANCER_VIP"
  subnetwork   = google_compute_subnetwork.nodes.id
  labels       = local.component_labels["entry-point"]

  depends_on = [google_project_service.this]
}

# -----------------------------------------------------------------------------
# Address allow-list (gateway.allowed_cidrs)
# -----------------------------------------------------------------------------
# The load balancer is a proxy: a firewall rule cannot see the address of a
# user. A Cloud Armor backend security policy can. The GCPBackendPolicy of the
# backend Service (platforma-tf-services) names the policy. The load balancer
# then answers HTTP 403 to all other addresses. The external load balancer is
# global and needs a global policy. The internal load balancer is regional and
# needs a regional policy in var.region.

locals {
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

# -----------------------------------------------------------------------------
# TLS certificate (tls.mode = managed)
# -----------------------------------------------------------------------------

# The Cloud DNS zone of the hosts. The checks read its visibility (checks.tf).
data "google_dns_managed_zone" "this" {
  count   = local.dns_enabled ? 1 : 0
  project = local.dns_project
  name    = module.inputs.dns.managed_zone
}

# The certificate authority (CA) checks a DNS record to confirm that the
# installation controls the domain.
resource "google_certificate_manager_dns_authorization" "this" {
  for_each = local.use_certificate_manager ? local.dns_auth_domains : toset([])

  project  = var.project_id
  name     = local.host_resource_names[each.value]
  location = local.certificate_location
  type     = local.dns_auth_type
  domain   = each.value
  labels   = local.component_labels["entry-point"]

  depends_on = [google_project_service.this]
}

# The DNS record of each DNS authorization.
resource "google_dns_record_set" "dns_authorization" {
  for_each = local.use_certificate_manager ? local.dns_auth_domains : toset([])

  project      = local.dns_project
  managed_zone = module.inputs.dns.managed_zone
  name         = google_certificate_manager_dns_authorization.this[each.value].dns_resource_record[0].name
  type         = google_certificate_manager_dns_authorization.this[each.value].dns_resource_record[0].type
  ttl          = 300
  rrdatas      = [google_certificate_manager_dns_authorization.this[each.value].dns_resource_record[0].data]
}

resource "google_certificate_manager_certificate" "this" {
  count = local.use_certificate_manager ? 1 : 0

  project  = var.project_id
  name     = "${var.name}-gateway"
  location = local.certificate_location
  labels   = local.component_labels["entry-point"]

  managed {
    domains            = var.hosts
    dns_authorizations = [for d in local.dns_auth_domains : google_certificate_manager_dns_authorization.this[d].id]
  }
}

# The certificate map of the global external load balancer, with one entry for
# each host.
resource "google_certificate_manager_certificate_map" "this" {
  count = local.use_certificate_map ? 1 : 0

  project = var.project_id
  name    = "${var.name}-gateway"
  labels  = local.component_labels["entry-point"]

  depends_on = [google_project_service.this]
}

resource "google_certificate_manager_certificate_map_entry" "this" {
  for_each = local.use_certificate_map ? toset(var.hosts) : toset([])

  project      = var.project_id
  name         = local.host_resource_names[each.value]
  map          = google_certificate_manager_certificate_map.this[0].name
  certificates = [google_certificate_manager_certificate.this[0].id]
  hostname     = each.value
  labels       = local.component_labels["entry-point"]
}

# -----------------------------------------------------------------------------
# DNS records of the hosts
# -----------------------------------------------------------------------------

# An A record for each host to the static address (a private address with
# gateway.scheme = internal). The address does not change while the root
# "cloud" exists, so the cluster needs no DNS controller.
resource "google_dns_record_set" "hosts" {
  for_each = local.dns_enabled ? toset(var.hosts) : toset([])

  project      = local.dns_project
  managed_zone = module.inputs.dns.managed_zone
  name         = "${each.value}."
  type         = "A"
  ttl          = 300
  rrdatas      = [local.gateway_address]

  lifecycle {
    precondition {
      condition     = endswith("${each.value}.", data.google_dns_managed_zone.this[0].dns_name)
      error_message = "The host ${each.value} is not in the DNS zone ${module.inputs.dns.managed_zone} (${data.google_dns_managed_zone.this[0].dns_name})."
    }
  }
}
