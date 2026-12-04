# =============================================================================
# Outputs
# =============================================================================
# cluster_config is the input of platforma-tf-services-cluster. The root
# "cluster" gives it to that module directly.
# =============================================================================

output "cluster_config" {
  description = "The input cluster_config of platforma-tf-services-cluster. Plain data: a JSON round trip does not change it."

  value = {
    contract_version = local.contract_version
    namespaces       = local.namespaces

    node_pools = merge(
      {
        backend = {
          node_selector = local.pools["backend"].node_selector
          tolerations   = local.pools["backend"].tolerations
        }
      },
      local.job_pools,
    )

    # GKE has the cluster autoscaler and the ProvisioningRequest API built in.
    # The two classes are copied one by one: the hand-off has the type `any`,
    # and cluster_config must have exactly these keys.
    autoscaling = {
      enabled = true
      provisioning_request = {
        cpu = local.infra.autoscaling.provisioning_request.cpu
        gpu = local.infra.autoscaling.provisioning_request.gpu
      }
    }

    cloud_values = {
      # The owner of the workspace. One source: the input run_as of
      # platforma-tf-cloud-base.
      run_as = {
        user  = local.infra.run_as.user
        group = local.infra.run_as.group
      }

      # The annotations of the jobs ServiceAccount come from the hand-off.
      # platforma-tf-cloud-base gives none: the jobs have no Google service account.
      jobs = {
        service_account = {
          create      = true
          name        = local.infra.identity.jobs.service_account
          annotations = local.infra.identity.jobs.annotations
        }
      }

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
        service_account = {
          create      = true
          name        = local.infra.identity.backend.service_account
          annotations = local.infra.identity.backend.annotations
        }
        allocatable = {
          cpu        = local.pools["backend"].node_groups[0].allocatable.cpu
          memory_gib = local.pools["backend"].node_groups[0].allocatable.memory_gib
        }
      }

      # One entry point for each host: a route to the listener of the host (see gateway.tf).
      network = {
        hosts = local.gateway_infra.hosts
        entry_points = [
          for h in local.gateway_infra.hosts : {
            host = h
            gateway = {
              name           = module.inputs.names.gateway.name
              namespace      = module.inputs.names.gateway.namespace
              section_name   = local.listener_names[h]
              implementation = "gke-gateway"
            }
          }
        ]
        # The Cloud Armor security policy of the entry point (gateway.allowed_cidrs of
        # platforma-tf-cloud-base). null = no policy.
        backend_security_policy = local.gateway_infra.security_policy
      }

      # The module makes no decision about the CA bundle: null = the default of
      # platforma-tf-services (the system bundle of the image).
      ca_bundle = null

      volumes = {
        database = {
          storage_class = kubernetes_storage_class_v1.pd["database"].metadata[0].name
          volume_name   = local.database_volume_name
        }
        logs = {
          storage_class = kubernetes_storage_class_v1.pd["logs"].metadata[0].name
          volume_name   = ""
        }
        workspace = {
          storage_class = kubernetes_storage_class_v1.workspace.metadata[0].name
          # One PersistentVolume binds to one claim. With one namespace the name is exact; with
          # more namespaces the claim of each instance binds to a free PersistentVolume of the class.
          volume_name = length(local.namespaces) == 1 ? kubernetes_persistent_volume_v1.workspace[local.namespaces[0]].metadata[0].name : ""
        }
        # The name comes from the input, not from the resource: the scratch
        # StorageClass exists only when scratch is enabled, and the name is in
        # cluster_config also when it is not.
        scratch = {
          enabled       = local.disks.scratch.enabled
          storage_class = module.inputs.names.storage_classes.scratch
          min_size      = local.disks.scratch.min_size
          max_size      = local.disks.scratch.max_size
        }
      }

      primary_storage = local.infra.storage.primary
    }
  }

  # The next module uses the Gateway and the StorageClasses at once. They must
  # exist first, although the value does not read all of them.
  depends_on = [kubernetes_manifest.gateway, kubernetes_storage_class_v1.pd, kubernetes_persistent_volume_v1.database_kept]
}

output "workspace_volumes" {
  description = "The static NFS PersistentVolumes of the workspace, by namespace."
  value       = { for ns, v in kubernetes_persistent_volume_v1.workspace : ns => v.metadata[0].name }
}
