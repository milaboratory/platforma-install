# =============================================================================
# Node pools: EKS managed node groups
# =============================================================================
# - A pool node has the label and the taint platforma.bio/pool=<pool>:NoSchedule.
#   A taint keeps away all pods without the matching toleration. Thus only the
#   pods of the pool run on its nodes.
# - A job pool node also has the label platforma.bio/node-group=<name of the node group>. The
#   value is the name in node_pools.<pool>.node_groups[].name, the same name that cluster_config
#   gives in node_groups[].name.
# - All nodes are amd64 and on-demand: no spot reclaim stops a running job.
# - A GPU node has the pool label and taint platforma.bio/pool=gpu, the label
#   platforma.bio/gpu-memory-gib, and starts with the startup taint nvidia.com/gpu-not-ready.
#   gpu-node-ready (platforma-tf-cloud-cluster) removes the startup taint when
#   the GPUs of the node are ready.
# - The job node groups scale from zero: the Auto Scaling groups have the node-template tags of the
#   cluster autoscaler.
# - The nodes have no automatic upgrades: the node groups have no version, so
#   EKS does not replace the nodes while jobs run.
# The allocatable of one job on one node comes from the helper allocatable.tf.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Pools and node label keys
  # ---------------------------------------------------------------------------
  # The job pools (inputs/variables.tf). The pools system and backend are not
  # job pools.
  job_pool_names = module.inputs.job_pool_names

  # The labels on the nodes. platforma-tf-cloud-cluster and the backend select
  # the nodes by these keys.
  #   pool_label_key: the pool of the node (backend, ui, batch or gpu);
  #   node_group_label_key: the node group of a job node;
  #   gpu_vram_label_key: the memory of one GPU of a GPU node, in GiB.
  pool_label_key       = "platforma.bio/pool"
  node_group_label_key = "platforma.bio/node-group"
  gpu_vram_label_key   = "platforma.bio/gpu-memory-gib"

  # ---------------------------------------------------------------------------
  # Taints
  # ---------------------------------------------------------------------------
  # The taints of each pool, in the form of the EKS API. The system pool has no
  # taint.
  pool_taints = merge(
    { system = [] },
    {
      for p in concat(["backend"], local.job_pool_names) : p => [
        { key = local.pool_label_key, value = p, effect = "NO_SCHEDULE" }
      ]
    },
  )

  # A new GPU node also has this taint until its GPUs are ready.
  gpu_startup_taint_key = "nvidia.com/gpu-not-ready"
  gpu_taints = [
    { key = local.gpu_startup_taint_key, value = "true", effect = "NO_SCHEDULE" },
  ]

  # The Kubernetes API names the taint effects in another form than the EKS API.
  kubernetes_taint_effect = {
    NO_SCHEDULE        = "NoSchedule"
    PREFER_NO_SCHEDULE = "PreferNoSchedule"
    NO_EXECUTE         = "NoExecute"
  }

  # ---------------------------------------------------------------------------
  # Selectors and tolerations for the hand-off
  # ---------------------------------------------------------------------------
  # The node selector and the tolerations of each pool, in the Kubernetes form
  # (platforma_infrastructure.node_pools). The tolerations match the pool taint.
  # The pods do not tolerate the GPU startup taint: no job starts on a GPU node
  # before its GPUs are ready.
  pool_selectors = {
    for p in concat(["backend"], local.job_pool_names) : p => {
      node_selector = { (local.pool_label_key) = p }
      tolerations = [for t in local.pool_taints[p] : {
        key      = t.key
        operator = "Equal"
        value    = t.value
        effect   = local.kubernetes_taint_effect[t.effect]
      }]
    }
  }

  # ---------------------------------------------------------------------------
  # Node groups
  # ---------------------------------------------------------------------------
  # The node image (AMI type) of the nodes. The NVIDIA image has the GPU driver
  # and the container toolkit.
  ami_types = {
    standard = "AL2023_x86_64_STANDARD"
    nvidia   = "AL2023_x86_64_NVIDIA"
  }

  # The zone and the private subnet of the backend node group. The database volume is in one
  # zone, so the backend node group is in one zone too.
  backend_zone      = coalesce(module.inputs.node_pools.backend.zone, local.azs[0])
  backend_subnet_id = try(local.private_subnet_ids[index(local.azs, local.backend_zone)], local.private_subnet_ids[0])

  # All job node groups of the pools ui, batch and gpu in one list, each with its pool.
  # A ui or batch group has no GPU settings: gpu is null.
  job_groups = flatten([
    for p in local.job_pool_names : [
      for g in module.inputs.node_pools[p].node_groups : merge({ gpu = null }, g, { pool = p })
    ]
  ])

  # Each node group of the cluster, by its name: the settings of the launch template and of the
  # node group.
  node_groups = merge(
    {
      # The cluster controllers: no label and no taint.
      system = {
        pool               = "system"
        instance_type      = module.inputs.node_pools.system.instance_type
        min_size           = module.inputs.node_pools.system.min_size
        max_size           = module.inputs.node_pools.system.max_size
        desired_size       = module.inputs.node_pools.system.desired_size
        boot_disk_size_gib = module.inputs.node_pools.system.boot_disk_size_gib
        ami_type           = local.ami_types.standard
        subnet_ids         = local.private_subnet_ids
        labels             = {}
        taints             = local.pool_taints.system
        gpus_per_node      = null
      }
      # The backend pod: one zone, the zone of the database volume.
      backend = {
        pool               = "backend"
        instance_type      = module.inputs.node_pools.backend.instance_type
        min_size           = module.inputs.node_pools.backend.min_size
        max_size           = module.inputs.node_pools.backend.max_size
        desired_size       = module.inputs.node_pools.backend.desired_size
        boot_disk_size_gib = module.inputs.node_pools.backend.boot_disk_size_gib
        ami_type           = local.ami_types.standard
        subnet_ids         = [local.backend_subnet_id]
        labels             = { (local.pool_label_key) = "backend" }
        taints             = local.pool_taints.backend
        gpus_per_node      = null
      }
    },
    {
      # The job node groups: all zones. They start with min_size nodes.
      for g in local.job_groups : g.name => {
        pool               = g.pool
        instance_type      = g.instance_type
        min_size           = g.min_size
        max_size           = g.max_size
        desired_size       = g.min_size
        boot_disk_size_gib = g.boot_disk_size_gib
        ami_type           = g.pool == "gpu" ? local.ami_types.nvidia : local.ami_types.standard
        subnet_ids         = local.private_subnet_ids
        labels = merge(
          { (local.pool_label_key) = g.pool, (local.node_group_label_key) = g.name },
          g.gpu != null ? { (local.gpu_vram_label_key) = tostring(g.gpu.gpu_memory_gib) } : {},
        )
        taints        = concat(local.pool_taints[g.pool], g.pool == "gpu" ? local.gpu_taints : [])
        gpus_per_node = g.gpu != null ? g.gpu.gpus_per_node : null
      }
    },
  )
}

