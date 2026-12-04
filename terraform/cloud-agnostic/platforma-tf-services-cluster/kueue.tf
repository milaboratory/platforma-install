# =============================================================================
# Kueue
# =============================================================================
# Kueue is a job queue controller for Kubernetes. It starts a job only when its
# queue has enough free quota for the job. The backend sends all its jobs
# through Kueue.
#
# The module installs the Kueue chart from components.kueue.chart_repository, at
# the pinned version, with the pinned image tag and digest (locals.tf).
# Kueue 0.16 reads its settings only from managerConfig.controllerManagerConfigYaml.
# Kueue 0.16 always runs its ProvisioningRequest admission check. No setting
# turns it on or off.
# =============================================================================

locals {
  # The configuration file of Kueue. managerConfig replaces the whole file of the
  # chart. Thus the module must also set the values that it does not change. It
  # copies them from the defaults of the chart: health, metrics.bindAddress,
  # webhook, leaderElection, controller and clientConnection.
  # When you update Kueue, compare these values with the defaults of the new
  # chart: helm show values oci://registry.k8s.io/kueue/charts/kueue --version <v>
  kueue_manager_config = {
    apiVersion = "config.kueue.x-k8s.io/v1beta2"
    kind       = "Configuration"
    health     = { healthProbeBindAddress = ":8081" }
    # enableClusterQueueResources: Kueue exports metrics of the quota and the
    # usage of each ClusterQueue. The chart default has this setting off.
    metrics = { bindAddress = ":8443", enableClusterQueueResources = true }
    webhook = { port = 9443 }
    # Chart default: leaderElection, controller and clientConnection.
    leaderElection = {
      leaderElect  = true
      resourceName = "c1f6bfd2.kueue.x-k8s.io"
    }
    controller = {
      groupKindConcurrency = {
        "Job.batch"                     = 5
        "Pod"                           = 5
        "Workload.kueue.x-k8s.io"       = 5
        "LocalQueue.kueue.x-k8s.io"     = 1
        "ClusterQueue.kueue.x-k8s.io"   = 1
        "ResourceFlavor.kueue.x-k8s.io" = 1
      }
    }
    clientConnection = { qps = 50, burst = 100 }
    # Kueue does not manage the jobs of the system namespaces: kube-system and
    # the namespaces of Kueue and AppWrapper.
    managedJobsNamespaceSelector = {
      matchExpressions = [{
        key      = "kubernetes.io/metadata.name"
        operator = "NotIn"
        values   = ["kube-system", local.kueue_namespace, local.appwrapper_namespace]
      }]
    }
    # Kueue manages only the kinds of job that Platforma uses: Kubernetes Jobs and
    # AppWrappers. The backend wraps each job in an AppWrapper. The chart default
    # has many more integrations.
    integrations = {
      frameworks = ["batch/job", "workload.codeflare.dev/appwrapper"]
    }
  }
}

resource "helm_release" "kueue" {
  count = local.kueue_install ? 1 : 0

  name       = "kueue"
  repository = module.inputs.components.kueue.chart_repository
  chart      = "kueue"
  version    = local.versions.kueue_chart
  namespace  = kubernetes_namespace_v1.component["kueue"].metadata[0].name

  # Helm waits until the controller and its webhooks are ready. If they are not
  # ready in 10 minutes, Helm removes the failed release (atomic). The Kueue
  # objects of queues.tf start only after a successful release. The time limit
  # includes the time to pull the image on a new node.
  atomic          = true
  wait            = true
  cleanup_on_fail = true
  timeout         = 600

  values = [yamlencode({
    # Fixed object names (kueue-controller-manager, kueue-webhook-service).
    fullnameOverride = "kueue"
    controllerManager = {
      manager = {
        image = {
          repository = module.inputs.components.kueue.image.repository
          # The chart renders "<repository>:<tag>": the digest pins the image.
          tag        = "${local.versions.kueue_image_tag}@${local.versions.kueue_image_digest}"
          pullPolicy = module.inputs.components.kueue.image.pull_policy
        }
        # The chart default is a request of 500m CPU and 512Mi memory, and a
        # limit of 2 CPU and 512Mi memory. The module requests less CPU, so
        # that the controller fits on a small node. It gives a memory limit of
        # 1Gi, because Kueue keeps all workloads in memory, and their number
        # can grow.
        resources = {
          requests = { cpu = "100m", memory = "512Mi" }
          limits   = { cpu = "2", memory = "1Gi" }
        }
      }
    }
    managerConfig = {
      controllerManagerConfigYaml = yamlencode(local.kueue_manager_config)
    }
  })]

  # Kueue starts its ProvisioningRequest controller only when the
  # ProvisioningRequest CRD exists when Kueue starts. The data source
  # required_crd (checks.tf) checks this CRD at plan, and depends_on makes the
  # release wait for this check.
  depends_on = [data.kubernetes_resources.required_crd]
}
