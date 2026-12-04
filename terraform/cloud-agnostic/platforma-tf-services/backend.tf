# =============================================================================
# The backend service: the chart platforma-backend
# =============================================================================
# One Helm release in the namespace of the instance. Its name (backend_service.release_name)
# names the objects of the instance, so one namespace can hold several
# instances with different release names. The namespace and the
# Secrets must exist before the apply. The chart creates the namespace objects
# of the backend: the Deployment, the Services, the PersistentVolumeClaims,
# the LocalQueues, the job templates, the ServiceAccounts, the Role, the
# routes or the Ingresses, and the cleanup CronJob.
# The values of the chart come from chart-values.tf.
# =============================================================================

locals {
  # The source of the chart:
  #   - an OCI or HTTP(S) repository: the default (inputs/variables.tf), or a
  #     mirror;
  #   - a local directory that holds the chart directory platforma-backend,
  #     for example helm/charts of a checkout of platforma-install. Use it for
  #     an install machine with no internet access.
  # Helm cannot select a version in a directory, so a precondition checks
  # Chart.yaml.
  chart_source    = module.inputs.backend_service.chart_repository
  chart_is_remote = can(regex("^(oci|https?)://", local.chart_source))
  chart_local_dir = "${trimsuffix(local.chart_source, "/")}/${local.chart_name}"
}

resource "helm_release" "platforma_backend" {
  name       = module.inputs.backend_service.release_name
  namespace  = var.namespace
  repository = local.chart_is_remote ? local.chart_source : null
  chart      = local.chart_is_remote ? local.chart_name : local.chart_local_dir
  version    = local.chart_is_remote ? local.versions.platforma_backend_chart : null

  # The namespace exists before the install. Thus write rights in the
  # namespace are enough, and the module needs no cluster rights.
  create_namespace = false

  # wait: Terraform waits until the objects of the release are ready, for
  # example the backend pod. Then the outputs show a backend that works.
  # atomic and cleanup_on_fail: if the backend is not ready in time, Helm rolls
  # the release back. Then the release does not stay in a failed state.
  # timeout: 900 seconds. The first start creates the volumes and pulls the
  # backend image. These steps can take several minutes.
  atomic          = true
  wait            = true
  cleanup_on_fail = true
  timeout         = 900

  values = [local.chart_values_yaml]

  lifecycle {
    # The infrastructure prepares each namespace in infrastructure.namespaces
    # for Platforma. The release must go into one of these namespaces.
    precondition {
      condition     = contains(module.inputs.infrastructure.namespaces, var.namespace)
      error_message = "namespace: \"${var.namespace}\" is not in infrastructure.namespaces ${jsonencode(module.inputs.infrastructure.namespaces)}. Use a namespace that the infrastructure prepared."
    }

    # A local chart directory has no version selection. This check makes sure
    # that the directory holds the pinned version of the chart.
    precondition {
      condition = local.chart_is_remote || try(
        yamldecode(file("${local.chart_local_dir}/Chart.yaml")).version == local.versions.platforma_backend_chart,
        false,
      )
      error_message = "backend_service.chart_repository: the chart directory must hold the chart platforma-backend version ${local.versions.platforma_backend_chart} (${local.chart_local_dir}/Chart.yaml)."
    }

    # The resources of the backend pod: see backend-resources.tf.
    precondition {
      condition     = length(local.backend_unreadable_quantities) == 0
      error_message = "backend_service.backend.resources: these values are not readable: ${join(", ", local.backend_unreadable_quantities)}. Write CPU as cores (\"8\", \"7.5\") or millicores (\"7500m\"), and memory as bytes, with a suffix Ki, Mi, Gi, Ti, Pi, Ei, m, k, M, G, T, P, E, or with an exponent (\"32Gi\", \"30G\", \"3e10\")."
    }
    precondition {
      condition     = length(local.backend_quantities_above_allocatable) == 0
      error_message = "backend_service.backend.resources: these values are larger than the allocatable of the backend node (infrastructure.backend.allocatable: ${try(local.backend_allocatable.cpu, "-")} CPU, ${try(local.backend_allocatable.memory_gib, "-")} GiB): ${join(", ", local.backend_quantities_above_allocatable)}. The pod cannot start on that node. Set smaller values, or remove backend_service.backend.resources: then the pod gets the allocatable."
    }
  }
}
