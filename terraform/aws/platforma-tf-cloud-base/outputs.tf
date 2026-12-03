# =============================================================================
# Outputs of the module
# =============================================================================
# The root `cloud` writes each output to a JSON file with
# `terraform output -json <name>`. The outputs hold no credentials: the
# certificate authority of the cluster and the ARNs are public data.
# =============================================================================

# =============================================================================
# Values that only the outputs use
# =============================================================================

locals {
  # IRSA (IAM Roles for Service Accounts): this annotation on a ServiceAccount gives the IAM role
  # to its pods.
  irsa_annotation = "eks.amazonaws.com/role-arn"

  # A job node group as the output gives it: the input values and the allocatable of one job.
  # gpu: the GPUs of a node of a GPU node group, null for the other node groups.
  output_job_group = {
    for g in local.job_groups : g.name => {
      name          = g.name
      instance_type = g.instance_type
      min_size      = g.min_size
      max_size      = g.max_size
      allocatable   = local.allocatable[g.name]
      gpu = g.gpu == null ? null : {
        type           = g.gpu.type
        gpus_per_node  = g.gpu.gpus_per_node
        gpu_memory_gib = g.gpu.gpu_memory_gib
      }
    }
  }

  # The IOPS that one GiB of an EBS volume can give, for each volume type. The smallest scratch
  # volume that gives the IOPS of the input is iops / (IOPS per GiB).
  ebs_iops_per_gib = { gp3 = 500, io1 = 50, io2 = 1000 }
  scratch_min_size = "${ceil(module.inputs.disks.scratch.iops / local.ebs_iops_per_gib[module.inputs.disks.scratch.type])}Gi"
}

# =============================================================================
# platforma_infrastructure: the hand-off to platforma-tf-cloud-cluster
# =============================================================================

