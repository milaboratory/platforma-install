# =============================================================================
# Storage: the CSI drivers and the StorageClasses of Platforma
# =============================================================================
# A CSI (Container Storage Interface) driver creates and attaches the volumes
# of the pods. A StorageClass tells the driver what kind of volume to create.
# The flow, in the order of the resources in this file:
#   1. The EBS CSI driver: block volumes (database, logs, scratch).
#   2. The EFS CSI driver: access points on the workspace file system.
#   3. The StorageClasses. Their names come from names.storage_classes. The
#      settings of the volumes come from platforma-tf-cloud-base (the input
#      disks, and workspace.base_path).
#   4. A static PersistentVolume for a kept database volume (optional).
# =============================================================================

# =============================================================================
# 1. EBS CSI driver
# =============================================================================

resource "helm_release" "ebs_csi" {
  count = module.inputs.components.ebs_csi.install ? 1 : 0

  name       = "aws-ebs-csi-driver"
  namespace  = local.controllers.ebs_csi.namespace
  repository = module.inputs.components.ebs_csi.repository
  chart      = "aws-ebs-csi-driver"
  version    = local.versions.ebs_csi
  wait       = true
  timeout    = local.helm_timeout_seconds

  values = [yamlencode({
    # The driver puts these tags on each volume that it creates. The tag platforma-component is
    # not here: each StorageClass sets it (below).
    controller = {
      region          = local.region
      extraVolumeTags = local.tags
      serviceAccount  = local.service_accounts.ebs_csi
    }
    # The node plugin runs on all nodes, also on the tainted pools. It is not in the host network,
    # so it cannot read IMDS: it reads the metadata of its node from the Kubernetes API.
    node = {
      tolerateAllTaints = true
      metadataSources   = "kubernetes"
    }
    # The module creates the StorageClasses itself (below).
    storageClasses = []
  })]
}

# =============================================================================
# 2. EFS CSI driver
# =============================================================================

resource "helm_release" "efs_csi" {
  count = module.inputs.components.efs_csi.install ? 1 : 0

  name       = "aws-efs-csi-driver"
  namespace  = local.controllers.efs_csi.namespace
  repository = module.inputs.components.efs_csi.repository
  chart      = "aws-efs-csi-driver"
  version    = local.versions.efs_csi
  wait       = true
  timeout    = local.helm_timeout_seconds

  # The chart and the driver have no region setting. The controller is not in the host
  # network, so its IMDS request fails, and it reads the region and the zone from the labels of its
  # node through the Kubernetes API (CSI_NODE_NAME). The node plugin is in the host network.
  values = [yamlencode({
    # The driver puts these tags on each access point that it creates. Only the workspace
    # StorageClass uses this driver, so the component is workspace.
    controller = {
      tags           = local.component_tags["workspace"]
      serviceAccount = local.service_accounts.efs_csi
    }
    # The node plugin runs on all nodes, also on the tainted pools.
    node = { tolerations = [{ operator = "Exists" }] }
    # The module creates the StorageClasses itself (below).
    storageClasses = []
  })]
}

# =============================================================================
# 3. StorageClasses
# =============================================================================

locals {
  # Each EBS volume gets the tag Name=<installation>-<namespace>-<PVC name>.
  ebs_volume_name_tag = "Name=${local.infra.name}-{{ .PVCNamespace }}-{{ .PVCName }}"

  # The EBS StorageClasses. All are ReadWriteOnce block volumes that the driver creates in the
  # zone of the pod (WaitForFirstConsumer).
  #   - database: the volume of the database of the backend. It is kept (Retain).
  #   - logs: the volume of the logs of the backend. Persistence is optional
  #     (disks.logs.reclaim_policy of platforma-tf-cloud-base).
  #   - scratch: an ephemeral volume of a job pod. It goes with the pod (Delete).
  #     Expansion is off: the backend sets the size of a scratch volume when it
  #     creates the volume, and the size does not change later.
  ebs_storage_classes = {
    database = {
      name                   = module.inputs.names.storage_classes.database
      reclaim_policy         = "Retain"
      allow_volume_expansion = true
      type                   = "gp3"
      iops                   = local.disks.database.iops
      throughput_mibps       = local.disks.database.throughput_mibps
      encrypted              = true
    }
    logs = {
      name                   = module.inputs.names.storage_classes.logs
      reclaim_policy         = local.disks.logs.reclaim_policy
      allow_volume_expansion = true
      type                   = "gp3"
      iops                   = local.disks.logs.iops
      throughput_mibps       = local.disks.logs.throughput_mibps
      encrypted              = true
    }
    scratch = {
      name                   = module.inputs.names.storage_classes.scratch
      reclaim_policy         = "Delete"
      allow_volume_expansion = false
      type                   = local.disks.scratch.type
      iops                   = local.disks.scratch.iops
      throughput_mibps       = local.disks.scratch.throughput_mibps
      encrypted              = local.disks.scratch.encrypted
    }
  }
}

