# =============================================================================
# Values that many files of the module read
# =============================================================================
# This file holds the version of the module pair, the data of the AWS account
# and the tags. It has no resources. A value that only one or two files use is
# in the file of its topic: for example, the node label keys are in
# node-pools.tf.
# =============================================================================

# The region, the account and the partition of the AWS provider that the root
# gives. The partition is "aws" in the commercial regions. It is part of each
# ARN (arn:<partition>:...).
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  # ---------------------------------------------------------------------------
  # Module pair
  # ---------------------------------------------------------------------------
  # platforma-tf-cloud-cluster for AWS reads the output of this module. It
  # refuses an output with another cloud or another cloud_infra_version.
  # Increase the version when the shape of the output changes.
  cloud               = "aws"
  cloud_infra_version = 1

  # ---------------------------------------------------------------------------
  # AWS account
  # ---------------------------------------------------------------------------
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  # ---------------------------------------------------------------------------
  # Tags
  # ---------------------------------------------------------------------------
  # Each cloud resource of the installation gets two tags:
  #   - platforma-installation = <name>: the installation that owns the
  #     resource;
  #   - platforma-component = <component>: what the resource is for.
  # The resources of the nodes get platforma-node-pool = <pool> instead of
  # platforma-component. GKE copies the labels of a node pool to the disks
  # that are attached to its nodes, so one key for both would hide the
  # component of the disks. Both clouds use the same keys.
  # With these tags, you can find all resources of an installation, and you
  # can split the bill by installation, by component and by node pool. The GCP module uses
  # the same keys as labels. A GCP label key cannot contain '/' or '.', so the
  # keys have only lowercase letters and '-'.
  # The tags of the input come first. The two keys of the module come last,
  # so an input tag cannot change them (variables.tf also refuses them).
  installation_tag_key = "platforma-installation"
  component_tag_key    = "platforma-component"
  node_pool_tag_key    = "platforma-node-pool"

  # The tags of the installation, without the component. The output gives
  # them to platforma-tf-cloud-cluster. That module adds the component of each
  # resource that the controllers create (volumes, load balancers).
  tags = merge(var.tags, {
    (local.installation_tag_key) = var.name
  })

  # The tags of each component. A resource takes the map of its component, for
  # example: tags = local.component_tags["network"].
  #   network:         the VPC, the subnets, the NAT gateways, the routes, the
  #                    S3 gateway endpoint.
  #   cluster:         the EKS cluster, its log group, its OIDC provider, its
  #                    access entries.
  #   identity:        the IAM roles and policies.
  #   primary-storage: the primary storage bucket.
  #   workspace:       the workspace file system and its security group.
  #   entry-point:     the DNS zone, the TLS certificate, the security group
  #                    of the Gateway load balancer.
  #   registry-mirrors: the cached repositories of the registry mirrors.
  # platforma-tf-cloud-cluster adds the components database, logs and scratch
  # (EBS volumes), workspace (EFS access points) and entry-point (the load
  # balancer).
  component_names = [
    "network",
    "cluster",
    "identity",
    "primary-storage",
    "workspace",
    "entry-point",
    "registry-mirrors",
  ]
  component_tags = {
    for c in local.component_names : c => merge(local.tags, { (local.component_tag_key) = c })
  }

  # The tags of the nodes of each pool: the node groups, their launch
  # templates, and the instances, boot disks and network interfaces of the
  # nodes. For example: tags = local.node_pool_tags["batch"].
  node_pool_tags = {
    for p in concat(["system", "backend"], local.job_pool_names) : p => merge(local.tags, { (local.node_pool_tag_key) = p })
  }
}
