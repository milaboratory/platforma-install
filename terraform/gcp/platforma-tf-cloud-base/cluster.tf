# =============================================================================
# GKE cluster
# =============================================================================
# The zonal GKE cluster. The module configures nothing inside the cluster: it
# has no Kubernetes provider. platforma-tf-cloud-cluster does that.
# The node pools are separate resources (node-pools.tf).
# =============================================================================

locals {
  # GKE 1.36.4-gke.1469000 and later can create a cluster without a default
  # node pool. Below that version GKE makes the default node pool, and the
  # module removes it at create. The version of the new cluster
  # (local.kubernetes_version) selects the mode. The module turns a version
  # into one number: major, minor and patch get 3 digits each, the GKE build
  # gets 10 digits. A version that the module cannot read gets the mode with
  # the default node pool, which works on all versions. The mode is used only
  # at create: a later version from GKE does not change the cluster
  # (lifecycle.ignore_changes).
  default_pool_free_version = ((1 * 1000 + 36) * 1000 + 4) * 10000000000 + 1469000
  cluster_version_parts_full = try(
    [for p in regex("^([0-9]+)\\.([0-9]+)\\.([0-9]+)-gke\\.([0-9]+)", local.kubernetes_version) : tonumber(p)],
    null,
  )
  cluster_version_number = try(
    ((local.cluster_version_parts_full[0] * 1000 + local.cluster_version_parts_full[1]) * 1000 + local.cluster_version_parts_full[2]) * 10000000000 + local.cluster_version_parts_full[3],
    0,
  )
  legacy_default_pool = local.cluster_version_number < local.default_pool_free_version

  # GKE refuses a new cluster without a release channel (except for some old projects). In a
  # channel GKE needs auto_upgrade = true on the node pools. So a maintenance exclusion stops the
  # node upgrades instead: a node upgrade drains the node, and a running job fails.
  release_channel = module.inputs.kubernetes.release_channel
  in_channel      = local.release_channel != "UNSPECIFIED"
  block_upgrades  = local.in_channel && module.inputs.kubernetes.block_node_upgrades

  # A new cluster gets the latest version that GKE offers. Without a channel: the latest
  # valid version (with version_prefix: the latest that starts with it). In a channel: the latest
  # version of the channel. The version is used only at create (lifecycle.ignore_changes).
  kubernetes_version = (
    local.in_channel && module.inputs.kubernetes.version_prefix == null
    ? lookup(data.google_container_engine_versions.this.release_channel_latest_version, local.release_channel, data.google_container_engine_versions.this.latest_master_version)
    : data.google_container_engine_versions.this.latest_master_version
  )

  # false when kubernetes.api_allowed_cidrs holds 0.0.0.0/0: no restriction.
  restrict_api_access = !contains(module.inputs.kubernetes.api_allowed_cidrs, "0.0.0.0/0")

  # The Workload Identity pool of the project. A Kubernetes ServiceAccount in
  # this pool can get the rights of a Google service account (identity.tf).
  workload_pool = "${var.project_id}.svc.id.goog"
}

# The Kubernetes versions that GKE offers in the zone.

data "google_container_engine_versions" "this" {
  project        = var.project_id
  location       = var.zone
  version_prefix = module.inputs.kubernetes.version_prefix

  depends_on = [google_project_service.this]
}

