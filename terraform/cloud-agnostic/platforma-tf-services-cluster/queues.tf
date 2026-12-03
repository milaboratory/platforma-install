# =============================================================================
# Kueue objects of Platforma
# =============================================================================
# With components.kueue.create_queues = true, the module creates these Kueue
# objects:
#   - ResourceFlavor: a set of nodes, given by node labels and tolerations.
#     The module makes one flavor for each job pool (ui, batch, gpu).
#   - ClusterQueue: a queue with a quota for each flavor and resource. Kueue
#     starts a job only when the quota of its queue has room for the job.
#     The module makes two queues: one for the UI tasks and one for the batch
#     jobs. Their names come from components.kueue.cluster_queues.
#   - cohort: a group of ClusterQueues that can lend idle quota to each other.
#     With ui_borrows_batch_quota, the two queues are in one cohort.
#   - WorkloadPriorityClass: a priority of the jobs in a queue. Their names come
#     from components.kueue.priority_classes.
#   - AdmissionCheck and ProvisioningRequestConfig: only with a class in
#     cluster_config.autoscaling.provisioning_request (see below).
#
# The Kueue webhooks validate these objects, so the objects wait for Kueue.
# The kubectl provider applies them, because their CRDs do not exist at the
# first plan, and the kubernetes provider needs the CRD at plan.
# =============================================================================

# -----------------------------------------------------------------------------
# Names
# -----------------------------------------------------------------------------
locals {
  # The names of the Kueue objects that only the cluster uses. The backend does
  # not read them. The names of the ClusterQueues and the priority classes come
  # from the input (locals.tf).
  flavor_names = {
    ui    = "platforma-ui-flavor"
    batch = "platforma-batch-flavor"
    gpu   = "platforma-gpu-flavor"
  }
  cohort_name          = "platforma"
  admission_check_name = "platforma-provisioning-request"
}

# -----------------------------------------------------------------------------
# ProvisioningRequest admission checks
# -----------------------------------------------------------------------------
# A ProvisioningRequest asks the cluster autoscaler for all nodes of one job.
# An AdmissionCheck is a condition that Kueue checks before it admits a job.
# The ProvisioningRequest admission check of Kueue makes a ProvisioningRequest
# for the job and admits the job only when the autoscaler has made the nodes
# ready. A ProvisioningRequestConfig gives the settings of this check, for
# example the provisioning class.
#
# cluster_config.autoscaling.provisioning_request gives a class for each kind
# of job (cpu, gpu), or null when the kind does not use ProvisioningRequest.
# The module makes one AdmissionCheck and one ProvisioningRequestConfig with the
# same name for each class in use:
#   - one class in use: the name is platforma-provisioning-request;
#   - two classes in use: each class has one kind of job, and the name ends
#     with the kind (platforma-provisioning-request-cpu, -gpu).
#
# In the names of the locals below, "provreq" is short for ProvisioningRequest.
# Example of the steps, with two classes:
#   input:                  { cpu = "best-effort-...", gpu = "queued-..." }
#   provreq_class_by_kind:  { cpu = "best-effort-...", gpu = "queued-..." }
#   provreq_classes:        ["best-effort-...", "queued-..."]
#   provreq_kinds_by_class: { "best-effort-..." = ["cpu"], "queued-..." = ["gpu"] }
#   provreq_check_name:     { "best-effort-..." = "platforma-provisioning-request-cpu",
#                             "queued-..."      = "platforma-provisioning-request-gpu" }
#   provreq_checks: {
#     "platforma-provisioning-request-cpu" = { class = "best-effort-...",
#       flavors = ["platforma-ui-flavor", "platforma-batch-flavor"] }
#     "platforma-provisioning-request-gpu" = { class = "queued-...",
#       flavors = ["platforma-gpu-flavor"] }
#   }
# With one class for both kinds, provreq_checks has one entry,
# "platforma-provisioning-request", with all three flavors.
# -----------------------------------------------------------------------------

