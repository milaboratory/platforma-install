# =============================================================================
# AppWrapper
# =============================================================================
# An AppWrapper groups the Kubernetes objects of one job. Kueue admits the group
# as one workload, so all parts of a job start together or not at all. The
# backend wraps each job in an AppWrapper.
#
# The module installs the chart `appwrapper` of MiLaboratories at the pinned
# version, with the MiLaboratories build of the controller image, pinned by tag
# and digest. The comment "Pinned versions" in locals.tf tells why. The
# configuration of the controller (maxConcurrentReconciles 8,
# admissionGracePeriod 5m) comes from the defaults of the chart. The admission
# webhooks are off unless components.appwrapper.webhooks_enabled is true.
# AppWrapper is a Kueue integration, so the module installs it after Kueue.
# =============================================================================

locals {
  # The source of the chart:
  #   - an OCI or HTTP(S) repository: the default
  #     oci://ghcr.io/milaboratory/platforma-install, or a mirror;
  #   - a local directory that holds the chart directory appwrapper, for
  #     example helm/charts of a checkout of platforma-install. Use it for an
  #     install machine with no internet access.
  # Helm cannot select a version in a directory, so a precondition checks
  # Chart.yaml.
  appwrapper_chart_source    = module.inputs.components.appwrapper.chart_repository
  appwrapper_chart_is_remote = can(regex("^(oci|https?)://", local.appwrapper_chart_source))
  appwrapper_chart_local_dir = "${trimsuffix(local.appwrapper_chart_source, "/")}/appwrapper"
}

resource "helm_release" "appwrapper" {
  count = local.appwrapper_install ? 1 : 0

  name       = "appwrapper"
  repository = local.appwrapper_chart_is_remote ? local.appwrapper_chart_source : null
  chart      = local.appwrapper_chart_is_remote ? "appwrapper" : local.appwrapper_chart_local_dir
  version    = local.appwrapper_chart_is_remote ? local.versions.appwrapper_chart : null
  namespace  = kubernetes_namespace_v1.component["appwrapper"].metadata[0].name

  # The same settings as the release of Kueue (kueue.tf): Helm waits up to 10
  # minutes for a ready controller, and removes a failed release.
  atomic          = true
  wait            = true
  cleanup_on_fail = true
  timeout         = 600

  values = [yamlencode({
    image = {
      repository = module.inputs.components.appwrapper.image.repository
      tag        = local.versions.appwrapper_image_tag
      digest     = local.versions.appwrapper_image_digest
      pullPolicy = module.inputs.components.appwrapper.image.pull_policy
    }
    # The admission webhooks. Off by default: only the backend creates
    # AppWrappers. The chart default is also false.
    webhooks = { enabled = module.inputs.components.appwrapper.webhooks_enabled }
    # These values are the same as the defaults of the chart.
    resources = {
      requests = { cpu = "100m", memory = "256Mi" }
      limits   = { cpu = "2", memory = "1Gi" }
    }
    # A destroy removes the component that the module installed, the CRD too.
    # When Kubernetes deletes the CRD, it deletes all AppWrappers, and the
    # running jobs of Platforma stop. Destroy the root `services` first.
    crd = { enabled = true, keep = false }
  })]

  lifecycle {
    # A local chart directory has no version selection. This check makes sure
    # that the directory holds the pinned version of the chart.
    precondition {
      condition = local.appwrapper_chart_is_remote || try(
        yamldecode(file("${local.appwrapper_chart_local_dir}/Chart.yaml")).version == local.versions.appwrapper_chart,
        false,
      )
      error_message = "components.appwrapper.chart_repository: the chart directory must hold the chart appwrapper version ${local.versions.appwrapper_chart} (${local.appwrapper_chart_local_dir}/Chart.yaml)."
    }
  }

  depends_on = [helm_release.kueue]
}
