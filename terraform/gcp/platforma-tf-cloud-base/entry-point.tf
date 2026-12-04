# =============================================================================
# Entry point: address and TLS certificate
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
#   Certificate Manager, and its DNS authorizations.
# The address allow-list (Cloud Armor) is in entry-point-allow-list.tf. The
# DNS zone and the records of the hosts are in dns.tf.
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
# TLS certificate (tls.mode = managed)
# -----------------------------------------------------------------------------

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
