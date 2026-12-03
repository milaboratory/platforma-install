# =============================================================================
# Cluster autoscaler with ProvisioningRequest
# =============================================================================
# The cluster autoscaler adds a node when a pod cannot start for lack of room,
# and removes a node that is empty for some time. It changes the sizes of the
# Auto Scaling groups of the EKS node groups (auto-discovery by the cluster
# name). The node-template tags of platforma-tf-cloud-base let it scale a node
# group from zero.
#
# A running job pod must not be stopped. The job pods carry the annotation
# cluster-autoscaler.kubernetes.io/safe-to-evict=false, and the autoscaler does
# not remove a node with such a pod. No argument is necessary for this.
# =============================================================================

# The ProvisioningRequest CRD. The autoscaler chart does not install it. A local chart holds the
# CRD of the autoscaler version (local.versions.cluster_autoscaler_image) unchanged. The module
# installs it only when a ProvisioningRequest class is set.
resource "helm_release" "provisioning_request_crd" {
  count = module.inputs.components.cluster_autoscaler.install && local.provisioning_request_any ? 1 : 0

  name      = "provisioning-request-crd"
  namespace = local.system_namespace
  chart     = "${path.module}/charts/provisioning-request-crd"
}

locals {
  # The startup taint of a new GPU node, from platforma-tf-cloud-base. The node has it until its
  # GPUs are ready.
  gpu_startup_taint = try(local.infra.node_pools.gpu.startup_taint, "nvidia.com/gpu-not-ready")
}

resource "helm_release" "cluster_autoscaler" {
  count = module.inputs.components.cluster_autoscaler.install ? 1 : 0

  name       = "cluster-autoscaler"
  namespace  = local.controllers.cluster_autoscaler.namespace
  repository = module.inputs.components.cluster_autoscaler.repository
  chart      = "cluster-autoscaler"
  version    = local.versions.cluster_autoscaler
  wait       = true
  timeout    = local.helm_timeout_seconds

  values = [yamlencode({
    cloudProvider    = "aws"
    awsRegion        = local.region
    autoDiscovery    = { clusterName = local.cluster.name }
    image            = { tag = local.versions.cluster_autoscaler_image }
    fullnameOverride = "cluster-autoscaler"
    rbac = {
      serviceAccount = local.service_accounts.cluster_autoscaler
    }
    extraArgs = merge(
      {
        # Node groups that are similar (the same instance type and the same labels) get the same
        # size.
        "balance-similar-node-groups" = true
        # A new node comes from the node group that leaves the least free CPU and memory.
        "expander" = "least-waste"
        # A job node is removed only after it has had no job for 10 minutes, and not sooner than 10
        # minutes after the autoscaler added a node. The jobs of a block run come in waves: a node
        # that is idle between two waves gets the next job, so that job does not wait for a new
        # node and its image pulls. These are the defaults of the autoscaler; the module sets them
        # so that a new version of the autoscaler cannot change them.
        "scale-down-unneeded-time"   = "10m"
        "scale-down-delay-after-add" = "10m"
        # The autoscaler can remove a node with a pod that has local storage (emptyDir). Without
        # this, such a pod keeps a node for all time.
        "skip-nodes-with-local-storage" = false
        # A new GPU node has this taint until its GPU is ready. The autoscaler does not count the
        # taint as a reason that a pod cannot start there.
        "startup-taint" = local.gpu_startup_taint
      },
      local.provisioning_request_any ? {
        "enable-provisioning-requests" = true
        # The ProvisioningRequest client of the autoscaler cannot use protobuf.
        "kube-api-content-type" = "application/json"
      } : {},
    )
  })]

  depends_on = [helm_release.provisioning_request_crd]
}
