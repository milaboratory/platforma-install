# =============================================================================
# Storage
# =============================================================================
# - The StorageClasses of Platforma (names from names.storage_classes).
# - The workspace: one static NFS PersistentVolume for each namespace, on the
#   Filestore share of platforma-tf-cloud-base, and a Job that makes the
#   directories.
# - A static PersistentVolume for a kept database disk (optional).
# =============================================================================

locals {
  # Short names for the storage parts of the hand-off.
  disks     = local.infra.storage.disks
  workspace = local.infra.storage.workspace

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
# Workspace
# -----------------------------------------------------------------------------
# Why a static PersistentVolume with the in-tree NFS volume source:
# - ReadWriteMany: NFS.
# - Close-to-open consistency: the NFS client default ("cto").
#   "lookupcache=positive": the client does not cache absent names. Thus a
#   file that the backend node saw as absent is found at once after a job
#   writes it on another node.
# - POSIX: Filestore keeps hard links, inode numbers, atomic rename and chmod
#   (NFSv3).
# - No noexec: Kubernetes does not add it, and the mount options
#   (local.workspace_mount_options) do not have it. The jobs run programs from
#   the workspace.
# - Hard mounts: an NFS error stops the I/O until the server is back. A soft
#   mount gives an I/O error to the backend or to the job.
# - Ownership: Filestore keeps the UIDs (no squash). The init Job makes the
#   directory owned by run_as, so the backend and the jobs (one user and group)
#   read and write all files.
# - Kept data: reclaim Retain. A delete of the PersistentVolume does not touch
#   the files.
# - No extra controller: the kubelet mounts the share. The Filestore CSI driver
#   would make a new Filestore instance for each claim, and a kept workspace
#   needs the same instance.

locals {
  # The name of the workspace PersistentVolume. With more than one namespace,
  # the module adds "-<namespace>".
  workspace_volume_name = "platforma-workspace"

  # The NFS mount options of the workspace (see the list above): NFSv3 over
  # TCP, hard mounts, close-to-open consistency (the NFS default, no "nocto"),
  # no cache of absent names, and no noexec.
  workspace_mount_options = ["nfsvers=3", "proto=tcp", "hard", "timeo=600", "retrans=3", "lookupcache=positive"]

  # One static NFS PersistentVolume for each namespace: a PersistentVolume
  # binds to one claim only. Each one is a directory of the share:
  # /<share>/<namespace>.
  workspace_volumes = {
    for ns in local.namespaces : ns => {
      name = length(local.namespaces) == 1 ? local.workspace_volume_name : "${local.workspace_volume_name}-${ns}"
      path = "/${local.workspace.share_name}/${ns}"
    }
  }

  # Any small image with sh, mkdir, chown and chmod works. The default is a
  # busybox image from containers.pl-open.science/milaboratories/pl-containers,
  # the repository of all helper images of Platforma.
  init_image = module.inputs.components.workspace_init.image != null ? module.inputs.components.workspace_init.image : "containers.pl-open.science/milaboratories/pl-containers:busybox.1.37.0"

  # The command of the init Job: one line for each namespace, then a list of
  # the share for the log of the Job. Mode 770: the run_as user (the owner)
  # and the run_as group can read, write and enter the directory. Other users
  # have no access.
  workspace_init_script = join("\n", concat(
    [
      for ns in local.namespaces :
      "mkdir -p /share/${ns} && chown ${local.infra.run_as.user}:${local.infra.run_as.group} /share/${ns} && chmod 770 /share/${ns}"
    ],
    ["ls -ln /share"]
  ))
}

resource "kubernetes_storage_class_v1" "workspace" {
  metadata {
    name   = module.inputs.names.storage_classes.workspace
    labels = local.kubernetes_labels
  }
  # No provisioner: a claim of this class binds to a static PersistentVolume.
  storage_provisioner = "kubernetes.io/no-provisioner"
  reclaim_policy      = "Retain"
  volume_binding_mode = "Immediate"
}

resource "kubernetes_persistent_volume_v1" "workspace" {
  for_each = local.workspace_volumes

  metadata {
    name = each.value.name
    labels = merge(local.kubernetes_labels, {
      "platforma.bio/namespace" = each.key
    })
  }

  spec {
    capacity = {
      storage = "${local.workspace.capacity_gib}Gi"
    }
    access_modes                     = ["ReadWriteMany"]
    persistent_volume_reclaim_policy = "Retain"
    storage_class_name               = kubernetes_storage_class_v1.workspace.metadata[0].name
    mount_options                    = local.workspace_mount_options

    persistent_volume_source {
      nfs {
        server = local.workspace.ip_address
        path   = each.value.path
      }
    }
  }

  depends_on = [kubernetes_job_v1.workspace_init, terraform_data.destroy_cleanup]
}

# Makes /<share>/<namespace> for each namespace, owned by run_as. The Job runs
# in kube-system: that namespace exists before any namespace of Platforma.
resource "kubernetes_job_v1" "workspace_init" {
  count = module.inputs.components.workspace_init.install ? 1 : 0

  metadata {
    name      = "platforma-workspace-init"
    namespace = "kube-system"
  }

  spec {
    backoff_limit = 3

    template {
      metadata {
        labels = { "app.kubernetes.io/name" = "platforma-workspace-init" }
      }

      spec {
        restart_policy = "OnFailure"

        container {
          name    = "init"
          image   = local.init_image
          command = ["/bin/sh", "-ec", local.workspace_init_script]

          # root can change the owner of the directories.
          security_context {
            run_as_user = 0
          }

          volume_mount {
            name       = "share"
            mount_path = "/share"
          }
        }

        volume {
          name = "share"
          nfs {
            server = local.workspace.ip_address
            path   = "/${local.workspace.share_name}"
          }
        }
      }
    }
  }

  wait_for_completion = true

  timeouts {
    create = "10m"
    update = "10m"
  }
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
