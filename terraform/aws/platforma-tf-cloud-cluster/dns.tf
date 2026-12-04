# =============================================================================
# external-dns: the DNS records of the hosts
# =============================================================================
# external-dns reads the HTTPRoutes and the GRPCRoutes of the Gateway and
# writes a DNS record for each host in the Route 53 zone of
# platforma-tf-cloud-base. It exists only when the installation has a zone.
# It also writes a TXT record for each record: the owner ID (the cluster name)
# in it shows which records belong to this cluster. The destroy-time cleanup
# (cleanup.tf) waits until these records are gone.
# =============================================================================

resource "helm_release" "external_dns" {
  count = module.inputs.components.external_dns.install && local.dns_enabled ? 1 : 0

  name       = "external-dns"
  namespace  = local.controllers.external_dns.namespace
  repository = module.inputs.components.external_dns.repository
  chart      = "external-dns"
  version    = local.versions.external_dns
  wait       = true
  timeout    = local.helm_timeout_seconds

  values = [yamlencode({
    provider = { name = "aws" }
    # A pod cannot read IMDS (the nodes have the IMDS hop limit 1), so the controller gets the
    # region from its values.
    env            = [{ name = "AWS_DEFAULT_REGION", value = local.region }]
    serviceAccount = local.service_accounts.external_dns
    sources        = ["gateway-httproute", "gateway-grpcroute"]
    # Only the zone of the installation.
    domainFilters = [local.infra.gateway.dns.zone_name]
    extraArgs     = ["--zone-id-filter=${local.infra.gateway.dns.zone_id}"]
    # sync: external-dns also deletes the records of a removed route.
    policy     = "sync"
    registry   = "txt"
    txtOwnerId = local.cluster.name
    txtPrefix  = "extdns-"
  })]
}
