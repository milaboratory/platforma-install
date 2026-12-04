# =============================================================================
# Outputs
# =============================================================================
# The root "cloud" writes each output to a JSON file (terraform output -json
# <name>). The next roots read these files. The outputs hold no credentials:
# only plain data and the public CA certificate of the cluster.
# =============================================================================

output "platforma_infrastructure" {
  description = "The hand-off object to platforma-tf-cloud-cluster of GCP. cloud = \"gcp\"; cloud_infra_version is the version of this connection (strict equality in platforma-tf-cloud-cluster)."

  value = {
    cloud               = local.cloud
    cloud_infra_version = local.cloud_infra_version

    project_id     = var.project_id
    project_number = data.google_project.this.number
    region         = var.region
    zone           = var.zone
    name           = var.name
    labels         = local.labels

    cluster = {
      name               = google_container_cluster.this.name
      location           = google_container_cluster.this.location
      kubernetes_version = google_container_cluster.this.master_version
    }

    network = {
      name       = google_compute_network.this.name
      subnetwork = google_compute_subnetwork.nodes.name
      nodes_cidr = module.inputs.network.nodes_cidr
      pods_cidr  = module.inputs.network.pods_cidr
      node_tag   = local.node_tag
    }

    # The namespaces and the ServiceAccounts go on to platforma-tf-services-cluster.
    # run_as goes on to cluster_config.cloud_values.run_as.
    namespaces = var.namespaces
    run_as     = { user = module.inputs.run_as.user, group = module.inputs.run_as.group }

    # The backend has the Workload Identity annotation. The jobs have none.
    identity = {
      backend = {
        service_account = module.inputs.service_account_names.backend
        annotations     = local.service_account_annotations.backend
      }
      jobs = {
        service_account = module.inputs.service_account_names.jobs
        annotations     = local.service_account_annotations.jobs
      }
    }

    # Each pool: its selector, its tolerations and its node groups (one GKE node
    # pool each). A job pool also gives the quota of its queue: null = the
    # capacity of its node groups.
    node_pools = {
      for k in local.pool_names : k => merge(
        {
          node_selector = local.pool_selectors[k].node_selector
          tolerations   = local.pool_selectors[k].tolerations
          node_groups = [
            for n, g in local.node_groups : {
              name         = n
              node_pool    = google_container_node_pool.this[n].name
              machine_type = g.machine_type
              zones        = local.group_zones[n]
              min_size     = g.min_size
              max_size     = g.max_size
              allocatable  = local.allocatable[n]
              gpu          = g.gpu
            } if g.pool == k
          ]
        },
        contains(local.job_pool_names, k) ? { quota = module.inputs.node_pools[k].quota } : {},
      )
    }

    # The GKE cluster autoscaler scales each node pool between min_size and
    # max_size (node-pools.tf).
    # provisioning_request: the ProvisioningRequest class of the CPU jobs and of
    # the GPU jobs. Without a GPU pool, the GPU jobs get no class.
    autoscaling = {
      provisioning_request = {
        cpu = module.inputs.provisioning_request.cpu
        gpu = contains(local.pool_names, "gpu") ? module.inputs.provisioning_request.gpu : null
      }
    }

    # The settings of the volumes, the workspace and the primary storage
    # (storage.tf).
    storage = {
      disks = {
        database = module.inputs.disks.database
        logs     = module.inputs.disks.logs
        scratch = merge(module.inputs.disks.scratch, {
          min_size = local.scratch_min_size_gib > 0 ? "${local.scratch_min_size_gib}Gi" : ""
          max_size = local.scratch_max_size
        })
      }
      workspace = merge(local.workspace, {
        nfs_version = 3
      })
      # A disk of existing_storages for the database (volume_handle, zone,
      # size_gib), or null.
      database_volume = local.database_volume
      primary = {
        gcs = {
          bucket          = local.bucket_name
          project_id      = var.project_id
          prefix          = module.inputs.primary_storage.prefix
          service_account = google_service_account.backend.email
        }
      }
    }

    gateway = {
      # external or internal (input gateway.scheme).
      scheme = module.inputs.gateway.scheme
      # gke-l7-global-external-managed or gke-l7-rilb (from gateway.scheme).
      class_name   = local.gateway_class_name
      address_name = local.gateway_address_name
      address      = local.gateway_address
      hosts        = var.hosts
      # The Cloud Armor security policy of the entry point (input
      # gateway.allowed_cidrs): global for external, regional for internal.
      # null = no policy: all addresses can reach the entry point.
      security_policy = local.gateway_security_policy
      tls = {
        # managed, existing or none (input tls.mode).
        mode = module.inputs.tls.mode
        # The names of the certificates of the listeners:
        # - managed: the Certificate Manager certificate (listener option
        #   networking.gke.io/cert-manager-certs, class gke-l7-rilb);
        # - existing: the pre-shared SSL certificates of tls.certificates
        #   (listener option networking.gke.io/pre-shared-certs);
        # - none: empty.
        certificates = local.use_certificate_manager ? [google_certificate_manager_certificate.this[0].name] : module.inputs.tls.certificates
        # managed, gke-l7-global-external-managed: the certificate map (the
        # Gateway annotation networking.gke.io/certmap). null in the other cases.
        certificate_map = local.use_certificate_map ? google_certificate_manager_certificate_map.this[0].name : null
      }
      # The Cloud DNS zone of the hosts and its project. null when the input
      # dns.managed_zone is null (no DNS records).
      dns = {
        managed_zone = module.inputs.dns.managed_zone
        project_id   = local.dns_enabled ? local.dns_project : null
      }
    }

    # The registries of the backend (input registries). An empty
    # default_docker_registry gets the path of the software cache
    # (registry-mirrors.tf), or stays empty when that cache is off or the nodes
    # cannot read it.
    registries = {
      default_docker_registry   = module.inputs.registries.default_docker_registry != "" ? module.inputs.registries.default_docker_registry : lookup(local.cached_image_repositories, "software", "")
      trusted_docker_registries = module.inputs.registries.trusted_docker_registries
      assets_registry_url       = module.inputs.registries.assets_registry_url
      # The cache of the backend image. The services module uses it when
      # backend.image.repository is not set. Empty when the backend cache is off
      # or the nodes cannot read it.
      backend_image_repository = lookup(local.cached_image_repositories, "backend", "")
    }
  }

  # The next root uses the cluster at once. These resources must exist first,
  # although the value does not read them.
  depends_on = [
    google_container_node_pool.this,
    google_service_account_iam_member.workload_identity,
    google_service_account_iam_member.backend_signs,
    google_storage_bucket_iam_member.backend,
    google_storage_bucket_iam_member.data_libraries,
    google_artifact_registry_repository_iam_member.nodes,
    google_compute_subnetwork.proxy_only,
    google_compute_firewall.lb_proxies,
  ]
}

# The data that the next roots need to reach the Kubernetes API. Only the roots
# read it: they configure their Kubernetes and Helm providers from it. Each
# root gets its own token at run time (gke-gcloud-auth-plugin or the google
# provider).
output "cluster_connection" {
  description = "The connection data of the cluster for the next roots: endpoint (with https://) and ca_certificate (PEM, base64). No token."
  value = {
    endpoint       = "https://${google_container_cluster.this.endpoint}"                 # GKE gives the address without the scheme
    ca_certificate = google_container_cluster.this.master_auth[0].cluster_ca_certificate # PEM, base64-encoded
  }
}
