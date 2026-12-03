# =============================================================================
# Cloud identities: IAM roles of the backend, the jobs and the controllers
# =============================================================================
# The backend, the jobs and the cluster controllers call AWS APIs with IAM
# roles. Each role trusts the Kubernetes ServiceAccounts of one component
# through IRSA (IAM Roles for Service Accounts, see the OIDC provider in
# cluster.tf). platforma-tf-cloud-cluster creates the ServiceAccounts with the
# role ARNs of the output.
# This file also holds the trust policies of the roles that AWS services use
# (the EKS control plane, the nodes and the ECR repository template).
# =============================================================================

locals {
  # All controllers run in kube-system, the namespace of the cluster components.
  controller_namespace = "kube-system"

  # The controllers that platforma-tf-cloud-cluster installs and that call AWS APIs: their
  # ServiceAccounts and the names of their IAM roles. external-dns exists only with DNS.
  controllers = merge(
    {
      load_balancer_controller = {
        namespace       = local.controller_namespace
        service_account = "aws-load-balancer-controller"
        role_name       = "${var.name}-aws-lbc"
      }
      cluster_autoscaler = {
        namespace       = local.controller_namespace
        service_account = "cluster-autoscaler"
        role_name       = "${var.name}-cluster-autoscaler"
      }
      ebs_csi = {
        namespace       = local.controller_namespace
        service_account = "ebs-csi-controller-sa"
        role_name       = "${var.name}-ebs-csi"
      }
      efs_csi = {
        namespace       = local.controller_namespace
        service_account = "efs-csi-controller-sa"
        role_name       = "${var.name}-efs-csi"
      }
    },
    local.dns_enabled ? {
      external_dns = {
        namespace       = local.controller_namespace
        service_account = "external-dns"
        role_name       = "${var.name}-external-dns"
      }
    } : {},
  )

  # Each IRSA role: its name, and the ServiceAccounts that can use it
  # ("system:serviceaccount:<namespace>:<name>").
  # The backend and the jobs have one ServiceAccount in each namespace of the instances.
  irsa_roles = merge(
    {
      for k in ["backend", "jobs"] : k => {
        role_name = "${var.name}-${k}"
        subjects  = [for ns in var.namespaces : "system:serviceaccount:${ns}:${module.inputs.service_account_names[k]}"]
      }
    },
    {
      for k, c in local.controllers : k => {
        role_name = c.role_name
        subjects  = ["system:serviceaccount:${c.namespace}:${c.service_account}"]
      }
    },
  )

  oidc_issuer_host = replace(aws_iam_openid_connect_provider.this.url, "https://", "")

  # The start of the ARN of an S3 bucket: "<prefix><bucket name>".
  s3_arn_prefix = "arn:${local.partition}:s3:::"
}

# =============================================================================
# Trust policies
# =============================================================================

# The trust policies of the roles that an AWS service uses: the EKS control plane
# (cluster.tf), the nodes (node-pools.tf) and the ECR repository template (registry-mirrors.tf).
# EKS also needs sts:TagSession.
data "aws_iam_policy_document" "service_assume" {
  for_each = {
    cluster      = { service = "eks.amazonaws.com", actions = ["sts:AssumeRole", "sts:TagSession"] }
    node         = { service = "ec2.amazonaws.com", actions = ["sts:AssumeRole"] }
    ecr_template = { service = "ecr.amazonaws.com", actions = ["sts:AssumeRole"] }
  }

  statement {
    actions = each.value.actions
    principals {
      type        = "Service"
      identifiers = [each.value.service]
    }
  }
}

# The trust policy of each IRSA role: only a token of its ServiceAccounts, issued by the OIDC
# provider of this cluster for AWS STS, can assume it.
data "aws_iam_policy_document" "irsa_assume" {
  for_each = local.irsa_roles

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.this.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer_host}:sub"
      values   = each.value.subjects
    }
  }
}

resource "aws_iam_role" "irsa" {
  for_each = local.irsa_roles

  name                 = each.value.role_name
  assume_role_policy   = data.aws_iam_policy_document.irsa_assume[each.key].json
  permissions_boundary = var.iam_permissions_boundary_arn
  tags                 = local.component_tags["identity"]
}

# =============================================================================
# Backend: read and write on the primary storage, read on the data libraries
# =============================================================================

locals {
  has_data_libraries = length(module.inputs.data_libraries) > 0
}

data "aws_iam_policy_document" "backend" {
  statement {
    sid       = "PrimaryStorageBucket"
    actions   = ["s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:GetBucketLocation"]
    resources = ["${local.s3_arn_prefix}${local.bucket_name}"]
  }
  statement {
    sid = "PrimaryStorageObjects"
    actions = [
      "s3:GetObject", "s3:PutObject", "s3:DeleteObject",
      "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts",
    ]
    resources = ["${local.s3_arn_prefix}${local.bucket_name}/${module.inputs.primary_storage.prefix}*"]
  }

  # Data libraries: read only. A library with a prefix gives access only to the keys under the
  # prefix: the list request must ask for keys that start with the prefix (condition s3:prefix),
  # and the object reads are limited to "<bucket>/<prefix>*". A library without a prefix gives
  # access to the whole bucket.
  dynamic "statement" {
    for_each = local.has_data_libraries ? [1] : []
    content {
      sid       = "DataLibraryBucketLocation"
      actions   = ["s3:GetBucketLocation"]
      resources = distinct([for l in module.inputs.data_libraries : "${local.s3_arn_prefix}${l.bucket}"])
    }
  }
  dynamic "statement" {
    for_each = distinct(module.inputs.data_libraries)
    content {
      actions   = ["s3:ListBucket"]
      resources = ["${local.s3_arn_prefix}${statement.value.bucket}"]

      dynamic "condition" {
        for_each = statement.value.prefix != "" ? [statement.value.prefix] : []
        content {
          test     = "StringLike"
          variable = "s3:prefix"
          values   = ["${condition.value}*"]
        }
      }
    }
  }
  dynamic "statement" {
    for_each = local.has_data_libraries ? [1] : []
    content {
      sid       = "DataLibraryObjects"
      actions   = ["s3:GetObject"]
      resources = distinct([for l in module.inputs.data_libraries : "${local.s3_arn_prefix}${l.bucket}/${l.prefix}*"])
    }
  }
}