locals {
  # The class of each kind of job that uses ProvisioningRequest.
  provreq_class_by_kind = {
    for kind, class in module.inputs.cluster_config.autoscaling.provisioning_request : kind => class
    if class != null
  }
  provreq_classes = distinct(values(local.provreq_class_by_kind))

  # The flavors of each kind of job: CPU jobs run on ui and batch, GPU jobs on gpu.
  provreq_kind_flavors = {
    cpu = [local.flavor_names.ui, local.flavor_names.batch]
    gpu = [local.flavor_names.gpu]
  }

  # The kinds of job of each class in use.
  provreq_kinds_by_class = {
    for class in local.provreq_classes : class => [
      for kind, c in local.provreq_class_by_kind : kind if c == class
    ]
  }

  # The name of the check of each class. With two classes, each class has
  # exactly one kind, so one() gives it.
  provreq_check_name = {
    for class, kinds in local.provreq_kinds_by_class : class => (
      length(local.provreq_classes) == 1 ? local.admission_check_name : "${local.admission_check_name}-${one(kinds)}"
    )
  }

  # The checks: the name => the class and the flavors of its kinds of job.
  provreq_checks = {
    for class, kinds in local.provreq_kinds_by_class : local.provreq_check_name[class] => {
      class   = class
      flavors = flatten([for kind in kinds : local.provreq_kind_flavors[kind]])
    }
  }
}

# -----------------------------------------------------------------------------
# ResourceFlavors: the placement of each job pool
# -----------------------------------------------------------------------------

locals {
  # The flavor of each job pool.
  flavors = { for pool in local.job_pool_names : pool => local.flavor_names[pool] }

  # The spec of each flavor. Kueue adds nodeLabels as a node selector and the
  # tolerations to each pod that it admits on the flavor. Empty values are left
  # out.
  flavor_spec = {
    for pool, p in local.job_pools : pool => merge(
      length(p.node_selector) > 0 ? { nodeLabels = p.node_selector } : {},
      length(local.tolerations[pool]) > 0 ? { tolerations = local.tolerations[pool] } : {},
    )
  }
}

# -----------------------------------------------------------------------------
# ClusterQueues: the quota of each flavor
# -----------------------------------------------------------------------------
# Kueue tries the flavors of a queue in their order. It admits a job on the
# first flavor with room for all resources of the job.

