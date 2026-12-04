# =============================================================================
# Google APIs
# =============================================================================
# The Google APIs that the module needs (input enable_apis). Other workloads of
# the project can use the same APIs, so a destroy never disables them
# (disable_on_destroy = false).
# =============================================================================

locals {
  apis = concat(
    [
      "compute.googleapis.com",
      "container.googleapis.com",
      "file.googleapis.com",
      "storage.googleapis.com",
      "iam.googleapis.com",
      "iamcredentials.googleapis.com",
      "artifactregistry.googleapis.com",
    ],
    module.inputs.tls.mode == "managed" ? ["certificatemanager.googleapis.com"] : [],
    local.dns_enabled ? ["dns.googleapis.com"] : [],
  )
}

resource "google_project_service" "this" {
  for_each = var.enable_apis ? toset(local.apis) : toset([])

  project                    = var.project_id
  service                    = each.value
  disable_on_destroy         = false
  disable_dependent_services = false
}
