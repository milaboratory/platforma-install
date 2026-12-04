# =============================================================================
# Shared values of the module
# =============================================================================
# This file holds the values that many files read, and the mapping of the
# node pools to cluster_config. A value that only one file reads is in that
# file.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Contract
  # ---------------------------------------------------------------------------
  # The contract version of the output cluster_config. It is not an input: it
  # tells platforma-tf-services-cluster which shape of cluster_config this
  # module writes. Change it only together with that shape.
  contract_version = 1

  # The version of the hand-off that this module accepts: the same number as
  # local.cloud_infra_version of platforma-tf-cloud-base. Change both together.
  accepted_cloud_infra_version = 1

  # ---------------------------------------------------------------------------
  # Hand-off from platforma-tf-cloud-base
  # ---------------------------------------------------------------------------
  # Short names for the parts of the hand-off that many files read.
  infra      = var.platforma_infrastructure
  namespaces = local.infra.namespaces
  labels     = local.infra.labels

  # ---------------------------------------------------------------------------
  # Kubernetes labels
  # ---------------------------------------------------------------------------
  # The labels of the Kubernetes objects of this module: the gateway namespace,
  # the Gateway, the StorageClasses and the workspace PersistentVolumes. The
  # cloud-agnostic modules use the same labels.
  kubernetes_labels = {
    "app.kubernetes.io/part-of"    = "platforma"
    "app.kubernetes.io/managed-by" = "terraform"
  }

  # ---------------------------------------------------------------------------
  # Job pools for cluster_config
  # ---------------------------------------------------------------------------
  # The job pools in the form of cluster_config.node_pools. gpu is in the
  # hand-off only when it has node groups.
  pools = local.infra.node_pools

  job_pools = {
    for k in ["ui", "batch", "gpu"] : k => {
      node_selector = local.pools[k].node_selector
      tolerations   = local.pools[k].tolerations
      node_groups = [for g in local.pools[k].node_groups : merge(
        {
          # The name is the value of the label platforma.bio/node-group of the
          # nodes. platforma-tf-cloud-base sets the label to the name of the
          # node group.
          name     = g.name
          max_size = g.max_size
          allocatable = {
            cpu        = g.allocatable.cpu
            memory_gib = g.allocatable.memory_gib
          }
        },
        k == "gpu" ? {
          gpu_memory_gib = g.gpu.gpu_memory_gib
          gpus_per_node  = g.gpu.gpus_per_node
        } : {}
      )]
      # The quota of the queue of the pool, from the input node_pools of
      # platforma-tf-cloud-base. null = the capacity of the node groups of the
      # pool (max_size x allocatable).
      quota = local.pools[k].quota
    } if contains(keys(local.pools), k)
  }
}
