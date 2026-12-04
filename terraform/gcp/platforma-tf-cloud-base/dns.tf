# =============================================================================
# DNS: the zone of the hosts and their records (dns.managed_zone)
# =============================================================================
# The module reads the Cloud DNS zone of the hosts. The TLS certificate
# (entry-point.tf) and the checks (checks.tf) also read it.
# =============================================================================

# The Cloud DNS zone of the hosts. The checks read its visibility (checks.tf).
data "google_dns_managed_zone" "this" {
  count   = local.dns_enabled ? 1 : 0
  project = local.dns_project
  name    = module.inputs.dns.managed_zone
}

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