# =============================================================================
# Node IAM role
# =============================================================================

resource "aws_iam_role" "node" {
  name = "${var.name}-node"
  # The trust policy is in identity.tf, with the trust policies of all roles.
  assume_role_policy   = data.aws_iam_policy_document.service_assume["node"].json
  permissions_boundary = var.iam_permissions_boundary_arn
  tags                 = local.component_tags["identity"]
}

# The rights of a node: join the cluster, give IP addresses to the pods (the VPC CNI network
# plugin), pull images from ECR (AmazonEC2ContainerRegistryPullOnly). The pull through the
# registry mirrors needs more actions: aws_iam_role_policy.node_mirror in registry-mirrors.tf.
resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEKS_CNI_Policy",
    "AmazonEC2ContainerRegistryPullOnly",
  ])

  role       = aws_iam_role.node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}

# =============================================================================
# Launch templates and node groups
# =============================================================================

locals {
  # nodeadm (the node setup tool of AL2023) merges this NodeConfig with the one that EKS
  # generates. It sets the open files limit of all containers.
  node_user_data = <<-EOT
    MIME-Version: 1.0
    Content-Type: multipart/mixed; boundary="PLATFORMA"

    --PLATFORMA
    Content-Type: application/node.eks.aws

    ---
    apiVersion: node.eks.aws/v1alpha1
    kind: NodeConfig
    spec:
      containerd:
        baseRuntimeSpec:
          process:
            rlimits:
              - type: RLIMIT_NOFILE
                soft: ${var.job_nofile_limit}
                hard: ${var.job_nofile_limit}

    --PLATFORMA--
  EOT
}