locals {
  # The ClusterQueues admit only the workloads of the Platforma namespaces.
  namespace_selector = {
    matchExpressions = [{
      key      = "kubernetes.io/metadata.name"
      operator = "In"
      values   = module.inputs.cluster_config.namespaces
    }]
  }

  # No preemption: Kueue never stops a running job pod to make room for another
  # job. A job of Platforma fails when one of its pods stops before its end. So a
  # stop would fail the job.
  preemption = { reclaimWithinCohort = "Never", withinClusterQueue = "Never" }

  # components.kueue.ui_borrows_batch_quota: both ClusterQueues are in one
  # cohort, so the UI queue can borrow the free quota of the batch queue.
  # Kueue does not need a Cohort object: it makes the cohort from the
  # ClusterQueues that have the same cohortName.
  #   - The UI queue lends nothing: lendingLimit 0 on each resource of the UI
  #     flavor. Thus the UI quota stays for the UI tasks.
  #   - The batch queue borrows nothing: borrowingLimit 0 on each resource of
  #     the batch queue. Thus a batch job never uses the UI quota.
  cohort                = local.ui_borrows ? { cohortName = local.cohort_name } : {}
  ui_lending_limit      = local.ui_borrows ? { lendingLimit = "0" } : {}
  batch_borrowing_limit = local.ui_borrows ? { borrowingLimit = "0" } : {}

  # The UI queue: the UI flavor. With ui_borrows, the queue also has the batch
  # flavor with a nominal quota of 0 and no borrowingLimit. When the UI quota
  # is full, Kueue tries the batch flavor. Its own quota is 0, so the UI queue
  # borrows the free quota of the batch queue, and Kueue admits the UI task on
  # the batch nodes. The UI queue has no GPU resource, so it never borrows GPUs.
  # The quotas come from capacity.tf, as quantities (quota_quantity, quantities.tf).
  ui_flavors = concat(
    [{
      name = local.flavor_names.ui
      resources = [
        merge({ name = "cpu", nominalQuota = local.quota_quantity.ui.cpu }, local.ui_lending_limit),
        merge({ name = "memory", nominalQuota = local.quota_quantity.ui.memory }, local.ui_lending_limit),
      ]
    }],
    local.ui_borrows ? [{
      name = local.flavor_names.batch
      resources = [
        { name = "cpu", nominalQuota = "0" },
        { name = "memory", nominalQuota = "0" },
      ]
    }] : [],
  )

  # The batch queue: the batch flavor, and the GPU flavor when the gpu pool is
  # set. A GPU job asks for nvidia.com/gpu. The batch flavor has a GPU quota of
  # 0, so Kueue gives a GPU job the GPU flavor.
  batch_flavors = concat(
    [{
      name = local.flavor_names.batch
      resources = concat(
        [
          merge({ name = "cpu", nominalQuota = local.quota_quantity.batch.cpu }, local.batch_borrowing_limit),
          merge({ name = "memory", nominalQuota = local.quota_quantity.batch.memory }, local.batch_borrowing_limit),
        ],
        local.gpu_enabled ? [merge({ name = "nvidia.com/gpu", nominalQuota = "0" }, local.batch_borrowing_limit)] : [],
      )
    }],
    local.gpu_enabled ? [{
      name = local.flavor_names.gpu
      resources = [
        merge({ name = "cpu", nominalQuota = local.quota_quantity.gpu.cpu }, local.batch_borrowing_limit),
        merge({ name = "memory", nominalQuota = local.quota_quantity.gpu.memory }, local.batch_borrowing_limit),
        merge({ name = "nvidia.com/gpu", nominalQuota = local.quota_quantity.gpu.gpus }, local.batch_borrowing_limit),
      ]
    }] : [],
  )

  # The flavor names of each queue.
  queue_flavor_names = {
    ui    = [for f in local.ui_flavors : f.name]
    batch = [for f in local.batch_flavors : f.name]
  }

  # The admission checks of each queue. A check applies only to the flavors of
  # its kinds of job (onFlavors): Kueue makes a ProvisioningRequest with the
  # class of the check only for a workload on these flavors.
  # Step 1: for each queue and each check, the flavors of the queue that the
  # check covers.
  queue_check_flavors = {
    for queue, flavors in local.queue_flavor_names : queue => {
      for name, check in local.provreq_checks : name => sort(setintersection(check.flavors, flavors))
    }
  }
  # Step 2: the checks that cover at least one flavor of the queue.
  queue_admission_checks = {
    for queue, checks in local.queue_check_flavors : queue => [
      for name, flavors in checks : { name = name, onFlavors = flavors } if length(flavors) > 0
    ]
  }

  # The settings of the two ClusterQueues.
  cluster_queues = {
    ui = {
      name              = local.cluster_queue_names.ui
      covered_resources = ["cpu", "memory"]
      flavors           = local.ui_flavors
      admission_checks  = local.queue_admission_checks.ui
    }
    batch = {
      name              = local.cluster_queue_names.batch
      covered_resources = local.gpu_enabled ? ["cpu", "memory", "nvidia.com/gpu"] : ["cpu", "memory"]
      flavors           = local.batch_flavors
      admission_checks  = local.queue_admission_checks.batch
    }
  }
}

# -----------------------------------------------------------------------------
# WorkloadPriorityClasses
# -----------------------------------------------------------------------------

locals {
  # The values are relative: they order the workloads in one queue only. The UI
  # queue has one priority, the batch queue has three (low, normal and high).
  priority_classes = {
    (local.priority_class_names.ui)     = { value = 10000, description = "Platforma UI tasks" }
    (local.priority_class_names.high)   = { value = 1000, description = "Platforma batch jobs: high priority" }
    (local.priority_class_names.normal) = { value = 100, description = "Platforma batch jobs: normal priority" }
    (local.priority_class_names.low)    = { value = 10, description = "Platforma batch jobs: low priority" }
  }
}

# -----------------------------------------------------------------------------
# Resources
# -----------------------------------------------------------------------------
# Each object has these settings:
#   - server_side_apply = true: the Kubernetes API server applies the object
#     and records the owner of each field. This is the method of apply that
#     Kubernetes recommends for tools.
#   - wait = true: at destroy, the provider waits until Kubernetes has removed
#     the object. Thus Terraform removes Kueue only after its objects are gone.

