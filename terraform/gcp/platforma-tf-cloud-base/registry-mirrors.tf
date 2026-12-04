# =============================================================================
# Registry mirrors
# =============================================================================
# Pull-through caches of the image registries: Artifact Registry remote
# repositories in the region. The first pull of an image copies it into the
# cache. Later pulls read the cache. The nodes pull from the caches with the
# node service account.
# =============================================================================

locals {
  # The caches that are on:
  # - id: the name of the Artifact Registry repository;
  # - upstream: the registry that the cache copies;
  # - image: the path of the image repository in the upstream registry.
  mirrors = merge(
    module.inputs.registry_mirrors.software.enabled ? {
      software = {
        id       = "${var.name}-software"
        upstream = module.inputs.registry_mirrors.software.upstream
        image    = "milaboratories/pl-containers"
      }
    } : {},
    module.inputs.registry_mirrors.backend.enabled ? {
      backend = {
        id       = "${var.name}-backend"
        upstream = module.inputs.registry_mirrors.backend.upstream
        image    = "milaboratories/platforma"
      }
    } : {},
  )

  registry_host = "${var.region}-docker.pkg.dev"

  # The cached image repositories for the hand-off, by cache. A cache is left
  # out when the nodes cannot read it (grant_node_access = false).
  cached_image_repositories = {
    for k, r in google_artifact_registry_repository.mirror :
    k => "${local.registry_host}/${var.project_id}/${r.repository_id}/${local.mirrors[k].image}"
    if module.inputs.registry_mirrors.grant_node_access
  }
}

resource "google_artifact_registry_repository" "mirror" {
  for_each = local.mirrors

  project       = var.project_id
  location      = var.region
  repository_id = each.value.id
  description   = "Pull-through cache of ${each.value.upstream} for ${var.name}"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"
  labels        = local.component_labels["registry-mirrors"]

  remote_repository_config {
    description = each.value.upstream
    docker_repository {
      custom_repository {
        uri = each.value.upstream
      }
    }
  }

  depends_on = [google_project_service.this]
}

# The nodes read the caches.
resource "google_artifact_registry_repository_iam_member" "nodes" {
  for_each = module.inputs.registry_mirrors.grant_node_access ? local.mirrors : {}

  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.mirror[each.key].name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${local.node_service_account}"
}
