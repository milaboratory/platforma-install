# =============================================================================
# Workspace: one static NFS PersistentVolume for each namespace
# =============================================================================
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
# =============================================================================

locals {
  # A short name for the workspace part of the hand-off.
  workspace = local.infra.storage.workspace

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
  default_init_image = "containers.pl-open.science/milaboratories/pl-containers:busybox.1.37.0"
  init_image         = module.inputs.components.workspace_init.image != null ? module.inputs.components.workspace_init.image : local.default_init_image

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