# A ResourceFlavor for each job pool. Kueue puts the pods of a job on the nodes
# of the flavor that admitted it.
resource "kubectl_manifest" "resource_flavor" {
  for_each = local.queues_create ? local.flavors : {}

  server_side_apply = true
  wait              = true
  yaml_body = yamlencode({
    apiVersion = local.kueue_api_version
    kind       = "ResourceFlavor"
    metadata   = { name = each.value, labels = local.labels }
    spec       = local.flavor_spec[each.key]
  })

  depends_on = [helm_release.kueue]
}

# A WorkloadPriorityClass for each priority. Kueue admits the workload with the
# higher value first.
resource "kubectl_manifest" "priority_class" {
  for_each = local.queues_create ? local.priority_classes : {}

  server_side_apply = true
  wait              = true
  yaml_body = yamlencode({
    apiVersion  = local.kueue_api_version
    kind        = "WorkloadPriorityClass"
    metadata    = { name = each.key, labels = local.labels }
    value       = each.value.value
    description = each.value.description
  })

  depends_on = [helm_release.kueue]
}

# A ProvisioningRequestConfig for each class in use: the class of the
# ProvisioningRequests, and what Kueue does when one fails.
# When the autoscaler cannot add the nodes, the ProvisioningRequest fails.
# Kueue then makes a new one, at most 3 times (backoffLimitCount). The wait
# before a new attempt starts at 60 seconds and doubles each time, up to 600
# seconds. With 3 attempts, the waits are 60, 120 and 240 seconds.
resource "kubectl_manifest" "provisioning_request_config" {
  for_each = local.queues_create ? local.provreq_checks : {}

  server_side_apply = true
  wait              = true
  yaml_body = yamlencode({
    apiVersion = local.kueue_api_version
    kind       = "ProvisioningRequestConfig"
    metadata   = { name = each.key, labels = local.labels }
    spec = {
      provisioningClassName = each.value.class
      retryStrategy         = { backoffLimitCount = 3, backoffBaseSeconds = 60, backoffMaxSeconds = 600 }
    }
  })

  depends_on = [helm_release.kueue]
}

# An AdmissionCheck for each class in use. The ProvisioningRequest controller of
# Kueue runs it, with the settings of the ProvisioningRequestConfig of the same
# name.
resource "kubectl_manifest" "admission_check" {
  for_each = local.queues_create ? local.provreq_checks : {}

  server_side_apply = true
  wait              = true
  yaml_body = yamlencode({
    apiVersion = local.kueue_api_version
    kind       = "AdmissionCheck"
    metadata   = { name = each.key, labels = local.labels }
    spec = {
      controllerName = "kueue.x-k8s.io/provisioning-request"
      parameters = {
        apiGroup = "kueue.x-k8s.io"
        kind     = "ProvisioningRequestConfig"
        name     = each.key
      }
    }
  })

  depends_on = [kubectl_manifest.provisioning_request_config]
}

# The two ClusterQueues: ui and batch. A queue without admission checks has no
# admissionChecksStrategy.
resource "kubectl_manifest" "cluster_queue" {
  for_each = local.queues_create ? toset(keys(local.cluster_queues)) : toset([])

  server_side_apply = true
  wait              = true
  yaml_body = yamlencode({
    apiVersion = local.kueue_api_version
    kind       = "ClusterQueue"
    metadata   = { name = local.cluster_queues[each.key].name, labels = local.labels }
    spec = merge(
      {
        namespaceSelector = local.namespace_selector
        preemption        = local.preemption
        resourceGroups = [{
          coveredResources = local.cluster_queues[each.key].covered_resources
          flavors          = local.cluster_queues[each.key].flavors
        }]
      },
      local.cohort,
      length(local.cluster_queues[each.key].admission_checks) == 0 ? {} : {
        admissionChecksStrategy = { admissionChecks = local.cluster_queues[each.key].admission_checks }
      },
    )
  })

  depends_on = [kubectl_manifest.resource_flavor, kubectl_manifest.admission_check]
}
