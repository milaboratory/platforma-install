# =============================================================================
# Values that many files of the module read
# =============================================================================
# The module configures the cluster-wide objects that depend on AWS: the Gateway
# API CRDs, the CSI drivers and the StorageClasses, the cloud controllers (AWS
# Load Balancer Controller, cluster autoscaler, external-dns), the GPU device
# plugin and the Gateway. Its output cluster_config is the input of
# platforma-tf-services-cluster.
#
# The nodes have the IMDS hop limit 1, so a pod in the pod network cannot read
# IMDS (the instance metadata service). Each controller that calls AWS APIs
# gets its region (and the VPC, when it needs it) from its values: the AWS Load
# Balancer Controller (region, vpcId), the cluster autoscaler (awsRegion), the
# EBS CSI controller (controller.region), external-dns (AWS_DEFAULT_REGION).
# The EFS CSI controller has no region setting: it reads the region from the
# label topology.kubernetes.io/region of its node. The NVIDIA device plugin and
# gpu-node-ready call no AWS API.
#
# This file has no resources. A value that only one file uses is in that file.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Contract
  # ---------------------------------------------------------------------------
  # The contract version of the output cluster_config.
  contract_version = 1

  # ---------------------------------------------------------------------------
  # The hand-off of platforma-tf-cloud-base
  # ---------------------------------------------------------------------------
  infra       = var.platforma_infrastructure
  cluster     = local.infra.cluster
  region      = local.infra.region
  tags        = local.infra.tags
  controllers = local.infra.identity.controllers
  disks       = local.infra.storage.disks

  # ---------------------------------------------------------------------------
  # Tags of the cloud resources that the controllers create
  # ---------------------------------------------------------------------------
  # local.tags holds the tag platforma-installation and the tags of the
  # administrator. Each cloud resource also gets the tag platforma-component:
  # what the resource is for. platforma-tf-cloud-base uses the same key and
  # sets it on its own resources.
  #   database, logs, scratch: the EBS volumes of the StorageClass with
  #                            this name (storage.tf);
  #   workspace:               the EFS access points (storage.tf);
  #   entry-point:             the load balancer of the Gateway and its
  #                            target groups (gateway.tf).
  component_tag_key = "platforma-component"
  component_tags = {
    for c in ["database", "logs", "scratch", "workspace", "entry-point"] : c => merge(local.tags, { (local.component_tag_key) = c })
  }

  # ---------------------------------------------------------------------------
  # Switches
  # ---------------------------------------------------------------------------
  has_gpu     = contains(keys(local.infra.node_pools), "gpu")
  dns_enabled = local.infra.gateway.dns.zone_id != null
  tls_enabled = local.infra.gateway.tls.mode != "none"

  # The ProvisioningRequest class of each kind of job, from platforma-tf-cloud-base
  # (null = off; without a GPU pool, gpu is null). A ProvisioningRequest asks the
  # cluster autoscaler for all nodes of one job at one time.
  # The CRD and the autoscaler flag come with the autoscaler of this module only,
  # so install = false gives no class.
  provisioning_request = {
    cpu = module.inputs.components.cluster_autoscaler.install ? local.infra.autoscaling.provisioning_request.cpu : null
    gpu = module.inputs.components.cluster_autoscaler.install ? local.infra.autoscaling.provisioning_request.gpu : null
  }
  # True when at least one kind of job has a class. Then the module installs the
  # CRD and turns on ProvisioningRequests in the autoscaler.
  provisioning_request_any = anytrue([for c in values(local.provisioning_request) : c != null])

  # ---------------------------------------------------------------------------
  # Pinned versions
  # ---------------------------------------------------------------------------
  # A repository input changes only the source of a chart, not its version.
  # Some versions must match a file of this module or of platforma-tf-cloud-base:
  #   - load_balancer_controller: the IAM policy file of platforma-tf-cloud-base
  #     (policies/aws-load-balancer-controller-v3.6.2.json) is for this version.
  #     Update both together.
  #   - cluster_autoscaler_image: the local chart charts/provisioning-request-crd
  #     holds the ProvisioningRequest CRD of this autoscaler version (1.35.0).
  #     Update both together.
  #   - The local chart charts/gateway-api-crds holds the Gateway API CRDs v1.6.0,
  #     the version that the AWS Load Balancer Controller 3.6 is built for.
  #     Update it together with load_balancer_controller.
  versions = {
    load_balancer_controller = "3.6.2"
    cluster_autoscaler       = "9.59.0"
    cluster_autoscaler_image = "v1.35.0"
    ebs_csi                  = "2.67.2"
    efs_csi                  = "4.5.4"
    external_dns             = "1.23.0"
    nvidia_device_plugin     = "0.20.1"
  }

  # ---------------------------------------------------------------------------
  # Helm releases
  # ---------------------------------------------------------------------------
  # The cluster components run in kube-system.
  system_namespace = "kube-system"

  # A release of a controller waits until its pods are ready, at most this time.
  # Thus the objects that need the controller (for example the StorageClasses
  # and the Gateway) come after a working controller.
  helm_timeout_seconds = 600

  # ---------------------------------------------------------------------------
  # ServiceAccounts with IRSA
  # ---------------------------------------------------------------------------
  # The ServiceAccount values of each controller chart, and of the backend and
  # the jobs (cluster_config). The annotations come from platforma-tf-cloud-base:
  # the IRSA annotation gives the IAM role to the pods of the ServiceAccount.
  service_accounts = {
    for k, c in merge(local.controllers, { backend = local.infra.identity.backend, jobs = local.infra.identity.jobs }) : k => {
      create      = true
      name        = c.service_account
      annotations = c.annotations
    }
  }

  # ---------------------------------------------------------------------------
  # Kubernetes labels
  # ---------------------------------------------------------------------------
  # The labels of the Kubernetes objects that the module creates directly.
  kubernetes_labels = {
    "app.kubernetes.io/part-of"    = "platforma"
    "app.kubernetes.io/managed-by" = "terraform"
  }
}
