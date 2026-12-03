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
  #   - an OCI or HTTP(S) repository: the default
  #     oci://ghcr.io/milaboratory/platforma-install, or a mirror;
  #   - a local directory that holds the chart directory platforma-backend,
  #     for example helm/charts of a checkout of platforma-install. Use it for
  #     an install machine with no internet access.
  # Helm cannot select a version in a directory, so a precondition checks
  # Chart.yaml.
  chart_source    = module.inputs.backend_service.chart_repository
  chart_is_remote = can(regex("^(oci|https?)://", local.chart_source))
  chart_local_dir = "${trimsuffix(local.chart_source, "/")}/${local.chart_name}"
}

# -----------------------------------------------------------------------------
# The resources of the backend pod
# -----------------------------------------------------------------------------
# The backend pod gets requests = limits. When the administrator does not set
# backend_service.backend.resources, the value comes from the infrastructure:
#   - infrastructure.backend.allocatable is set: the CPU and the memory that the
#     pod can use on its node. Thus the backend uses all of its node.
#   - allocatable is null (for example, infrastructure that is written by
#     hand): 8 CPU and 32Gi, the default of the chart.
# When the administrator sets only requests or only limits, the other one gets
# the same value.
#
# An explicit value larger than the allocatable never starts the pod: the
# scheduler finds no node for it. Thus the precondition of the release stops
# the plan. To compare the values, the code below changes the Kubernetes
# quantities to numbers.
# -----------------------------------------------------------------------------

locals {
  backend_allocatable = module.inputs.infrastructure.backend.allocatable

  backend_default_resources = tomap(local.backend_allocatable != null ? {
    cpu    = tostring(local.backend_allocatable.cpu)
    memory = "${local.backend_allocatable.memory_gib}Gi"
    } : {
    cpu    = "8"
    memory = "32Gi"
  })

  # null when the administrator did not set the value.
  backend_explicit_resources = module.inputs.backend_service.backend.resources
  backend_resources_explicit = local.backend_explicit_resources == null ? false : (
    local.backend_explicit_resources.requests != null || local.backend_explicit_resources.limits != null
  )

  # The value that goes to the chart (chart-values.tf).
  backend_resources = local.backend_resources_explicit ? {
    requests = coalesce(local.backend_explicit_resources.requests, local.backend_explicit_resources.limits)
    limits   = coalesce(local.backend_explicit_resources.limits, local.backend_explicit_resources.requests)
    } : {
    requests = local.backend_default_resources
    limits   = local.backend_default_resources
  }

  # ---------------------------------------------------------------------------
  # Kubernetes quantities as numbers
  # ---------------------------------------------------------------------------
  # CPU: cores ("8", "7.5") or millicores with the suffix m ("7500m").
  # Memory: bytes ("34359738368"), or a number with a binary suffix (Ki, Mi,
  # Gi, Ti, Pi, Ei: powers of 1024) or a decimal suffix (k, M, G, T, P, E:
  # powers of 1000). For example "32Gi", "32768Mi", "30G".
  # The memory unit group can be empty: then the unit is "" (bytes).
  # Other forms (for example "1e3") are not supported. A value that does not
  # match is "not readable", and it stops the plan.
  cpu_quantity_pattern    = "^([0-9]+(?:\\.[0-9]+)?)(m?)$"
  memory_quantity_pattern = "^([0-9]+(?:\\.[0-9]+)?)([KMGTPE]i|[kMGTPE]|)$"
  memory_unit_bytes = {
    "" = 1
    k  = 1000
    M  = pow(1000, 2)
    G  = pow(1000, 3)
    T  = pow(1000, 4)
    P  = pow(1000, 5)
    E  = pow(1000, 6)
    Ki = 1024
    Mi = pow(1024, 2)
    Gi = pow(1024, 3)
    Ti = pow(1024, 4)
    Pi = pow(1024, 5)
    Ei = pow(1024, 6)
  }

  # The explicit quantities to check, for example { "requests.cpu" = "8" }.
  # The check occurs only when the infrastructure gives the allocatable. A key
  # that the administrator did not set is not in the map.
  backend_cpu_quantities = local.backend_resources_explicit && local.backend_allocatable != null ? {
    for kind in ["requests", "limits"] : "${kind}.cpu" => local.backend_resources[kind]["cpu"]
    if lookup(local.backend_resources[kind], "cpu", null) != null
  } : {}
  backend_memory_quantities = local.backend_resources_explicit && local.backend_allocatable != null ? {
    for kind in ["requests", "limits"] : "${kind}.memory" => local.backend_resources[kind]["memory"]
    if lookup(local.backend_resources[kind], "memory", null) != null
  } : {}

  # The quantities as numbers: CPU in cores, memory in bytes. null: not readable.
  backend_cpu_cores = {
    for k, q in local.backend_cpu_quantities : k => try(
      tonumber(regex(local.cpu_quantity_pattern, q)[0]) / (regex(local.cpu_quantity_pattern, q)[1] == "m" ? 1000 : 1),
      null,
    )
  }
  backend_memory_bytes = {
    for k, q in local.backend_memory_quantities : k => try(
      tonumber(regex(local.memory_quantity_pattern, q)[0]) * local.memory_unit_bytes[regex(local.memory_quantity_pattern, q)[1]],
      null,
    )
  }

  # The quantities that are not readable, and the quantities that are larger
  # than the allocatable. Each item names the key and the value.
  # Terraform evaluates both sides of && also when the left side is false.
  # Thus the conditions use "n == null ? false : ..." to skip a null value.
  backend_unreadable_quantities = concat(
    [for k, n in local.backend_cpu_cores : "${k} = \"${local.backend_cpu_quantities[k]}\"" if n == null],
    [for k, n in local.backend_memory_bytes : "${k} = \"${local.backend_memory_quantities[k]}\"" if n == null],
  )
  backend_quantities_above_allocatable = local.backend_allocatable == null ? [] : concat(
    [for k, n in local.backend_cpu_cores : "${k} = \"${local.backend_cpu_quantities[k]}\"" if n == null ? false : n > local.backend_allocatable.cpu],
    [for k, n in local.backend_memory_bytes : "${k} = \"${local.backend_memory_quantities[k]}\"" if n == null ? false : n > local.backend_allocatable.memory_gib * pow(1024, 3)],
  )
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

    # The resources of the backend pod: see the top of this file.
    precondition {
      condition     = length(local.backend_unreadable_quantities) == 0
      error_message = "backend_service.backend.resources: these values are not readable: ${join(", ", local.backend_unreadable_quantities)}. Write CPU as cores (\"8\", \"7.5\") or millicores (\"7500m\"), and memory as bytes or with a suffix Ki, Mi, Gi, Ti, k, M, G, T (\"32Gi\", \"30G\")."
    }
    precondition {
      condition     = length(local.backend_quantities_above_allocatable) == 0
      error_message = "backend_service.backend.resources: these values are larger than the allocatable of the backend node (infrastructure.backend.allocatable: ${try(local.backend_allocatable.cpu, "-")} CPU, ${try(local.backend_allocatable.memory_gib, "-")} GiB): ${join(", ", local.backend_quantities_above_allocatable)}. The pod cannot start on that node. Set smaller values, or remove backend_service.backend.resources: then the pod gets the allocatable."
    }
  }
}
