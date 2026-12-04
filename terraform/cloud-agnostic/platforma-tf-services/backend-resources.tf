# =============================================================================
# The resources of the backend pod
# =============================================================================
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
# =============================================================================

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
  # Memory: bytes ("34359738368"), a number with a binary suffix (Ki, Mi, Gi,
  # Ti, Pi, Ei: powers of 1024), a decimal suffix (m: 1/1000; k, M, G, T, P, E:
  # powers of 1000) or a decimal exponent (e or E and a number: a power of 10). For
  # example "32Gi", "32768Mi", "30G", "3e10". These are the forms of a
  # Kubernetes quantity. The memory unit group can be empty: then the unit is
  # "" (bytes). A value that does not match is "not readable", and it stops the
  # plan.
  cpu_quantity_pattern    = "^([0-9]+(?:\\.[0-9]+)?)(m?)$"
  memory_quantity_pattern = "^([0-9]+(?:\\.[0-9]+)?)([KMGTPE]i|[mkMGTPE]|[eE][0-9]+|)$"
  memory_unit_bytes = {
    "" = 1
    m  = 0.001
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
      tonumber(regex(local.memory_quantity_pattern, q)[0]) * (
        can(regex("^[eE][0-9]+$", regex(local.memory_quantity_pattern, q)[1]))
        ? pow(10, tonumber(substr(regex(local.memory_quantity_pattern, q)[1], 1, -1)))
        : local.memory_unit_bytes[regex(local.memory_quantity_pattern, q)[1]]
      ),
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
