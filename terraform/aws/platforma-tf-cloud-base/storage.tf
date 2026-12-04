# =============================================================================
# Kept data: the primary storage bucket, the workspace file system and the
# database volume
# =============================================================================
# The primary storage bucket (S3) holds the data of Platforma. The workspace
# file system (EFS) holds the working files of the backend and of the jobs.
# The database volume (EBS) holds the database of the backend.
#
# They stay when the infrastructure is destroyed, and a new installation can
# use them again (input existing_storages). A key of existing_storages that is
# set: the module uses that resource and does not create it.
#
# The bucket and the file system that the module creates have
# prevent_destroy: a plan that deletes them stops with an error. Thus the
# tools of the administrator remove them from the state before
# "terraform destroy". The list of the resource addresses is on
# https://docs.platforma.bio/maintain-uninstalling/. Keep that list current when you add a
# resource of the bucket or of the file system here.
# The bucket also has force_destroy = false: a destroy of a bucket that is not
# empty fails.
# =============================================================================

locals {
  create_bucket = module.inputs.existing_storages.bucket == null
  bucket_name   = local.create_bucket ? aws_s3_bucket.primary[0].bucket : module.inputs.existing_storages.bucket

  create_file_system = module.inputs.existing_storages.workspace == null
  file_system_id     = local.create_file_system ? aws_efs_file_system.workspace[0].id : module.inputs.existing_storages.workspace.file_system_id
}

# =============================================================================
# Primary storage bucket
# =============================================================================

# The name has the account ID, because S3 bucket names are global.
resource "aws_s3_bucket" "primary" {
  count = local.create_bucket ? 1 : 0

  bucket        = "${var.name}-primary-${local.account_id}"
  force_destroy = false
  tags          = merge(local.component_tags["primary-storage"], { Name = "${var.name}-primary" })

  lifecycle {
    prevent_destroy = true
  }
}

# The bucket owns all objects. ACLs are off.
resource "aws_s3_bucket_ownership_controls" "primary" {
  count  = local.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.primary[0].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# The Desktop App downloads with signed links. Signed links are authenticated requests,
# so the bucket blocks all public access, and no policy limits the source network.
resource "aws_s3_bucket_public_access_block" "primary" {
  count                   = local.create_bucket ? 1 : 0
  bucket                  = aws_s3_bucket.primary[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# S3 encrypts all objects with S3-managed keys.
resource "aws_s3_bucket_server_side_encryption_configuration" "primary" {
  count  = local.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.primary[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Recommended, not required: delete an incomplete multipart upload after
# primary_storage.abort_incomplete_multipart_days days (default 7). Its parts cost storage.
# With primary_storage.intelligent_tiering (default true), move the objects to S3
# Intelligent-Tiering: the one class change that fact 630 allows. Its archive tiers need a
# separate aws_s3_bucket_intelligent_tiering_configuration and stay off.
resource "aws_s3_bucket_lifecycle_configuration" "primary" {
  count  = local.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.primary[0].id

  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = module.inputs.primary_storage.abort_incomplete_multipart_days
    }
  }

  dynamic "rule" {
    for_each = module.inputs.primary_storage.intelligent_tiering ? [1] : []
    content {
      id     = "intelligent-tiering"
      status = "Enabled"
      filter {}
      transition {
        days          = 0
        storage_class = "INTELLIGENT_TIERING"
      }
    }
  }
}

# The bucket refuses requests without TLS.
data "aws_iam_policy_document" "primary_bucket" {
  count = local.create_bucket ? 1 : 0

  statement {
    sid     = "DenyPlainHTTP"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.primary[0].arn,
      "${aws_s3_bucket.primary[0].arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "primary" {
  count  = local.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.primary[0].id
  policy = data.aws_iam_policy_document.primary_bucket[0].json

  depends_on = [aws_s3_bucket_public_access_block.primary]
}

# =============================================================================
# Workspace file system (EFS)
# =============================================================================
# EFS gives ReadWriteMany, NFSv4.1 close-to-open consistency and POSIX semantics.
# The StorageClass (platforma-tf-cloud-cluster) sets the owner and the mount options.

resource "aws_efs_file_system" "workspace" {
  count = local.create_file_system ? 1 : 0

  creation_token   = "${var.name}-workspace"
  encrypted        = true
  performance_mode = "generalPurpose"
  throughput_mode  = module.inputs.workspace.throughput_mode

  tags = merge(local.component_tags["workspace"], { Name = "${var.name}-workspace" })

  lifecycle {
    prevent_destroy = true
  }
}

# The mount targets accept NFS (port 2049) from the nodes only.
resource "aws_security_group" "efs" {
  name        = "${var.name}-efs"
  description = "NFS from the nodes of ${var.name}"
  vpc_id      = local.vpc_id
  tags        = merge(local.component_tags["workspace"], { Name = "${var.name}-efs" })
}

resource "aws_vpc_security_group_ingress_rule" "efs_from_nodes" {
  security_group_id            = aws_security_group.efs.id
  description                  = "NFS from the nodes"
  ip_protocol                  = "tcp"
  from_port                    = 2049
  to_port                      = 2049
  referenced_security_group_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  tags                         = local.component_tags["workspace"]
}

# One mount target in each zone of the cluster: the nodes of a zone mount the file system there.
resource "aws_efs_mount_target" "workspace" {
  count = length(local.azs)

  file_system_id  = local.file_system_id
  subnet_id       = local.private_subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}

# =============================================================================
# Database volume (optional)
# =============================================================================
# The module reads the volume for its zone and its size. The output gives them
# to platforma-tf-cloud-cluster: the static PersistentVolume needs them.

data "aws_ebs_volume" "database" {
  count = module.inputs.existing_storages.database_volume != null ? 1 : 0

  filter {
    name   = "volume-id"
    values = [module.inputs.existing_storages.database_volume]
  }

  lifecycle {
    # One volume binds to one claim: the claim of one instance.
    precondition {
      condition     = length(var.namespaces) == 1
      error_message = "existing_storages.database_volume: use it only with one namespace. A volume binds to the claim of one instance."
    }
    # The backend pod mounts the volume. A volume attaches only to a node of its zone.
    postcondition {
      condition     = self.availability_zone == local.backend_zone
      error_message = "existing_storages.database_volume: the volume is in ${self.availability_zone}, but the backend node group is in ${local.backend_zone}. Use the same zone (node_pools.backend.zone)."
    }
  }
}

locals {
  # The hand-off value of the database volume. null = no volume: the EBS CSI
  # driver creates a new volume from the database StorageClass.
  database_volume = module.inputs.existing_storages.database_volume != null ? {
    volume_handle = data.aws_ebs_volume.database[0].volume_id
    zone          = data.aws_ebs_volume.database[0].availability_zone
    size_gib      = data.aws_ebs_volume.database[0].size
  } : null
}

# -----------------------------------------------------------------------------
# Scratch volumes of the jobs
# -----------------------------------------------------------------------------
# The EBS CSI driver creates the scratch volumes (platforma-tf-cloud-cluster).
# The hand-off gives the smallest size of a scratch volume.

locals {
  # The IOPS that one GiB of an EBS volume can give, for each volume type. The smallest scratch
  # volume that gives the IOPS of the input is iops / (IOPS per GiB).
  ebs_iops_per_gib = { gp3 = 500, io1 = 50, io2 = 1000 }
  scratch_min_size = "${ceil(module.inputs.disks.scratch.iops / local.ebs_iops_per_gib[module.inputs.disks.scratch.type])}Gi"
}
