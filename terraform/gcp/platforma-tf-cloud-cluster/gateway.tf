# =============================================================================
# Entry point: the Gateway
# =============================================================================
# The namespace of the Gateway (default platforma-gateway) and a GKE Gateway in
# it. GKE gives the Gateway API CRDs (gateway_api_config of the cluster) and
# the Gateway controller. The controller creates the load balancer on the
# static address of platforma-tf-cloud-base:
# - class gke-l7-global-external-managed: a global external Application Load
#   Balancer;
# - class gke-l7-rilb: a regional internal Application Load Balancer (private
#   address only).
# The listeners are the same for both classes. For gke-l7-rilb the
# certificates are regional (platforma-tf-cloud-base makes or names them).
# =============================================================================

locals {
  gateway_infra = local.infra.gateway
  gateway_tls   = local.gateway_infra.tls
  tls_enabled   = local.gateway_tls.mode != "none"

  # The Gateway has a listener for the hosts of Platforma only. A listener has
  # at most one hostname, so the Gateway has one listener for each host. The
  # name of the listener of a host is
  # "<section_name>-<first 8 hex characters of sha1(host)>". The name does not
  # change when you add or remove other hosts or change their order. A host can
  # start with "*", so the host itself is not a valid listener name. The entry
  # point of each host names its listener in section_name.
  # No host: only with tls.mode = none (tests; platforma-tf-cloud-base refuses
  # it in other modes). Then the Gateway has one listener without hostname,
  # with the name gateway.section_name. It gets no entry point: an entry point
  # needs a host.
  # The cloud-cluster module of the other cloud uses the same rule: keep both
  # the same.
  listener_names = {
    for h in local.gateway_infra.hosts : h => "${module.inputs.names.gateway.section_name}-${substr(sha1(h), 0, 8)}"
  }

  listener_hosts = length(local.gateway_infra.hosts) == 0 ? { (module.inputs.names.gateway.section_name) = null } : {
    for h, name in local.listener_names : name => h
  }

  # The global external load balancer takes Certificate Manager certificates
  # only through a certificate map (the Gateway annotation
  # networking.gke.io/certmap), not in a listener option. A hand-written
  # platforma_infrastructure can omit certificate_map.
  certificate_map = try(local.gateway_tls.certificate_map, null)
  use_certmap     = local.gateway_tls.mode == "managed" && local.gateway_infra.class_name == "gke-l7-global-external-managed"

  # The TLS part of each listener. The load balancer ends TLS ("Terminate").
  # The listener option names the certificates (tls.certificates): pre-shared
  # SSL certificates (mode existing), or Certificate Manager certificates (mode
  # managed, class gke-l7-rilb). No TLS part without TLS, or with a
  # certificate map.
  listener_tls = !local.tls_enabled || local.use_certmap ? {} : {
    tls = {
      mode = "Terminate"
      options = {
        (local.gateway_tls.mode == "existing" ? "networking.gke.io/pre-shared-certs" : "networking.gke.io/cert-manager-certs") = join(",", local.gateway_tls.certificates)
      }
    }
  }

  listeners = [
    for name, host in local.listener_hosts : merge(
      {
        name     = name
        protocol = local.tls_enabled ? "HTTPS" : "HTTP"
        port     = local.tls_enabled ? 443 : 80
        # The listener accepts routes from the namespaces of the instances.
        allowedRoutes = {
          namespaces = {
            from = "Selector"
            selector = {
              matchExpressions = [{
                key      = "kubernetes.io/metadata.name"
                operator = "In"
                values   = local.namespaces
              }]
            }
          }
        }
      },
      host == null ? {} : { hostname = host },
      local.listener_tls,
    )
  ]
}

# The destroy order: the Gateway and its namespace depend on the cleanup
# (cleanup.tf), so Terraform destroys them before the cleanup runs.
resource "kubernetes_namespace_v1" "gateway" {
  metadata {
    name   = module.inputs.names.gateway.namespace
    labels = local.kubernetes_labels
  }

  depends_on = [terraform_data.destroy_cleanup]
}

# The Gateway is a kubernetes_manifest: GKE installs the Gateway API CRDs with
# the cluster, so the CRD exists at plan. GKE needs some minutes to create or
# delete the load balancer, so the timeouts are 20 minutes.
resource "kubernetes_manifest" "gateway" {
  manifest = {
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name        = module.inputs.names.gateway.name
      namespace   = kubernetes_namespace_v1.gateway.metadata[0].name
      labels      = local.kubernetes_labels
      annotations = local.use_certmap ? { "networking.gke.io/certmap" = local.certificate_map } : {}
    }
    spec = {
      gatewayClassName = local.gateway_infra.class_name
      addresses = [{
        type  = "NamedAddress"
        value = local.gateway_infra.address_name
      }]
      listeners = local.listeners
    }
  }

  # The apply waits until the controller has programmed the load balancer.
  wait {
    condition {
      type   = "Programmed"
      status = "True"
    }
  }

  timeouts {
    create = "20m"
    update = "20m"
    delete = "20m"
  }

  # A listener without hostname takes all hosts. Accept it only in the test mode
  # tls.mode = none (a hand-written platforma_infrastructure can skip the check of
  # platforma-tf-cloud-base).
  lifecycle {
    precondition {
      condition     = length(local.gateway_infra.hosts) > 0 || !local.tls_enabled
      error_message = "platforma_infrastructure.gateway.hosts must hold at least one host. Only tls.mode = none (tests) accepts no hosts."
    }

    precondition {
      condition     = contains(["gke-l7-global-external-managed", "gke-l7-rilb"], local.gateway_infra.class_name)
      error_message = "platforma_infrastructure.gateway.class_name must be gke-l7-global-external-managed (external) or gke-l7-rilb (internal)."
    }

    precondition {
      condition     = !local.use_certmap || local.certificate_map != null
      error_message = "platforma_infrastructure.gateway.tls.certificate_map must name a certificate map: class gke-l7-global-external-managed with tls.mode = managed takes the certificate only through a map."
    }
  }

  depends_on = [terraform_data.destroy_cleanup]
}