resource "google_container_cluster" "this" {
  project  = var.project_id
  name     = var.name
  location = var.zone

  network    = google_compute_network.this.id
  subnetwork = google_compute_subnetwork.nodes.id

  # Below GKE 1.36.4-gke.1469000 the default node pool is made and removed at
  # create (local.legacy_default_pool).
  remove_default_node_pool = local.legacy_default_pool ? true : null
  initial_node_count       = local.legacy_default_pool ? 1 : null

  deletion_protection = module.inputs.kubernetes.deletion_protection
  # The version of the control plane at create. Without a release channel GKE still
  # upgrades the control plane on its own. Only the nodes must not upgrade on their own.
  min_master_version = local.kubernetes_version
  # Only the labels of the installation, no platforma-component: GKE copies the
  # labels of the cluster to the node VMs and to the disks that are attached
  # to them. The node pools and the StorageClasses set the component of these
  # resources.
  resource_labels = local.labels

  # GKE cost allocation: the detailed Cloud Billing export to BigQuery also
  # splits the cost of the nodes by the Kubernetes namespace and by the labels
  # of the pods.
  cost_management_config {
    enabled = true
  }

  # UNSPECIFIED = no release channel.
  release_channel {
    channel = local.release_channel
  }

  networking_mode   = "VPC_NATIVE"
  datapath_provider = "ADVANCED_DATAPATH"

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
  }

  # The public endpoint of the control plane. Without the block
  # master_authorized_networks_config, GKE accepts connections from all
  # addresses (the clients still need credentials). With the block, GKE accepts
  # connections only from its CIDRs. The input api_allowed_cidrs gives the CIDRs.
  # When it holds 0.0.0.0/0, the module does not add the block.
  dynamic "master_authorized_networks_config" {
    for_each = local.restrict_api_access ? [1] : []
    content {
      dynamic "cidr_blocks" {
        for_each = module.inputs.kubernetes.api_allowed_cidrs
        content {
          cidr_block   = cidr_blocks.value
          display_name = "allowed-${cidr_blocks.key}"
        }
      }
    }
  }

  # Workload Identity: the Kubernetes ServiceAccounts get cloud identities.
  workload_identity_config {
    workload_pool = local.workload_pool
  }

  # GKE installs and manages the Gateway API CRDs (standard channel) and the
  # GKE Gateway controller, so platforma-tf-cloud-cluster does not install
  # them. The Gateway API channel is not the release channel of the cluster.
  gateway_api_config {
    channel = "CHANNEL_STANDARD"
  }

  addons_config {
    # The GKE Gateway controller needs the load balancer add-on.
    http_load_balancing {
      disabled = false
    }
    # The database, logs and scratch volumes.
    gce_persistent_disk_csi_driver_config {
      enabled = true
    }
    # The workspace is a static NFS PersistentVolume (in-tree NFS); the Filestore CSI driver is
    # not necessary.
    gcp_filestore_csi_driver_config {
      enabled = false
    }
  }

  # Settings of the cluster autoscaler of GKE for the whole cluster. enabled = false turns off
  # only node auto-provisioning (GKE creates no node pools of its own). The autoscaler still
  # scales the node pools of node-pools.tf. BALANCED: no aggressive consolidation. The
  # autoscaler does not remove a node with a pod that has
  # cluster-autoscaler.kubernetes.io/safe-to-evict=false.
  cluster_autoscaling {
    enabled             = false
    autoscaling_profile = "BALANCED"
  }

  maintenance_policy {
    daily_maintenance_window {
      start_time = module.inputs.kubernetes.maintenance_window
    }

    # No node upgrades and no minor upgrades until the end of support of the minor version.
    # GKE still applies patch upgrades to the control plane. It moves the end of the exclusion
    # when the end of support moves.
    dynamic "maintenance_exclusion" {
      for_each = local.block_upgrades ? [1] : []
      content {
        exclusion_name = "platforma-no-node-upgrades"
        start_time     = time_static.exclusion_start[0].rfc3339
        exclusion_options {
          scope             = "NO_MINOR_OR_NODE_UPGRADES"
          end_time_behavior = "UNTIL_END_OF_SUPPORT"
        }
      }
    }

    # The scope NO_MINOR_OR_NODE_UPGRADES needs a release channel. Without a channel GKE
    # accepts only NO_UPGRADES.
    dynamic "maintenance_exclusion" {
      for_each = module.inputs.kubernetes.maintenance_exclusions
      content {
        exclusion_name = maintenance_exclusion.value.name
        start_time     = maintenance_exclusion.value.start_time
        end_time       = maintenance_exclusion.value.end_time
        exclusion_options {
          scope = local.in_channel ? "NO_MINOR_OR_NODE_UPGRADES" : "NO_UPGRADES"
        }
      }
    }
  }

  # Below GKE 1.36.4-gke.1469000 the default node pool exists only for a moment at create. It
  # uses the same node settings as the node pools (node-pools.tf): the node
  # service account, the scopes, the tag and the GKE metadata server.
  dynamic "node_config" {
    for_each = local.legacy_default_pool ? [1] : []
    content {
      service_account = local.node_service_account
      oauth_scopes    = local.node_oauth_scopes
      resource_labels = local.node_pool_labels["system"]
      tags            = [local.node_tag]
      workload_metadata_config {
        mode = "GKE_METADATA"
      }
    }
  }

  # min_master_version is the version at create only. A later plan reads a newer version
  # from GKE, and must not upgrade the cluster. The administrator upgrades in a planned window.
  # The default node pool settings follow the version at create, so they are ignored too.
  lifecycle {
    ignore_changes = [node_config, initial_node_count, min_master_version, remove_default_node_pool]
  }

  depends_on = [
    google_project_service.this,
    google_project_iam_member.nodes,
    terraform_data.checks,
  ]
}

# The start of the maintenance exclusion is the time of the first apply. It
# does not change later.
resource "time_static" "exclusion_start" {
  count = local.block_upgrades ? 1 : 0
}