resource "aws_iam_role_policy" "backend" {
  name   = "platforma-backend"
  role   = aws_iam_role.irsa["backend"].id
  policy = data.aws_iam_policy_document.backend.json
}

# The jobs get no rights by default. jobs_policy_arns adds policies of the administrator.
resource "aws_iam_role_policy_attachment" "jobs" {
  for_each   = toset(var.jobs_policy_arns)
  role       = aws_iam_role.irsa["jobs"].name
  policy_arn = each.value
}

# =============================================================================
# AWS Load Balancer Controller
# =============================================================================

# The file holds the IAM policy that the AWS Load Balancer Controller project gives for version
# v3.6.2 of the controller. The chart version load_balancer_controller in
# platforma-tf-cloud-cluster (locals.tf) installs this version. Update both together.
resource "aws_iam_policy" "load_balancer_controller" {
  name   = "${var.name}-aws-lbc"
  policy = file("${path.module}/policies/aws-load-balancer-controller-v3.6.2.json")
  tags   = local.component_tags["identity"]
}

resource "aws_iam_role_policy_attachment" "load_balancer_controller" {
  role       = aws_iam_role.irsa["load_balancer_controller"].name
  policy_arn = aws_iam_policy.load_balancer_controller.arn
}

# =============================================================================
# Cluster autoscaler: only the Auto Scaling groups of this cluster
# =============================================================================
# The autoscaler can read all Auto Scaling groups. It can change the size only of a group with
# the tag k8s.io/cluster-autoscaler/<cluster>=owned. EKS puts this tag on the groups of its
# managed node groups.

data "aws_iam_policy_document" "cluster_autoscaler" {
  statement {
    actions = [
      "autoscaling:DescribeAutoScalingGroups",
      "autoscaling:DescribeAutoScalingInstances",
      "autoscaling:DescribeLaunchConfigurations",
      "autoscaling:DescribeScalingActivities",
      "autoscaling:DescribeTags",
      "ec2:DescribeImages",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeLaunchTemplateVersions",
      "ec2:GetInstanceTypesFromInstanceRequirements",
      "eks:DescribeNodegroup",
    ]
    resources = ["*"]
  }
  statement {
    actions = [
      "autoscaling:SetDesiredCapacity",
      "autoscaling:TerminateInstanceInAutoScalingGroup",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/k8s.io/cluster-autoscaler/${var.name}"
      values   = ["owned"]
    }
  }
}

resource "aws_iam_role_policy" "cluster_autoscaler" {
  name   = "cluster-autoscaler"
  role   = aws_iam_role.irsa["cluster_autoscaler"].id
  policy = data.aws_iam_policy_document.cluster_autoscaler.json
}

# =============================================================================
# CSI drivers
# =============================================================================
# A CSI (Container Storage Interface) driver creates and attaches the volumes of the pods. The
# EBS driver makes block volumes, the EFS driver makes access points on the workspace file system.

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.irsa["ebs_csi"].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_iam_role_policy_attachment" "efs_csi" {
  role       = aws_iam_role.irsa["efs_csi"].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonEFSCSIDriverPolicy"
}

# The managed policy allows only the tag efs.csi.aws.com/cluster on a new access point. The driver
# also puts the tags of the installation on it, so allow any tags on the workspace file system.
data "aws_iam_policy_document" "efs_csi_tags" {
  statement {
    actions = ["elasticfilesystem:CreateAccessPoint", "elasticfilesystem:TagResource"]
    resources = [
      "arn:${local.partition}:elasticfilesystem:${local.region}:${local.account_id}:file-system/${local.file_system_id}",
      "arn:${local.partition}:elasticfilesystem:${local.region}:${local.account_id}:access-point/*",
    ]
    condition {
      test     = "Null"
      variable = "aws:RequestTag/efs.csi.aws.com/cluster"
      values   = ["false"]
    }
  }
}

resource "aws_iam_role_policy" "efs_csi_tags" {
  name   = "efs-csi-access-point-tags"
  role   = aws_iam_role.irsa["efs_csi"].id
  policy = data.aws_iam_policy_document.efs_csi_tags.json
}

# =============================================================================
# external-dns: only the zone of the installation
# =============================================================================
# external-dns writes the DNS records of the hosts. It can change records only in the zone of
# the installation.

data "aws_iam_policy_document" "external_dns" {
  count = local.dns_enabled ? 1 : 0

  statement {
    actions   = ["route53:ChangeResourceRecordSets", "route53:ListResourceRecordSets", "route53:ListTagsForResources"]
    resources = ["arn:${local.partition}:route53:::hostedzone/${local.zone_id}"]
  }
  statement {
    actions   = ["route53:ListHostedZones", "route53:GetChange"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "external_dns" {
  count  = local.dns_enabled ? 1 : 0
  name   = "external-dns"
  role   = aws_iam_role.irsa["external_dns"].id
  policy = data.aws_iam_policy_document.external_dns[0].json
}
