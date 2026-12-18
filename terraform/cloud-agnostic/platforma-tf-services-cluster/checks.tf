# =============================================================================
# Plan-time checks of the cluster
# =============================================================================
# When the module does not install or create a component (install = false,
# create = false or create_queues = false), the component must be in the
# cluster already. Each data source below reads the cluster at plan, and its
# postcondition stops the plan with the name of the input value. A data source
# exists only when its check is necessary.
#
# A CRD (CustomResourceDefinition) adds a new kind of object to the Kubernetes
# API. A component that is installed has its CRDs in the cluster.
#
# The checks of the nodes (autoscaling.enabled = false) are in capacity-nodes.tf,
# next to the code that reads the nodes.
# =============================================================================

# components.namespaces.create = false: each namespace of
# cluster_config.namespaces exists.
data "kubernetes_resources" "namespace" {
  for_each = local.namespaces_create ? toset([]) : toset(module.inputs.cluster_config.namespaces)

  api_version    = "v1"
  kind           = "Namespace"
  field_selector = "metadata.name=${each.value}"

  lifecycle {
    postcondition {
      condition     = length(self.objects) == 1
      error_message = "components.namespaces.create = false, but the namespace ${each.value} of cluster_config.namespaces is not in the cluster."
    }
  }
}

# -----------------------------------------------------------------------------
# CRDs
# -----------------------------------------------------------------------------

locals {
  # true when at least one kind of job (cpu, gpu) has a ProvisioningRequest class.
  provreq_enabled = anytrue([
    for class in values(module.inputs.cluster_config.autoscaling.provisioning_request) : class != null
  ])

  # The minimum versions of the components that the module does not install
  # (components.<name>.install = false). The contract version 1 needs them.
  # The module checks only that the CRDs of these components exist. It does not
  # check their versions: the version is in the image tag of the controller, and
  # the module cannot find it automatically (the name of the controller and the
  # tag depend on how the component was installed). The administrator must make
  # sure that the installed versions are correct.
  # For AppWrapper, we strongly recommend the MiLaboratories build of the
  # controller. The upstream controller has bugs: it can lose workloads, cancel
  # them at random, and start their pods in a way that wastes resources. The
  # patches are in https://github.com/milaboratory/appwrapper.
  kueue_min_version      = "0.16.1"
  appwrapper_min_version = "v1.2.3"
}

locals {
  # Each CRD that the cluster must have, with the error message when it is not
  # there:
  #   - components.kueue.install = false: the Kueue CRDs that the queues and the
  #     backend use;
  #   - components.appwrapper.install = false: the AppWrapper CRD;
  #   - a class in autoscaling.provisioning_request: the ProvisioningRequest
  #     CRD. Kueue starts its ProvisioningRequest controller only when this CRD
  #     exists at the start of Kueue.
  required_crds = merge(
    local.kueue_install ? {} : {
      for crd in [
        "clusterqueues.kueue.x-k8s.io",
        "localqueues.kueue.x-k8s.io",
        "resourceflavors.kueue.x-k8s.io",
        "workloadpriorityclasses.kueue.x-k8s.io",
        "workloads.kueue.x-k8s.io",
      ] :
      crd => "components.kueue.install = false, but the cluster has no CRD ${crd}: Kueue is not installed. Set components.kueue.install = true, or install Kueue >= ${local.kueue_min_version} first."
    },
    local.appwrapper_install ? {} : {
      "appwrappers.workload.codeflare.dev" = "components.appwrapper.install = false, but the cluster has no CRD appwrappers.workload.codeflare.dev: AppWrapper is not installed. Set components.appwrapper.install = true, or install AppWrapper >= ${local.appwrapper_min_version} with the MiLaboratories build of the controller first."
    },
    local.provreq_enabled ? {
      "provisioningrequests.autoscaling.x-k8s.io" = "cluster_config.autoscaling.provisioning_request has a class, but the cluster has no CRD provisioningrequests.autoscaling.x-k8s.io. Install the CRD and a cluster autoscaler that processes ProvisioningRequests, or set provisioning_request.cpu and gpu to null."
    } : {},
  )
}

data "kubernetes_resources" "required_crd" {
  for_each = local.required_crds

  api_version    = "apiextensions.k8s.io/v1"
  kind           = "CustomResourceDefinition"
  field_selector = "metadata.name=${each.key}"

  lifecycle {
    postcondition {
      condition     = length(self.objects) == 1
      error_message = each.value
    }
  }
}

# -----------------------------------------------------------------------------
# Kueue objects of an existing Kueue
# -----------------------------------------------------------------------------

locals {
  # true for each CRD that the module found.
  crd_present = { for name, d in data.kubernetes_resources.required_crd : name => length(d.objects) == 1 }

  # components.kueue.create_queues = false: the named ClusterQueues and
  # WorkloadPriorityClasses must exist. The key is <kind>/<role>.
  required_kueue_objects = merge(
    {
      for role, name in local.cluster_queue_names : "ClusterQueue/${role}" => {
        kind  = "ClusterQueue"
        name  = name
        input = "components.kueue.cluster_queues.${role}"
        crd   = "clusterqueues.kueue.x-k8s.io"
      }
    },
    {
      for role, name in local.priority_class_names : "WorkloadPriorityClass/${role}" => {
        kind  = "WorkloadPriorityClass"
        name  = name
        input = "components.kueue.priority_classes.${role}"
        crd   = "workloadpriorityclasses.kueue.x-k8s.io"
      }
    },
  )
}

# The module reads an object only when the cluster has its CRD. Thus a cluster
# without Kueue gives the message of the CRD check, not an error of the API.
data "kubernetes_resources" "required_kueue_object" {
  for_each = local.queues_create ? {} : {
    for key, o in local.required_kueue_objects : key => o if lookup(local.crd_present, o.crd, false)
  }

  api_version    = local.kueue_api_version
  kind           = each.value.kind
  field_selector = "metadata.name=${each.value.name}"

  lifecycle {
    postcondition {
      condition     = length(self.objects) == 1
      error_message = "components.kueue.create_queues = false, but the ${each.value.kind} ${each.value.name} (${each.value.input}) is not in the cluster."
    }
  }
}
