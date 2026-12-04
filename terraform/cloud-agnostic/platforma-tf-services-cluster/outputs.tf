# =============================================================================
# Outputs
# =============================================================================
# infrastructure: the input `infrastructure` of platforma-tf-services. It is
# plain data with no credentials: `terraform output -json infrastructure`
# writes the hand-off file of the root `services`.
# It holds:
#   - contract_version and the namespaces, from the input cluster_config;
#   - what the module computes or installs: the names of the queues and of
#     the priority classes, queue_statistics (whether the backend can read
#     its queues), the maximum request of one job and the placement of the
#     backend;
#   - the cloud values of cluster_config.cloud_values. The keys of an entry
#     point that are null are dropped, so that platforma-tf-services applies
#     its defaults.
# =============================================================================

output "infrastructure" {
  description = "The input `infrastructure` of platforma-tf-services, with contract_version. Write it to the hand-off file with `terraform output -json infrastructure`."

  value = {
    contract_version = module.inputs.cluster_config.contract_version
    namespaces       = module.inputs.cluster_config.namespaces

    jobs = {
      cluster_queues = {
        ui = {
          name           = local.cluster_queue_names.ui
          priority_class = local.priority_class_names.ui
        }
        batch = {
          name = local.cluster_queue_names.batch
          priority_classes = {
            low    = local.priority_class_names.low
            normal = local.priority_class_names.normal
            high   = local.priority_class_names.high
          }
        }
      }
      # true when the module gives the backend the read rights on the queues
      # (rbac.tf).
      queue_statistics = module.inputs.components.queue_statistics.enabled
      # The largest job (capacity.tf): the allocatable of one batch node group
      # (the one with the most memory), and of one GPU node group. gpu = {}
      # means no GPU jobs. The backend makes a larger request of a job smaller,
      # down to these values.
      max_request     = local.max_request
      service_account = module.inputs.cluster_config.cloud_values.jobs.service_account
    }

    registries = module.inputs.cluster_config.cloud_values.registries

    # The placement of the backend pod. null means the default pool backend of
    # the chart. An empty node_selector and empty tolerations mean shared nodes.
    backend = {
      node_selector   = local.pools.backend == null ? null : local.pools.backend.node_selector
      tolerations     = local.pools.backend == null ? null : local.tolerations.backend
      service_account = module.inputs.cluster_config.cloud_values.backend.service_account
      allocatable     = module.inputs.cluster_config.cloud_values.backend.allocatable
    }

    run_as = module.inputs.cluster_config.cloud_values.run_as
    # Each entry point has its host and exactly one of gateway and ingress. The
    # other key is null, and the output leaves it out. In ingress, tls_secret
    # can be null, and the output leaves it out too. The keys of gateway always
    # have a value: they are required, or they have a default.
    network = module.inputs.cluster_config.cloud_values.network == null ? null : {
      hosts = module.inputs.cluster_config.cloud_values.network.hosts
      entry_points = [
        for ep in module.inputs.cluster_config.cloud_values.network.entry_points : merge(
          { host = ep.host },
          ep.gateway == null ? {} : { gateway = ep.gateway },
          ep.ingress == null ? {} : { ingress = { for k, v in ep.ingress : k => v if v != null } },
        )
      ]
      backend_security_policy = module.inputs.cluster_config.cloud_values.network.backend_security_policy
    }
    ca_bundle       = module.inputs.cluster_config.cloud_values.ca_bundle
    volumes         = module.inputs.cluster_config.cloud_values.volumes
    primary_storage = module.inputs.cluster_config.cloud_values.primary_storage
  }

  # The infrastructure is ready only when the components, the queues, the
  # access rights and the checks are ready. The ClusterQueues wait for the
  # ResourceFlavors and the admission checks, and the admission checks wait for
  # the ProvisioningRequestConfigs, so the list does not name them.
  depends_on = [
    kubernetes_namespace_v1.platforma,
    helm_release.kueue,
    helm_release.appwrapper,
    kubectl_manifest.cluster_queue,
    kubectl_manifest.priority_class,
    kubectl_manifest.admission_check,
    kubernetes_cluster_role_v1.queue_reader,
    kubernetes_cluster_role_binding_v1.queue_reader,
    kubernetes_cluster_role_v1.namespace_admin,
    data.kubernetes_resources.namespace,
    data.kubernetes_resources.required_crd,
    data.kubernetes_resources.required_kueue_object,
  ]
}

output "quotas" {
  description = "The nominal quotas of the ClusterQueues for each job pool: the quota of cluster_config, or the capacity of the pool. With autoscaling.enabled = true, the capacity is max_size x allocatable of the node groups. With false, it is the room of the nodes that exist now. CPU in cores, memory in GiB."
  value       = local.quota
}

output "versions" {
  description = "The versions of the components that this release of the module pins."
  value = {
    contract_version = local.contract_version
    kueue_chart      = local.versions.kueue_chart
    kueue_image      = "${module.inputs.components.kueue.image.repository}:${local.versions.kueue_image_tag}@${local.versions.kueue_image_digest}"
    appwrapper_chart = local.versions.appwrapper_chart
    appwrapper_image = "${module.inputs.components.appwrapper.image.repository}:${local.versions.appwrapper_image_tag}@${local.versions.appwrapper_image_digest}"
  }
}
