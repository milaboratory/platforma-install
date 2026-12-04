# =============================================================================
# Output cluster_config: the input of platforma-tf-services-cluster
# =============================================================================
# The same keys for each cloud. Plain data, no credentials.
# =============================================================================

# =============================================================================
# Values that only the output uses
# =============================================================================

locals {
  pools = local.infra.node_pools

  # The job pools of the installation: each of ui, batch and gpu that node_pools holds
  # (gpu only with GPU node groups).
  job_pool_names = [for p in ["ui", "batch", "gpu"] : p if contains(keys(local.pools), p)]

  # Each job pool: how to put a pod on its nodes, its node groups and the quota of its queue.
  # A node group gives name, max_size and allocatable; a GPU node group also gives
  # gpu_memory_gib and gpus_per_node (from gpu of the hand-off).
  job_pools = {
    for p in local.job_pool_names : p => {
      node_selector = local.pools[p].node_selector
      tolerations   = local.pools[p].tolerations
      node_groups = [
        for g in local.pools[p].node_groups : merge(
          {
            name        = g.name
            max_size    = g.max_size
            allocatable = { cpu = g.allocatable.cpu, memory_gib = g.allocatable.memory_gib }
          },
          p == "gpu" ? { gpu_memory_gib = g.gpu.gpu_memory_gib, gpus_per_node = g.gpu.gpus_per_node } : {},
        )
      ]
      quota = local.pools[p].quota
    }
  }
}

# =============================================================================
# Output
# =============================================================================

output "cluster_config" {
  description = "The data of the cluster for platforma-tf-services-cluster: a strict interface of contract version 1."
  value = {
    contract_version = local.contract_version
    namespaces       = local.infra.namespaces

    node_pools = merge(
      {
        backend = {
          node_selector = local.pools.backend.node_selector
          tolerations   = local.pools.backend.tolerations
        }
      },
      local.job_pools,
    )

    # An EKS cluster of these modules always has a cluster autoscaler (this module
    # installs it, or the cluster already has it).
    autoscaling = {
      enabled              = true
      provisioning_request = local.provisioning_request
    }

    cloud_values = {
      # The owner of the workspace, from run_as of platforma-tf-cloud-base.
      run_as = { user = local.infra.run_as.user, group = local.infra.run_as.group }
      jobs   = { service_account = local.service_accounts.jobs }
      # The registries, from platforma-tf-cloud-base.
      registries = {
        default_docker_registry   = local.infra.registries.default_docker_registry
        trusted_docker_registries = local.infra.registries.trusted_docker_registries
        assets_registry_url       = local.infra.registries.assets_registry_url
        # The cache of the backend image, "" when it is off. platforma-tf-services uses
        # it when the administrator gives no backend image.
        backend_image_repository = local.infra.registries.backend_image_repository
      }
      # allocatable: what the backend pod can use on its node, from platforma-tf-cloud-base.
      # Without explicit resources, platforma-tf-services gives the pod this value.
      backend = {
        service_account = local.service_accounts.backend
        allocatable = {
          cpu        = local.pools.backend.node_groups[0].allocatable.cpu
          memory_gib = local.pools.backend.node_groups[0].allocatable.memory_gib
        }
      }
      # One entry point for each host: a route to the Gateway listener of that host.
      network = {
        hosts = local.hosts
        entry_points = [
          for h in local.hosts : {
            host = h
            gateway = {
              name           = module.inputs.names.gateway.name
              namespace      = module.inputs.names.gateway.namespace
              section_name   = local.listener_names[h]
              implementation = "aws-load-balancer-controller"
            }
          }
        ]
      }
      # The module makes no decision about the CA bundle: null = the default of
      # platforma-tf-services (the system bundle of the image).
      ca_bundle = null
      volumes = {
        database  = { storage_class = kubernetes_storage_class_v1.ebs["database"].metadata[0].name, volume_name = local.database_volume_name }
        logs      = { storage_class = kubernetes_storage_class_v1.ebs["logs"].metadata[0].name, volume_name = "" }
        workspace = { storage_class = kubernetes_storage_class_v1.workspace.metadata[0].name, volume_name = "" }
        # Scratch is opt-in. This module creates the scratch StorageClass, so scratch is on.
        scratch = {
          enabled       = true
          storage_class = kubernetes_storage_class_v1.ebs["scratch"].metadata[0].name
          # The smallest volume that gives the IOPS of the StorageClass, from platforma-tf-cloud-base.
          min_size = local.disks.scratch.min_size
          max_size = local.disks.scratch.max_size
        }
      }
      primary_storage = {
        s3 = {
          bucket = local.infra.storage.primary.s3.bucket
          region = local.infra.storage.primary.s3.region
          prefix = local.infra.storage.primary.s3.prefix
          # endpoint, external_endpoint and data_integrity_checks: the module makes no
          # decision about them, so platforma-tf-services applies its defaults (the endpoint of
          # AWS S3, checks on).
          # The secret names are a decision of this module: empty names = no Secret, the
          # backend uses its cloud identity (IRSA, the role of identity.backend). The keys of an
          # empty Secret are not used: platforma-tf-services applies its defaults.
          secret = {
            access_key = { name = "" }
            secret_key = { name = "" }
          }
        }
      }
    }
  }

  depends_on = [
    helm_release.gateway,
    helm_release.cluster_autoscaler,
    helm_release.external_dns,
    kubernetes_persistent_volume_v1.database_kept,
  ]
}