# One launch template for each node group: the boot disk, the user data, the metadata settings
# and the tags of the instances.
resource "aws_launch_template" "node" {
  for_each = local.node_groups

  name                   = "${var.name}-${each.key}"
  update_default_version = true
  user_data              = base64encode(local.node_user_data)

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = each.value.boot_disk_size_gib
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  # IMDS is the instance metadata service. It also gives the credentials of the node role.
  # Hop limit 1: a pod in the pod network cannot get the node role from IMDS. The
  # controllers of platforma-tf-cloud-cluster get the region and the VPC from their values, not
  # from IMDS.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  dynamic "tag_specifications" {
    for_each = toset(["instance", "volume", "network-interface"])
    content {
      resource_type = tag_specifications.value
      tags          = merge(local.node_pool_tags[each.value.pool], { Name = "${var.name}-${each.key}" })
    }
  }

  tags = local.node_pool_tags[each.value.pool]
}

resource "aws_eks_node_group" "this" {
  for_each = local.node_groups

  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.name}-${each.key}"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = each.value.subnet_ids
  ami_type        = each.value.ami_type
  instance_types  = [each.value.instance_type]
  capacity_type   = "ON_DEMAND"

  scaling_config {
    min_size     = each.value.min_size
    max_size     = each.value.max_size
    desired_size = each.value.desired_size
  }

  launch_template {
    id      = aws_launch_template.node[each.key].id
    version = aws_launch_template.node[each.key].latest_version
  }

  labels = each.value.labels

  dynamic "taint" {
    for_each = each.value.taints
    content {
      key    = taint.value.key
      value  = taint.value.value
      effect = taint.value.effect
    }
  }

  # An update of the node group replaces one node at a time.
  update_config {
    max_unavailable = 1
  }

  tags = merge(local.node_pool_tags[each.value.pool], { Name = "${var.name}-${each.key}" })

  lifecycle {
    # The cluster autoscaler changes the size.
    ignore_changes = [scaling_config[0].desired_size]
  }

  depends_on = [aws_iam_role_policy_attachment.node]
}

# =============================================================================
# Scale from zero: node-template tags of the cluster autoscaler
# =============================================================================
# EKS does not copy the labels and the taints of a managed node group to its Auto Scaling group.
# With these tags, the cluster autoscaler knows the labels, the taints and the GPUs of a node group
# that has no nodes. The tags hold all labels of the node group, also platforma.bio/node-group.
# The system node group does not scale from zero, so it gets no tags.

locals {
  node_template_tag_prefix = "k8s.io/cluster-autoscaler/node-template"

  # One entry for each tag of each node group. The key "<node group>|<tag key>" is unique.
  asg_tags = merge([
    for k, g in local.node_groups : merge(
      { for lk, lv in g.labels : "${k}|${local.node_template_tag_prefix}/label/${lk}" => {
        group = k, key = "${local.node_template_tag_prefix}/label/${lk}", value = lv
      } },
      { for t in g.taints : "${k}|${local.node_template_tag_prefix}/taint/${t.key}" => {
        group = k, key = "${local.node_template_tag_prefix}/taint/${t.key}", value = "${t.value}:${local.kubernetes_taint_effect[t.effect]}"
      } },
      g.gpus_per_node != null ? { "${k}|${local.node_template_tag_prefix}/resources/nvidia.com/gpu" = {
        group = k, key = "${local.node_template_tag_prefix}/resources/nvidia.com/gpu", value = tostring(g.gpus_per_node)
      } } : {},
    ) if k != "system"
  ]...)
}

resource "aws_autoscaling_group_tag" "node_template" {
  for_each = local.asg_tags

  autoscaling_group_name = aws_eks_node_group.this[each.value.group].resources[0].autoscaling_groups[0].name

  tag {
    key                 = each.value.key
    value               = each.value.value
    propagate_at_launch = false
  }
}