resource "kubernetes_storage_class_v1" "ebs" {
  for_each = local.ebs_storage_classes

  metadata {
    name   = each.value.name
    labels = local.kubernetes_labels
  }
  storage_provisioner    = "ebs.csi.aws.com"
  volume_binding_mode    = "WaitForFirstConsumer"
  reclaim_policy         = each.value.reclaim_policy
  allow_volume_expansion = each.value.allow_volume_expansion
  parameters = merge(
    {
      type                 = each.value.type
      iops                 = tostring(each.value.iops)
      encrypted            = tostring(each.value.encrypted)
      "tagSpecification_1" = local.ebs_volume_name_tag
      # The component of the volume is the key of its StorageClass: database, logs or scratch.
      "tagSpecification_2" = "${local.component_tag_key}=${each.key}"
    },
    # throughput is a gp3 setting only.
    each.value.type == "gp3" ? { throughput = tostring(each.value.throughput_mibps) } : {},
  )

  depends_on = [helm_release.ebs_csi]
}

# Workspace: EFS, ReadWriteMany, kept. Each volume is an access point. Its root directory has the
# owner run_as.user and the group run_as.group. Mode 770: the run_as user (the owner) and the
# run_as group can read, write and enter the directory. Other users have no access. The mode is
# fixed by the contract: it is not an input. The Platforma pods run as this user and group, so
# they can write without a change of the owner. The numbers come from run_as of
# platforma-tf-cloud-base, their one source. The access point sets the same user and group that
# the pods have: no effective change of the user ID.
# lookupcache=positive: the client keeps no cache of absent names. So the backend sees a new file
# of a job at once.
resource "kubernetes_storage_class_v1" "workspace" {
  metadata {
    name   = module.inputs.names.storage_classes.workspace
    labels = local.kubernetes_labels
  }
  storage_provisioner    = "efs.csi.aws.com"
  volume_binding_mode    = "Immediate"
  reclaim_policy         = "Retain"
  allow_volume_expansion = true
  mount_options          = ["tls", "lookupcache=positive"]
  parameters = {
    provisioningMode = "efs-ap"
    fileSystemId     = local.infra.storage.workspace.file_system_id
    directoryPerms   = "770"
    uid              = tostring(local.infra.run_as.user)
    gid              = tostring(local.infra.run_as.group)
    basePath         = local.infra.storage.workspace.base_path
  }

  depends_on = [helm_release.efs_csi]
}

# =============================================================================
# 4. Static PersistentVolume of a kept database volume
# =============================================================================
# platforma-tf-cloud-base gives storage.database_volume when its input
# existing_storages.database_volume names an EBS volume. Then this module makes
# a static PersistentVolume for that volume, and gives its name in
# cluster_config.cloud_values.volumes.database.volume_name. The claim of the
# backend binds to it, and the EBS CSI driver creates no new volume.
# - The capacity is the size of the volume. The claim must not ask for more.
# - The node affinity holds the zone of the volume: an EBS volume attaches only
#   to a node of its zone. The scheduler puts the backend pod in that zone.
# - Reclaim Retain: a delete of the PersistentVolume does not touch the volume.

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
    storage_class_name               = kubernetes_storage_class_v1.ebs["database"].metadata[0].name

    persistent_volume_source {
      csi {
        driver        = "ebs.csi.aws.com"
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