output "platforma_infrastructure" {
  description = "Everything that platforma-tf-cloud-cluster for AWS needs: the cloud, the version of the module pair, the cluster, the network, the entry point (gateway: hosts, TLS, DNS), the node pools, the autoscaling, the identities, the storage, the registries and the registry mirrors. Plain data, no credentials."
  value = {
    cloud               = local.cloud
    cloud_infra_version = local.cloud_infra_version

    region     = local.region
    account_id = local.account_id
    name       = var.name
    tags       = local.tags
    namespaces = var.namespaces

    # The one source of the user and the group of the pods: this module owns the workspace.
    run_as = {
      user  = module.inputs.run_as.user
      group = module.inputs.run_as.group
    }

    cluster = {
      name                       = aws_eks_cluster.this.name
      endpoint                   = aws_eks_cluster.this.endpoint
      certificate_authority_data = aws_eks_cluster.this.certificate_authority[0].data
      kubernetes_version         = aws_eks_cluster.this.version
      oidc_provider_arn          = aws_iam_openid_connect_provider.this.arn
    }

    network = {
      vpc_id                    = local.vpc_id
      vpc_cidr                  = local.vpc_cidr_block
      public_subnet_ids         = local.public_subnet_ids
      private_subnet_ids        = local.private_subnet_ids
      cluster_security_group_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
    }

    # The entry point: the Gateway load balancer, its hosts, TLS and DNS.
    gateway = {
      # external or internal, the same values as in the other clouds.
      scheme               = module.inputs.gateway.scheme
      hosts                = var.hosts
      security_group_id    = aws_security_group.gateway.id
      idle_timeout_seconds = module.inputs.gateway.idle_timeout_seconds

      # The input tls.mode, and the ACM certificate ARNs of the HTTPS listener (the certificate
      # of the module or the existing ones). The first one is the default certificate. The ALB
      # selects one of the others by the host (SNI). Empty with tls.mode = none.
      tls = {
        mode         = module.inputs.tls.mode
        certificates = local.certificates
      }

      # The zone of the hosts. zone_id = null: no DNS.
      dns = {
        zone_id   = local.dns_enabled ? local.zone_id : null
        zone_name = local.zone_name
      }
    }

    # For each pool: how to put a pod on its nodes (node_selector, tolerations), and the node
    # groups. The job pools also give the quota of their queue. The gpu pool exists only with GPU
    # node groups. It also gives the startup taint and the label of the GPU memory.
    node_pools = merge(
      {
        backend = {
          node_selector = local.pool_selectors.backend.node_selector
          tolerations   = local.pool_selectors.backend.tolerations
          node_groups = [{
            name          = "backend"
            instance_type = module.inputs.node_pools.backend.instance_type
            min_size      = module.inputs.node_pools.backend.min_size
            max_size      = module.inputs.node_pools.backend.max_size
            # What the backend pod can use on one node. It goes on to
            # cluster_config.cloud_values.backend.allocatable.
            allocatable = local.allocatable["backend"]
          }]
        }
      },
      {
        for p in local.job_pool_names : p => merge(
          {
            node_selector = local.pool_selectors[p].node_selector
            tolerations   = local.pool_selectors[p].tolerations
            node_groups   = [for g in module.inputs.node_pools[p].node_groups : local.output_job_group[g.name]]
            quota         = module.inputs.node_pools[p].quota
          },
          p == "gpu" ? { startup_taint = local.gpu_startup_taint_key, vram_label = local.gpu_vram_label_key } : {},
        ) if length(module.inputs.node_pools[p].node_groups) > 0
      },
    )

    # The ProvisioningRequest class of the CPU jobs and of the GPU jobs. Without a GPU pool, the GPU
    # jobs get no class.
    autoscaling = {
      provisioning_request = {
        cpu = module.inputs.provisioning_request.cpu
        gpu = length(module.inputs.node_pools.gpu.node_groups) > 0 ? module.inputs.provisioning_request.gpu : null
      }
    }

    # The ServiceAccount of each cloud identity and its annotations. The IRSA annotation gives
    # the IAM role to the pods of the ServiceAccount.
    identity = {
      backend = {
        service_account = module.inputs.service_account_names.backend
        annotations     = { (local.irsa_annotation) = aws_iam_role.irsa["backend"].arn }
      }
      jobs = {
        service_account = module.inputs.service_account_names.jobs
        annotations     = { (local.irsa_annotation) = aws_iam_role.irsa["jobs"].arn }
      }
      # The cluster controllers that platforma-tf-cloud-cluster installs (AWS only).
      controllers = {
        for k, c in local.controllers : k => {
          namespace       = c.namespace
          service_account = c.service_account
          annotations     = { (local.irsa_annotation) = aws_iam_role.irsa[k].arn }
        }
      }
    }

    # All storage: the settings of the EBS volumes of the StorageClasses (scratch also gives the
    # smallest size of a scratch volume), the workspace file system, a kept database volume
    # (volume_handle, zone, size_gib, or null) and the primary storage bucket.
    storage = {
      disks = {
        database = module.inputs.disks.database
        logs     = module.inputs.disks.logs
        scratch  = merge(module.inputs.disks.scratch, { min_size = local.scratch_min_size })
      }
      workspace = {
        file_system_id = local.file_system_id
        base_path      = module.inputs.workspace.base_path
      }
      database_volume = local.database_volume
      primary = {
        s3 = {
          bucket = local.bucket_name
          region = local.region
          prefix = module.inputs.primary_storage.prefix
        }
      }
    }

    # The registries of the backend. platforma-tf-cloud-cluster copies them to
    # cluster_config.cloud_values.registries.
    registries = {
      default_docker_registry   = local.default_docker_registry
      trusted_docker_registries = module.inputs.registries.trusted_docker_registries
      assets_registry_url       = module.inputs.registries.assets_registry_url
      # The cache of the backend image: set backend.image.repository to it.
      # Empty when the backend cache is off.
      backend_image_repository = lookup(local.cached_image_repositories, "backend", "")
    }
  }

  # The node groups and the mount targets must exist before the cluster root uses the output.
  depends_on = [
    aws_eks_node_group.this,
    aws_autoscaling_group_tag.node_template,
    aws_efs_mount_target.workspace,
    aws_vpc_security_group_ingress_rule.nodes_from_gateway,
  ]
}

# =============================================================================
# cluster_connection: the connection data of the cluster for the next roots
# =============================================================================
# The data that the next roots need to reach the Kubernetes API. Only the roots read it:
# they configure their Kubernetes and Helm providers from it. The token comes at run time from
# `aws eks get-token` with cluster_name and region.
output "cluster_connection" {
  description = "The connection data of the cluster for the next roots: endpoint (with https://), ca_certificate (PEM, base64), cluster_name and region for `aws eks get-token`. No token."
  value = {
    endpoint       = aws_eks_cluster.this.endpoint
    ca_certificate = aws_eks_cluster.this.certificate_authority[0].data
    cluster_name   = aws_eks_cluster.this.name
    region         = local.region
  }
}

# =============================================================================
# dns_name_servers: the name servers of the DNS zone
# =============================================================================
# A created zone (dns.create_zone_name) answers DNS queries only after its
# parent zone delegates it: an NS record in the parent zone with these name
# servers. The certificate validation (tls.mode = managed) waits for it.

output "dns_name_servers" {
  description = "The name servers of the DNS zone of the hosts. A created zone: delegate it to them in its parent zone. null without DNS."
  value = (
    local.create_zone ? aws_route53_zone.this[0].name_servers :
    local.dns_enabled ? data.aws_route53_zone.existing[0].name_servers : null
  )
}
