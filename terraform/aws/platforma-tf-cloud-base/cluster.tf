# =============================================================================
# The EKS cluster
# =============================================================================
# The EKS control plane, its IAM role and its log group, the OIDC provider of
# the cluster, and the IAM principals with cluster admin rights. The backend
# requires Kubernetes 1.35 or later.
# =============================================================================

# The role of the EKS control plane. EKS uses it to manage the cloud resources of the cluster.
resource "aws_iam_role" "cluster" {
  name = "${var.name}-cluster"
  # The trust policy is in identity.tf, with the trust policies of all roles.
  assume_role_policy   = data.aws_iam_policy_document.service_assume["cluster"].json
  permissions_boundary = var.iam_permissions_boundary_arn
  tags                 = local.component_tags["identity"]
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}

# The log group of the control plane logs. It exists only when kubernetes.log_types is not empty.
# The module creates it before the cluster, so that the module sets its retention time.
resource "aws_cloudwatch_log_group" "cluster" {
  count = length(module.inputs.kubernetes.log_types) > 0 ? 1 : 0

  # EKS writes to this name. It does not start with the installation name.
  name              = "/aws/eks/${var.name}/cluster"
  retention_in_days = module.inputs.kubernetes.log_retention_days
  tags              = local.component_tags["cluster"]
}

# The API endpoint is private and public. The nodes use the private endpoint. The administrator and
# the roots `cluster` and `services` use the public endpoint, from kubernetes.api_allowed_cidrs.
resource "aws_eks_cluster" "this" {
  name     = var.name
  version  = module.inputs.kubernetes.version
  role_arn = aws_iam_role.cluster.arn

  vpc_config {
    subnet_ids              = local.private_subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = module.inputs.kubernetes.api_allowed_cidrs
  }

  # Access by EKS access entries only (no aws-auth ConfigMap). The creator of the cluster is an
  # admin.
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  # Standard support only: no cost of extended support.
  upgrade_policy {
    support_type = "STANDARD"
  }

  # The default network add-ons (VPC CNI, kube-proxy, CoreDNS). They are part of a working cluster,
  # not Platforma configuration.
  bootstrap_self_managed_addons = true

  enabled_cluster_log_types = module.inputs.kubernetes.log_types

  tags = local.component_tags["cluster"]

  depends_on = [
    aws_iam_role_policy_attachment.cluster,
    aws_cloudwatch_log_group.cluster,
  ]
}

# IRSA (IAM Roles for Service Accounts): a pod gets an IAM role through its Kubernetes
# ServiceAccount. The cluster signs a token for the ServiceAccount, and AWS STS accepts the token
# from this OIDC provider. The cloud identities of the backend, the jobs and the controllers
# trust it (identity.tf).
resource "aws_iam_openid_connect_provider" "this" {
  url            = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]
  tags           = merge(local.component_tags["cluster"], { Name = "${var.name}-oidc" })
}

# An access entry is the EKS list entry of one IAM principal that can use the cluster. Each
# principal of kubernetes.admin_principal_arns gets an entry and the cluster admin policy.
resource "aws_eks_access_entry" "admin" {
  for_each = toset(module.inputs.kubernetes.admin_principal_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"
  tags          = local.component_tags["cluster"]
}

resource "aws_eks_access_policy_association" "admin" {
  for_each = toset(module.inputs.kubernetes.admin_principal_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.admin]
}
