# =============================================================================
# Storage
# =============================================================================
# - The StorageClasses of the block volumes (names from names.storage_classes).
# - A static PersistentVolume for a kept database disk (optional).
# The workspace (NFS) is in workspace.tf.
# =============================================================================

locals {
  # A short name for the disks part of the hand-off.
  disks = local.infra.storage.disks

  # The PD CSI driver puts the labels of the StorageClass on each disk that it
  # creates (parameter "labels", "key=value" pairs with ","). Each disk gets
  # the labels of the installation and the label platforma-component: the key
  # of its StorageClass (database, logs or scratch). platforma-tf-cloud-base
  # uses the same label key on its own resources.
  component_label_key = "platforma-component"
  disk_labels = {
    for c in ["database", "logs", "scratch"] : c => join(",", [
      for k, v in merge(local.labels, { (local.component_label_key) = c }) : "${k}=${v}"
    ])
  }
}

# -----------------------------------------------------------------------------
# Block volumes: database, logs, scratch
# -----------------------------------------------------------------------------
# The PD CSI driver creates the disks. All three classes use
# WaitForFirstConsumer: the driver creates the disk in the zone of the pod.

locals {
  # The settings of each block volume class.
  # - database: kept data. reclaim Retain: the disk stays when its claim is
  #   deleted.
  # - logs: persistence is optional. The reclaim policy comes from
  #   disks.logs.reclaim_policy of platforma-tf-cloud-base (default Delete).
  # - scratch: the temporary volume of a job. The disk goes with its claim.
  #   Expansion is off: the backend sets the size of a scratch volume when it
  #   creates the volume, and the size does not change later.
  #   The class exists only when disks.scratch.enabled is true.
  pd_storage_classes = merge(
    {
      database = { reclaim_policy = "Retain", allow_volume_expansion = true }
      logs     = { reclaim_policy = local.disks.logs.reclaim_policy, allow_volume_expansion = true }
    },
    local.disks.scratch.enabled ? {
      scratch = { reclaim_policy = "Delete", allow_volume_expansion = false }
    } : {},
  )

  # Hyperdisk Balanced sets the IOPS and the throughput apart from the size.
  # Persistent Disk types get no such parameters.
  hyperdisk_parameters = {
    for k in ["database", "logs", "scratch"] : k => local.disks[k].type == "hyperdisk-balanced" ? {
      "provisioned-iops-on-create"       = tostring(local.disks[k].iops)
      "provisioned-throughput-on-create" = "${local.disks[k].throughput_mibps}Mi"
    } : {}
  }
}

resource "kubernetes_storage_class_v1" "pd" {
  for_each = local.pd_storage_classes

  metadata {
    name   = module.inputs.names.storage_classes[each.key]
    labels = local.kubernetes_labels
  }
  storage_provisioner    = "pd.csi.storage.gke.io"
  reclaim_policy         = each.value.reclaim_policy
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = each.value.allow_volume_expansion
  parameters = merge({
    type                        = local.disks[each.key].type
    "csi.storage.k8s.io/fstype" = "ext4"
    labels                      = local.disk_labels[each.key]
  }, local.hyperdisk_parameters[each.key])
}

# -----------------------------------------------------------------------------
# Static PersistentVolume of a kept database disk
# -----------------------------------------------------------------------------
# platforma-tf-cloud-base gives storage.database_volume when its input
# existing_storages.database_volume names a disk. Then this module makes a
# static PersistentVolume for that disk, and gives its name in
# cluster_config.cloud_values.volumes.database.volume_name. The claim of the
# backend binds to it, and the PD CSI driver creates no new disk.
# - The capacity is the size of the disk. The claim must not ask for more.
# - The node affinity holds the zone of the disk: a zonal disk attaches only
#   to a node of its zone. The scheduler puts the backend pod in that zone.
# - Reclaim Retain: a delete of the PersistentVolume does not touch the disk.

locals {
  database_volume = try(local.infra.storage.database_volume, null)

  # The name of the static PersistentVolume: "<database StorageClass>-kept".
  # Empty = no static PersistentVolume.
  database_volume_name = local.database_volume != null ? "${module.inputs.names.storage_classes.database}-kept" : ""
}

resource "kubernetes_persistent_volume_v1" "database_kept" {
  count = local.database_volume != null ? 1 : 0

  metadata {
    name   = local.database_volume_name
    labels = local.kubernetes_labels
  }

  spec {
    capacity = {
      storage = "${local.database_volume.size_gib}Gi"
    }
    access_modes                     = ["ReadWriteOnce"]
    persistent_volume_reclaim_policy = "Retain"
    storage_class_name               = kubernetes_storage_class_v1.pd["database"].metadata[0].name

    persistent_volume_source {
      csi {
        driver        = "pd.csi.storage.gke.io"
        volume_handle = local.database_volume.volume_handle
        fs_type       = "ext4"
      }
    }

    node_affinity {
      required {
        node_selector_term {
          match_expressions {
            key      = "topology.kubernetes.io/zone"
            operator = "In"
            values   = [local.database_volume.zone]
          }
        }
      }
    }
  }
}
