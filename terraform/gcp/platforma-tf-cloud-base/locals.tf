# =============================================================================
# Shared values of the module
# =============================================================================
# This file holds the values that many files read. A value that only one file
# reads is in that file.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Hand-off to platforma-tf-cloud-cluster
  # ---------------------------------------------------------------------------
  # The cloud and the version of the hand-off object platforma_infrastructure
  # (outputs.tf). platforma-tf-cloud-cluster of GCP accepts only this cloud and
  # only this version (strict equality). Change the version only together with
  # the shape of the object and with the check in platforma-tf-cloud-cluster.
  cloud               = "gcp"
  cloud_infra_version = 1

  # ---------------------------------------------------------------------------
  # Labels and names
  # ---------------------------------------------------------------------------
  # Each cloud resource of the installation that supports labels gets two
  # labels:
  #   - platforma-installation = <name>: the installation that owns the
  #     resource;
  #   - platforma-component = <component>: what the resource is for.
  # The node VMs get platforma-node-pool = <pool> instead of
  # platforma-component. GKE copies the labels of a node pool to the disks
  # that are attached to its nodes, so one key for both would hide the
  # component of the disks. Both clouds use the same keys.
  # With these labels, you can find all resources of an installation, and you
  # can split the bill by installation, by component and by node pool. The AWS module uses
  # the same keys as tags. A GCP label key cannot hold "/" or ".", so the keys
  # have only lowercase letters and "-".
  # The labels of the input come first. The two keys of the module come last,
  # so an input label cannot change them (variables.tf also refuses them).
  installation_label_key = "platforma-installation"
  component_label_key    = "platforma-component"
  node_pool_label_key    = "platforma-node-pool"

  # The labels of the installation, without the component. The cluster gets
  # these labels only: GKE copies the labels of the cluster to the node VMs
  # and to the disks that are attached to them. The output gives these labels
  # to platforma-tf-cloud-cluster. That module adds the component of the disks
  # that the CSI driver creates.
  labels = merge(var.labels, {
    (local.installation_label_key) = var.name
  })

  # The labels of each component. A resource takes the map of its component,
  # for example: labels = local.component_labels["entry-point"].
  #   primary-storage: the primary storage bucket.
  #   workspace:       the Filestore instance.
  #   entry-point:     the static address, the certificate, its DNS
  #                    authorizations and its map.
  #   registry-mirrors: the Artifact Registry remote repositories.
  # The network, the firewall rules, the routers, the service accounts and
  # the DNS records support no labels.
  # platforma-tf-cloud-cluster adds the components database, logs and scratch
  # (the disks of the StorageClasses).
  component_names = [
    "primary-storage",
    "workspace",
    "entry-point",
    "registry-mirrors",
  ]
  component_labels = {
    for c in local.component_names : c => merge(local.labels, { (local.component_label_key) = c })
  }

  # The labels of the node VMs of each pool (node pool resource_labels). For
  # example: resource_labels = local.node_pool_labels["batch"].
  node_pool_labels = {
    for p in concat(["system", "backend"], local.job_pool_names) : p => merge(local.labels, { (local.node_pool_label_key) = p })
  }

  # The network tag of all nodes. The firewall rules (network.tf) select the
  # nodes by this tag.
  node_tag = "${var.name}-node"

  # The access scopes of the node VMs. "cloud-platform" lets the IAM roles of
  # the node service account decide what the nodes can do. The short-lived
  # default node pool (cluster.tf) and the node pools (node-pools.tf) use the
  # same node settings.
  node_oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]

  # true when the module writes DNS records into a Cloud DNS zone.
  dns_enabled = module.inputs.dns.managed_zone != null
}

# The project number is a part of the default bucket name (storage.tf) and of
# the hand-off (outputs.tf).
data "google_project" "this" {
  project_id = var.project_id
}
