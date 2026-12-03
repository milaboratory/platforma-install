# =============================================================================
# Fixed values of the module: contract, versions, names and switches
# =============================================================================
# This file holds the values that many other files read. It has no resources.
# A value that only one file uses is in that file. For example, capacity.tf
# computes the quotas and the job limits, and queues.tf builds the Kueue objects.
# quantities.tf holds the helpers for Kubernetes quantities.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Contract
  # ---------------------------------------------------------------------------
  # The contract is the set of agreements between the infrastructure and the
  # backend: which values the infrastructure gives, and in which shape. Its
  # version is a number in cluster_config and in the output `infrastructure`.
  # contract_version: the version of the output `infrastructure` that this
  # release writes. The versions of cluster_config that this release reads are
  # in the validation of cluster_config.contract_version (inputs/variables.tf).
  contract_version = 1

  # ---------------------------------------------------------------------------
  # Pinned versions
  # ---------------------------------------------------------------------------
  # The contract version 1 needs Kueue 0.16.1 or later, and AppWrapper v1.2.3 or
  # later with the MiLaboratories build of the controller.
  # Why our build: the upstream AppWrapper controller can read a Job that it has
  # just created from a cache that is not current. Then it does not find the
  # Job, and it fails the workload immediately ("MissingComponent"). The users
  # see jobs that fail with no reason. The image tag appwrapper_image_tag is
  # upstream v1.2.3 with this fix and with the fixes for a burst of jobs. The
  # chart README (helm/charts/appwrapper) tells all fixes.
  # A digest pins the content of an image: a tag can move, a digest cannot.
  # A mirror (chart_repository, image.repository) must hold the same versions.
  versions = {
    kueue_chart        = "0.16.9"
    kueue_image_tag    = "v0.16.9"
    kueue_image_digest = "sha256:352371935859b277aea98873155b6ec46b7fad29829e8cc68a6a236b14cd28a4"

    appwrapper_chart        = "0.2.0-exp.7"
    appwrapper_image_tag    = "appwrapper-v1.2.3-milab.1"
    appwrapper_image_digest = "sha256:17bd6b488f3455a926ae5925ffffebfb740e68785a08f3370ea4ea392152dd35"
  }

  # ---------------------------------------------------------------------------
  # Names
  # ---------------------------------------------------------------------------
  # The backend reads only the names of the ClusterQueues and of the
  # WorkloadPriorityClasses. They come from components.kueue, and the output
  # `infrastructure` gives them to platforma-tf-services. The other names of
  # Kueue objects are internal to the cluster (queues.tf).
  cluster_queue_names  = module.inputs.components.kueue.cluster_queues
  priority_class_names = module.inputs.components.kueue.priority_classes

  kueue_namespace      = "kueue-system"
  appwrapper_namespace = "appwrapper-system"

  # The API version of the Kueue objects that the module creates and reads.
  # It changes when a new Kueue version changes its API.
  kueue_api_version = "kueue.x-k8s.io/v1beta2"

  # The labels of all Kubernetes objects that the module creates. With these
  # labels, tools and people can find the objects of Platforma that Terraform
  # manages.
  labels = {
    "app.kubernetes.io/part-of"    = "platforma"
    "app.kubernetes.io/managed-by" = "terraform"
  }

  # ---------------------------------------------------------------------------
  # Switches: what the module installs, creates and reads
  # ---------------------------------------------------------------------------
  kueue_install      = module.inputs.components.kueue.install
  queues_create      = module.inputs.components.kueue.create_queues
  ui_borrows         = module.inputs.components.kueue.ui_borrows_batch_quota
  appwrapper_install = module.inputs.components.appwrapper.install
  namespaces_create  = module.inputs.components.namespaces.create

  # true: a cluster autoscaler adds the nodes, and the quota is max_size x
  # allocatable. false: the quota is the capacity of the nodes that exist now.
  autoscaling = module.inputs.cluster_config.autoscaling.enabled

  # true when at least one kind of job (cpu, gpu) has a ProvisioningRequest class.
  provreq_enabled = anytrue([
    for class in values(module.inputs.cluster_config.autoscaling.provisioning_request) : class != null
  ])

  # ---------------------------------------------------------------------------
  # Node pools and job pools
  # ---------------------------------------------------------------------------
  # The node pools of cluster_config: backend (optional), ui, batch and gpu
  # (optional). The job pools are the pools of the jobs: ui, batch and, when
  # it is set, gpu. Each job pool has one ResourceFlavor and its own quota.
  pools       = module.inputs.cluster_config.node_pools
  gpu_enabled = local.pools.gpu != null

  job_pool_names = concat(["ui", "batch"], local.gpu_enabled ? ["gpu"] : [])
  job_pools      = { for pool in local.job_pool_names : pool => local.pools[pool] }

  # The Kubernetes tolerations of each pool, without the fields that are null.
  # The backend pool has an empty list when it is not set. The ResourceFlavors
  # (queues.tf) and the output `infrastructure` use them.
  tolerations = {
    for pool in concat(["backend"], local.job_pool_names) : pool => (
      local.pools[pool] == null ? [] : [
        for t in local.pools[pool].tolerations : { for k, v in t : k => v if v != null }
      ]
    )
  }
}
