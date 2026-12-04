# =============================================================================
# Storage
# =============================================================================
# - The primary storage bucket (GCS): the data of the users.
# - The workspace file system (Filestore, NFSv3).
# - The size limits of the scratch volumes (the StorageClasses are in
#   platforma-tf-cloud-cluster).
#
# - The database disk: a kept disk (existing_storages.database_volume), or
#   none. platforma-tf-cloud-cluster makes a static PersistentVolume for it.
#
# Kept data: the bucket and the Filestore instance must stay when the root
# "cloud" is destroyed. They have prevent_destroy: a plan that deletes them
# stops with an error. A "removed" block does not help: it acts only when a
# resource is gone from the configuration, and "terraform destroy" destroys all
# resources in the state. So before "terraform destroy", the tools of the
# administrator remove them from the state. The commands are on
# https://docs.platforma.bio/maintain-uninstalling/. A new
# installation uses them again with existing_storages. A key of
# existing_storages that is set: the module uses that resource and does not
# create it.
# =============================================================================

# -----------------------------------------------------------------------------
# Primary storage bucket
# -----------------------------------------------------------------------------

locals {
  # The default name holds the project number: a bucket name is global.
  # A kept bucket (existing_storages.bucket) keeps its name.
  create_bucket = module.inputs.existing_storages.bucket == null
  bucket_name = (
    !local.create_bucket ? module.inputs.existing_storages.bucket :
    "${var.name}-primary-${data.google_project.this.number}"
  )
}

resource "google_storage_bucket" "primary" {
  count = local.create_bucket ? 1 : 0

  project                     = var.project_id
  name                        = local.bucket_name
  location                    = upper(var.region)
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  # Signed links work with public access prevention: the signer is authenticated.
  public_access_prevention = "enforced"
  # Loss of the bucket is loss of all results.
  force_destroy = false
  labels        = local.component_labels["primary-storage"]

  # Abort the incomplete multipart uploads after
  # primary_storage.abort_incomplete_multipart_days days (0 = no rule). No rule
  # deletes, moves or changes the storage class of objects.
  dynamic "lifecycle_rule" {
    for_each = module.inputs.primary_storage.abort_incomplete_multipart_days > 0 ? [1] : []
    content {
      condition {
        age = module.inputs.primary_storage.abort_incomplete_multipart_days
      }
      action {
        type = "AbortIncompleteMultipartUpload"
      }
    }
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.this]
}

# A kept bucket (existing_storages.bucket). The module reads it only so that
# the plan stops when the bucket does not exist.
data "google_storage_bucket" "existing" {
  count = local.create_bucket ? 0 : 1
  name  = local.bucket_name
}

# -----------------------------------------------------------------------------
# Workspace: Filestore (NFSv3)
# -----------------------------------------------------------------------------

locals {
  # The ZONAL and BASIC tiers are in a zone. The REGIONAL tier is in a region.
  filestore_location = module.inputs.workspace.tier == "REGIONAL" ? var.region : var.zone

  # The workspace for the hand-off: an existing NFS server, or the created
  # Filestore instance.
  workspace = module.inputs.existing_storages.workspace != null ? {
    filestore_name = ""
    ip_address     = module.inputs.existing_storages.workspace.ip_address
    share_name     = module.inputs.existing_storages.workspace.share_name
    capacity_gib   = module.inputs.existing_storages.workspace.capacity_gib
    } : {
    filestore_name = google_filestore_instance.workspace[0].name
    ip_address     = google_filestore_instance.workspace[0].networks[0].ip_addresses[0]
    share_name     = module.inputs.workspace.share_name
    capacity_gib   = module.inputs.workspace.capacity_gib
  }
}

resource "google_filestore_instance" "workspace" {
  count = module.inputs.existing_storages.workspace == null ? 1 : 0

  project  = var.project_id
  name     = "${var.name}-workspace"
  location = local.filestore_location
  tier     = module.inputs.workspace.tier
  labels   = local.component_labels["workspace"]

  # Only the ZONAL and REGIONAL tiers support deletion protection.
  deletion_protection_enabled = contains(["ZONAL", "REGIONAL"], module.inputs.workspace.tier) ? module.inputs.workspace.deletion_protection : null

  file_shares {
    name        = module.inputs.workspace.share_name
    capacity_gb = module.inputs.workspace.capacity_gib

    # The UIDs of the files are kept (no squash). platforma-tf-cloud-cluster
    # makes the workspace directory owned by run_as. Only the nodes and the pods
    # of the VPC can mount the share.
    nfs_export_options {
      ip_ranges   = [module.inputs.network.nodes_cidr, module.inputs.network.pods_cidr]
      access_mode = "READ_WRITE"
      squash_mode = "NO_ROOT_SQUASH"
    }
  }

  networks {
    network      = google_compute_network.this.name
    modes        = ["MODE_IPV4"]
    connect_mode = "DIRECT_PEERING"
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.this]
}

# -----------------------------------------------------------------------------
# Database disk (optional)
# -----------------------------------------------------------------------------
# The module reads the disk in var.zone, the zone of the backend node pool. The
# read fails when the disk is not in that zone. The output gives the disk to
# platforma-tf-cloud-cluster: the static PersistentVolume needs its handle,
# its zone and its size.

data "google_compute_disk" "database" {
  count = module.inputs.existing_storages.database_volume != null ? 1 : 0

  project = var.project_id
  zone    = var.zone
  name    = module.inputs.existing_storages.database_volume

  lifecycle {
    # One disk binds to one claim: the claim of one instance.
    precondition {
      condition     = length(var.namespaces) == 1
      error_message = "existing_storages.database_volume: use it only with one namespace. A disk binds to the claim of one instance."
    }
  }
}

locals {
  # The hand-off value of the database disk. null = no disk: the PD CSI driver
  # creates a new disk from the database StorageClass.
  database_volume = module.inputs.existing_storages.database_volume != null ? {
    volume_handle = "projects/${var.project_id}/zones/${var.zone}/disks/${data.google_compute_disk.database[0].name}"
    zone          = var.zone
    size_gib      = data.google_compute_disk.database[0].size
  } : null
}

# -----------------------------------------------------------------------------
# Scratch volumes
# -----------------------------------------------------------------------------

locals {
  # Hyperdisk Balanced allows at most 500 IOPS per GiB, and a volume of 6 GiB
  # or more needs at least 3000 IOPS. So the smallest scratch volume with the
  # requested IOPS is ceil(iops / 500) GiB, and at least 6 GiB. 0 = no lower
  # limit (Persistent Disk types).
  scratch_min_size_gib = module.inputs.disks.scratch.type == "hyperdisk-balanced" ? max(6, ceil(module.inputs.disks.scratch.iops / 500)) : 0

  # Hyperdisk Balanced, pd-ssd and pd-balanced: at most 64 TiB.
  scratch_max_size = "64Ti"
}
