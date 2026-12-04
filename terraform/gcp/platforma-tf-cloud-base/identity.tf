# =============================================================================
# Cloud identities and IAM
# =============================================================================
# - The node service account: the Google identity of the node VMs.
# - The backend service account: the Google identity of the backend pod,
#   through Workload Identity (a Kubernetes ServiceAccount gets the rights of a
#   Google service account).
# - The IAM grants of the backend on the buckets.
# =============================================================================

# -----------------------------------------------------------------------------
# Node service account
# -----------------------------------------------------------------------------

# The module creates the account when node_service_account.email is null.
resource "google_service_account" "nodes" {
  count = module.inputs.node_service_account.email == null ? 1 : 0

  project      = var.project_id
  account_id   = "${var.name}-nodes"
  display_name = "Nodes of the GKE cluster ${var.name}"

  depends_on = [google_project_service.this]
}

locals {
  node_service_account = module.inputs.node_service_account.email != null ? module.inputs.node_service_account.email : google_service_account.nodes[0].email
}

# Logs and metrics of the nodes. roles/container.defaultNodeServiceAccount
# holds these permissions: logging.logEntries.create,
# monitoring.metricDescriptors.create, monitoring.metricDescriptors.list,
# monitoring.timeSeries.create, monitoring.timeSeries.list and
# autoscaling.sites.writeMetrics. Without them, the nodes cannot write log
# entries to Cloud Logging and metrics to Cloud Monitoring. The nodes and the
# jobs still run. checks.tf warns when the created account does not get the
# role. An additive grant to the created account only: the module grants no
# project role to an existing account. The reader role on the registry caches
# (registry-mirrors.tf) goes to each node account, the existing one too.
resource "google_project_iam_member" "nodes" {
  count = module.inputs.node_service_account.email == null && module.inputs.node_service_account.grant_project_roles ? 1 : 0

  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = "serviceAccount:${google_service_account.nodes[0].email}"
}

# -----------------------------------------------------------------------------
# Cloud identity of the backend
# -----------------------------------------------------------------------------
# The backend needs a Google service account. A signed link names a service
# account, and the backend signs it with signBlob of that account. A direct
# Workload Identity principal cannot sign.
# The jobs get no Google service account and no Google Cloud permission. The
# chart still creates the Kubernetes ServiceAccount of the jobs (cluster_config
# needs its name). It has no annotations.

locals {
  # Each namespace of Platforma has one backend ServiceAccount.
  backend_ksa = {
    for ns in var.namespaces : ns => {
      namespace = ns
      name      = module.inputs.service_account_names.backend
    }
  }

  # The annotations of the Kubernetes ServiceAccounts (in the hand-off). The
  # annotation of the backend binds it to the Google service account.
  service_account_annotations = {
    backend = { "iam.gke.io/gcp-service-account" = google_service_account.backend.email }
    jobs    = {}
  }

  # The e-mail of the backend service account, built from its account ID. It is
  # known at plan, before the account exists, so the plan shows the full member
  # of the bucket grants.
  backend_gsa_email = "${var.name}-backend@${var.project_id}.iam.gserviceaccount.com"
}

resource "google_service_account" "backend" {
  project      = var.project_id
  account_id   = "${var.name}-backend"
  display_name = "Platforma backend of ${var.name}"

  depends_on = [google_project_service.this]
}

# The backend Kubernetes ServiceAccount of each namespace gets
# roles/iam.workloadIdentityUser on the Google service account. The workload
# pool exists only after the cluster is created.
resource "google_service_account_iam_member" "workload_identity" {
  for_each = local.backend_ksa

  service_account_id = google_service_account.backend.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${local.workload_pool}[${each.value.namespace}/${each.value.name}]"

  depends_on = [google_container_cluster.this]
}

# The backend signs the GET and PUT links with signBlob on its own service
# account. The predefined role roles/iam.serviceAccountTokenCreator gives this
# right. It also gives more: the backend can make access tokens and ID tokens
# of its own account. These tokens have no more rights than the backend has
# already. A custom role with iam.serviceAccounts.signBlob only gives less.
resource "google_service_account_iam_member" "backend_signs" {
  service_account_id = google_service_account.backend.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.backend.email}"
}

# roles/storage.objectUser on the primary storage bucket: reads, listing,
# resumable uploads, compose of parts, deletes. No other role on the bucket.
resource "google_storage_bucket_iam_member" "backend" {
  bucket = local.bucket_name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${local.backend_gsa_email}"

  depends_on = [google_storage_bucket.primary, google_service_account.backend]
}

# Data libraries: roles/storage.objectViewer (read and list) for each library.
# - A library without a prefix: the grant covers the whole bucket.
# - A library with a prefix: the grant has an IAM condition. The backend can
#   read only the objects whose names start with the prefix. Cloud Storage
#   gives the list permission (storage.objects.list) on the bucket, so a
#   condition cannot limit the list to the prefix: the condition lets all
#   requests on the bucket itself pass, and the backend can list the names of
#   all objects of the bucket. It cannot read them, and the backend itself
#   lists only under the prefix. A bucket with an IAM condition must have
#   uniform bucket-level access.
# The key of each grant is "<bucket>" or "<bucket>/<prefix>".
locals {
  data_library_grants = {
    for l in distinct(module.inputs.data_libraries) :
    (l.prefix == "" ? l.bucket : "${l.bucket}/${l.prefix}") => l
  }
}

resource "google_storage_bucket_iam_member" "data_libraries" {
  for_each = local.data_library_grants

  bucket = each.value.bucket
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${local.backend_gsa_email}"

  # resource.type and resource.name are the attributes of Cloud Storage IAM
  # conditions. The name of an object is "projects/_/buckets/<bucket>/objects/<object>".
  dynamic "condition" {
    for_each = each.value.prefix != "" ? [each.value.prefix] : []
    content {
      title       = "platforma-data-library-prefix"
      description = "Read only the objects under the prefix of the data library."
      expression  = "resource.type != \"storage.googleapis.com/Object\" || resource.name.startsWith(\"projects/_/buckets/${each.value.bucket}/objects/${condition.value}\")"
    }
  }

  depends_on = [google_service_account.backend]
}
