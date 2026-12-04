# =============================================================================
# Gateway: the entry point of Platforma
# =============================================================================
# The users (Desktop App) reach Platforma through one ALB (Application Load
# Balancer). The flow, in the order of the resources in this file:
#   1. The Gateway API CRDs add the Gateway kinds to the Kubernetes API.
#   2. The AWS Load Balancer Controller implements the Gateway API on AWS: it
#      creates the ALB for a Gateway.
#   3. The Gateway: one listener for each host of Platforma, routes only from
#      the namespaces of the instances.
#
# The listeners are HTTPS:443 with the ACM certificates of platforma-tf-cloud-base. The ALB has one
# HTTPS listener for all of them and selects the certificate by the host (SNI). Without a
# certificate they are HTTP:80 (test only: the Desktop App requires TLS, and the ALB sends
# gRPC only on an HTTPS listener).
#
# The ALB idle timeout comes from gateway.idle_timeout_seconds of platforma-tf-cloud-base.
# =============================================================================

# =============================================================================
# 1. Gateway API CRDs v1.6.0, standard channel
# =============================================================================
# EKS has no Gateway API CRDs. Platforma needs v1.5.0 or later. The module installs v1.6.0, the
# version that the AWS Load Balancer Controller 3.6 is built for. A local chart holds the upstream
# standard-install.yaml unchanged. With gateway_api_crds.install = false, the cluster must have
# v1.5.0 or later already.

resource "helm_release" "gateway_api_crds" {
  count = module.inputs.components.gateway_api_crds.install ? 1 : 0

  name      = "gateway-api-crds"
  namespace = local.system_namespace
  chart     = "${path.module}/charts/gateway-api-crds"
}

# =============================================================================
# 2. AWS Load Balancer Controller: the Gateway implementation and the load balancer
# =============================================================================

resource "helm_release" "load_balancer_controller" {
  count = module.inputs.components.load_balancer_controller.install ? 1 : 0

  name       = "aws-load-balancer-controller"
  namespace  = local.controllers.load_balancer_controller.namespace
  repository = module.inputs.components.load_balancer_controller.repository
  chart      = "aws-load-balancer-controller"
  version    = local.versions.load_balancer_controller
  wait       = true
  timeout    = local.helm_timeout_seconds

  values = [yamlencode({
    clusterName = local.cluster.name
    # A pod cannot read IMDS (the nodes have the IMDS hop limit 1), so the controller gets the
    # region from its values.
    region         = local.region
    vpcId          = local.infra.network.vpc_id
    serviceAccount = local.service_accounts.load_balancer_controller
    defaultTags    = local.component_tags["entry-point"]
    # Only the Gateway: no mutation of Services of type LoadBalancer.
    enableServiceMutatorWebhook = false
    # The ALB implementation of the Gateway API is on. The NLB implementation is off.
    controllerConfig = {
      featureGates = {
        ALBGatewayAPI = true
        NLBGatewayAPI = false
      }
    }
  })]

  # The controller turns on its Gateway API support when the CRDs exist at its start.
  depends_on = [helm_release.gateway_api_crds]
}

# =============================================================================
# 3. The Gateway
# =============================================================================

locals {
  hosts = local.infra.gateway.hosts

  # A listener has at most one hostname, so the Gateway has one listener for each host. The name of
  # the listener of a host is "<section_name>-<first 8 hex characters of sha1(host)>". The name
  # does not change when you add or remove other hosts or change their order. A host can start
  # with "*", so the host itself is not a valid listener name.
  # The GCP module uses the same rule: keep both the same.
  # No host (test only): one listener without hostname, with the name section_name. It gets no
  # entry point: an entry point needs a host.
  listener_names = {
    for h in local.hosts : h => "${module.inputs.names.gateway.section_name}-${substr(sha1(h), 0, 8)}"
  }

  listeners = length(local.hosts) == 0 ? [{ name = module.inputs.names.gateway.section_name, hostname = "" }] : [
    for h in local.hosts : { name = local.listener_names[h], hostname = h }
  ]

  # gateway.scheme of the hand-off is external or internal. An internal load balancer is in the
  # private subnets. An external load balancer is in the public subnets.
  gateway_subnets = local.infra.gateway.scheme == "internal" ? local.infra.network.private_subnet_ids : local.infra.network.public_subnet_ids
}

resource "kubernetes_namespace_v1" "gateway" {
  metadata {
    name   = module.inputs.names.gateway.namespace
    labels = local.kubernetes_labels
  }
}

# The local chart charts/platforma-gateway holds the GatewayClass, the LoadBalancerConfiguration
# (the settings of the ALB) and the Gateway. They get the Kubernetes labels of the module. A Helm
# chart can hold objects of CRDs that the same apply installs.
resource "helm_release" "gateway" {
  name      = "platforma-gateway"
  namespace = kubernetes_namespace_v1.gateway.metadata[0].name
  chart     = "${path.module}/charts/platforma-gateway"
  wait      = true
  timeout   = local.helm_timeout_seconds

  values = [yamlencode({
    gatewayClassName = module.inputs.names.gateway.class_name
    labels           = local.kubernetes_labels
    gateway = {
      name = module.inputs.names.gateway.name
    }
    listener = {
      protocol = local.tls_enabled ? "HTTPS" : "HTTP"
      port     = local.tls_enabled ? 443 : 80
    }
    listeners  = local.listeners
    namespaces = local.infra.namespaces
    loadBalancer = {
      name = "${local.infra.name}-gw"
      # The ALB scheme of the AWS Load Balancer Controller: internet-facing or internal.
      scheme         = local.infra.gateway.scheme == "external" ? "internet-facing" : "internal"
      subnets        = local.gateway_subnets
      securityGroups = [local.infra.gateway.security_group_id]
      # The first certificate of the hand-off is the default certificate of the HTTPS listener.
      certificateArn = local.tls_enabled ? local.infra.gateway.tls.certificates[0] : ""
      # More certificates of the HTTPS listener. The ALB selects one by the host (SNI).
      additionalCertificateArns = local.tls_enabled ? slice(local.infra.gateway.tls.certificates, 1, length(local.infra.gateway.tls.certificates)) : []
      # The ALB idle timeout is above the longest pause in a gRPC stream (at least 300 s).
      idleTimeoutSeconds = local.infra.gateway.idle_timeout_seconds
      tags               = local.component_tags["entry-point"]
    }
  })]

  # Destroy order: this release (the Gateway) first, then the cleanup waits until the controller
  # deletes the load balancer, then the controller goes.
  depends_on = [
    helm_release.load_balancer_controller,
    helm_release.gateway_api_crds,
    terraform_data.destroy_cleanup,
  ]
}
