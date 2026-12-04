# =============================================================================
# GPU: the NVIDIA device plugin and the removal of the startup taint
# =============================================================================
# Only with a GPU pool. The EKS AL2023 NVIDIA image has the driver and the
# container toolkit, but no device plugin. The device plugin reports the GPUs
# of a node to Kubernetes as the resource nvidia.com/gpu.
# A new GPU node has the startup taint (local.gpu_startup_taint) until its GPUs
# are ready. gpu-node-ready removes the taint when the node reports its GPUs.
#
# The two releases do not wait for their pods. Their pods run only on GPU
# nodes, and the GPU nodes start later, when jobs need them. No other resource
# of the module needs these pods.
# =============================================================================

resource "helm_release" "nvidia_device_plugin" {
  count = local.has_gpu && module.inputs.components.nvidia_device_plugin.install ? 1 : 0

  name       = "nvidia-device-plugin"
  namespace  = local.system_namespace
  repository = module.inputs.components.nvidia_device_plugin.repository
  chart      = "nvidia-device-plugin"
  version    = local.versions.nvidia_device_plugin
  wait       = false

  values = [yamlencode({
    nodeSelector = local.infra.node_pools.gpu.node_selector
    # The default affinity of the chart selects the nodes by labels of the NVIDIA GPU feature
    # discovery. The cluster does not run it, so the nodes do not have these labels. The
    # nodeSelector of the GPU pool selects the nodes.
    affinity    = null
    tolerations = [{ operator = "Exists" }]
  })]
}

locals {
  # The startup taint of a new GPU node, from platforma-tf-cloud-base. The node has it until its
  # GPUs are ready. The autoscaler (autoscaler.tf) also reads it. The fallback is the value of
  # platforma-tf-cloud-base, for a hand-off without a GPU pool.
  gpu_startup_taint = try(local.infra.node_pools.gpu.startup_taint, "nvidia.com/gpu-not-ready")
}

resource "helm_release" "gpu_node_ready" {
  count = local.has_gpu && module.inputs.components.gpu_node_ready.install ? 1 : 0

  name      = "gpu-node-ready"
  namespace = local.system_namespace
  chart     = "${path.module}/charts/gpu-node-ready"
  wait      = false

  values = [yamlencode({
    image        = module.inputs.components.gpu_node_ready.image
    startupTaint = local.gpu_startup_taint
    nodeSelector = local.infra.node_pools.gpu.node_selector
  })]
}
