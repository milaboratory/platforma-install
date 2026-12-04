# =============================================================================
# Inputs of the module
# =============================================================================
# The object inputs have the type `any` in this file. Their types, their
# default values and their checks are in inputs/variables.tf. The submodule
# inputs/ converts them to their types and refuses unknown keys (typos).
# =============================================================================

# =============================================================================
# Naming and tags
# =============================================================================

variable "name" {
  description = <<-EOT
    The name of the installation. It is the name of the EKS cluster. It is also
    the prefix of the names of most cloud resources and objects that the
    modules create for the installation. The limit leaves space for the name
    limits of most of them, in all clouds. Use 1-18 characters: lowercase
    letters, digits and '-'. Start with a letter, end with a letter or a digit.
    The modules of all clouds use the same rule, so one name works in all
    clouds.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]{0,16}[a-z0-9])?$", var.name))
    error_message = "name: use 1-18 characters: lowercase letters, digits and '-'. Start with a letter. End with a letter or a digit."
  }
}

variable "tags" {
  description = "Tags to put on all cloud resources that the module creates. The module also gives them to the controllers through its output (load balancers, volumes). The module sets the keys platforma-installation, platforma-component and platforma-node-pool itself: do not use them here."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = length(setintersection(keys(var.tags), ["platforma-installation", "platforma-component", "platforma-node-pool"])) == 0
    error_message = "tags: do not set the keys platforma-installation, platforma-component and platforma-node-pool. The module sets them on each resource."
  }
}

# =============================================================================
# Identity
# =============================================================================

variable "run_as" {
  description = <<-EOT
    User and group of the backend pod and of all job pods. They cannot be root.
    The workspace belongs to them: platforma-tf-cloud-cluster makes the EFS access points owned by
    them. cluster_config gives them in cloud_values.run_as.
  EOT
  type        = any
  default     = null
}

variable "iam_permissions_boundary_arn" {
  description = <<-EOT
    ARN of an IAM policy. The module uses it as the permissions boundary of all IAM roles that it
    creates. A boundary limits what an administrator with the right to create roles can give.
    null = no boundary.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.iam_permissions_boundary_arn == null || can(regex("^arn:[a-z-]+:iam::([0-9]{12}|aws):policy/.+$", var.iam_permissions_boundary_arn))
    error_message = "iam_permissions_boundary_arn: give the ARN of an IAM policy (arn:<partition>:iam::<account>:policy/<name>), or null."
  }
}

variable "namespaces" {
  description = <<-EOT
    Namespaces of the Platforma instances. The module binds the cloud identities of the backend and
    of the jobs to the ServiceAccounts in these namespaces. The same list goes to
    cluster_config.namespaces.
  EOT
  type        = list(string)
  default     = ["platforma"]
  nullable    = false

  validation {
    condition     = length(var.namespaces) > 0 && alltrue([for n in var.namespaces : can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", n))])
    error_message = "namespaces: give at least one namespace name (RFC 1123 label)."
  }
}

variable "service_account_names" {
  description = "Names of the Kubernetes ServiceAccounts of the backend and of the jobs. The cloud identities trust these names."
  type        = any
  default     = null
}

# =============================================================================
# Network
# =============================================================================

variable "network" {
  description = <<-EOT
    The VPC of the installation. Two modes:
      - existing_vpc = null: the module creates the VPC, with one public and one private subnet in
        each zone, NAT gateways and an S3 gateway endpoint.
          - vpc_cidr: the CIDR of the VPC.
          - az_count: the number of availability zones, 2 to 4.
          - single_nat_gateway: true makes one NAT gateway for all zones.
          The defaults of these three keys are in network.tf.
      - existing_vpc set: the module uses this VPC and these subnets. It creates no VPC, subnets,
        routes, NAT gateways or S3 endpoint. Do not set vpc_cidr, az_count or single_nat_gateway.
          - private_subnet_ids: one subnet in each zone of the cluster, 2 or more zones. The nodes,
            the EKS control plane and the EFS mount targets go into them. They must have outbound
            access to the internet (for example through NAT or a proxy).
          - public_subnet_ids: one subnet in each zone of private_subnet_ids, no more and no less.
            The external Gateway load balancer goes into them. With gateway.scheme =
            internal, give none: the load balancer goes into the private subnets, and the users
            reach it through a VPN or another private connection to the VPC.
  EOT
  type        = any
  default     = null
}

# =============================================================================
# Cluster
# =============================================================================

variable "kubernetes" {
  description = <<-EOT
    Settings of the EKS cluster and of its control plane.
    - version: the Kubernetes version. The backend requires 1.35 or later.
    - api_allowed_cidrs: required, no default. The networks that can reach the public API
      endpoint, for example ["203.0.113.0/24"]. Give only your own networks: the machines that
      run Terraform and kubectl. ["0.0.0.0/0"] opens the API to the whole internet; set it only
      when you want that.
    - admin_principal_arns: more IAM principals with cluster admin rights. The creator of the
      cluster always has them.
    - log_types: the control plane log types. Empty = no CloudWatch log group.
    - log_retention_days: how long CloudWatch keeps the control plane logs.
  EOT
  type        = any
  default     = null
}

# =============================================================================
# Node pools
# =============================================================================

variable "node_pools" {
  description = <<-EOT
    The node pools. Each pool is one or more EKS managed node groups.
    - system: nodes without label and taint, for the cluster controllers (not a pool of the contract).
    - backend: one node for the backend pod. checks.tf gives the smallest allocatable that the pod needs.
      zone: the availability zone of the backend node group. The database volume is in one zone,
      so the backend node must always start in that zone. null = the first zone of the VPC.
      For a database volume that exists already, give its zone.
    - ui, batch: required job pools. min_size = 0 makes a node group that scales from zero.
    - gpu: optional. Empty node_groups = no GPU pool. Each GPU node group has
      gpu = { type, gpus_per_node, gpu_memory_gib }: the number of GPUs of one node and the memory
      of one GPU, in GiB. type is not used on AWS (the instance type sets the GPU); it is there for
      the same shape as GCP. null = not set.
    - Each job pool has node groups of 2 or more instance types. The jobs request very different
      CPU and memory: when all nodes have the size of the largest job, each small job starts a large
      node, and the jobs cost much more. The cluster autoscaler (expander least-waste) adds a node of
      the node group that leaves the least free CPU and memory.
    - Each node group uses all private subnets: its nodes can start in each zone of the VPC.
    allocatable: what one job can use on one node. null = the module calculates it from the
    instance type. quota: the quota of the queue of the pool. null = max_size x allocatable.
    boot_disk_size_gib: the size of the boot disk of each node, in GiB.
  EOT
  type        = any
  default     = null
}

variable "allocatable_reserve" {
  description = <<-EOT
    What the DaemonSets of the cluster use on each job node: the network plugin, kube-proxy, the CSI
    node plugins and the device plugin. The module subtracts it from the allocatable of the node
    when it calculates the allocatable of one job (cpu, memory_gib).
  EOT
  type        = any
  default     = null
}

variable "provisioning_request" {
  description = <<-EOT
    The ProvisioningRequest class of the CPU jobs (cpu) and of the GPU jobs (gpu). A
    ProvisioningRequest asks the cluster autoscaler for all nodes of one job before the job starts.
    platforma-tf-cloud-cluster installs the autoscaler and the ProvisioningRequest CRD.
    - null class = off: Kueue admits these jobs by quota only.
    - Not set: both use best-effort-atomic-scale-up.autoscaling.x-k8s.io.
    - When the object is set, a key that is not set is off.
    - Without a GPU node group, gpu goes on as null.
  EOT
  type        = any
  default     = null
}

variable "job_nofile_limit" {
  description = "Open files limit (soft and hard) of all containers on the nodes of the cluster. Use at least 500000: some job software opens a very large number of files."
  type        = number
  default     = 1048576
  nullable    = false

  validation {
    condition     = var.job_nofile_limit >= 500000
    error_message = "job_nofile_limit: use at least 500000. With a lower limit, some jobs fail."
  }
}

# =============================================================================
# Storage
# =============================================================================

variable "existing_storages" {
  description = <<-EOT
    Kept data of an earlier installation. A key that is set: the module uses
    that resource and does not create it. A key that is not set (null): the
    module creates the bucket and the file system, and the EBS CSI driver
    creates the database volume.
    - bucket: the name of a kept primary storage bucket (S3), in the region of
      the provider.
    - workspace.file_system_id: the ID of a kept workspace file system (EFS),
      in the region of the provider. The module makes its mount targets.
    - database_volume: the ID of a kept EBS volume of the database. The volume
      must be in the zone of the backend node group (node_pools.backend.zone),
      and namespaces must have one namespace. platforma-tf-cloud-cluster makes
      a static PersistentVolume for it.
  EOT
  type        = any
  default     = null
}

variable "primary_storage" {
  description = <<-EOT
    The primary storage bucket.
    - prefix: the key prefix of Platforma in the bucket.
    - abort_incomplete_multipart_days: the lifecycle rule of a created bucket deletes an incomplete
      multipart upload after this number of days. The rule is recommended, not required.
    - intelligent_tiering: a lifecycle rule of a created bucket moves the objects to S3
      Intelligent-Tiering, instant tiers only, so the backend reads every object as before. An
      object not read for 30 days costs less, and less again after 90 days. S3 charges about $0.01
      per 1,000 objects moved, once, and about $0.0025 per 1,000 objects a month for monitoring.
      Objects under 128 KB stay in S3 Standard. Default: true.
  EOT
  type        = any
  default     = null
}

variable "workspace" {
  description = <<-EOT
    The workspace file system (EFS).
    - throughput_mode: the EFS throughput mode of a created file system.
    - base_path: the directory of the access points on the file system.
  EOT
  type        = any
  default     = null
}

variable "disks" {
  description = <<-EOT
    The EBS volumes that the EBS CSI driver creates (the StorageClasses of
    platforma-tf-cloud-cluster).
    - database, logs: gp3 volumes with iops and throughput_mibps (throughput in MiB/s).
      database applies only to a volume that the EBS CSI driver creates
      (existing_storages.database_volume = null).
    - logs.reclaim_policy: Delete or Retain. Persistence of the logs volume is optional.
    - scratch: the temporary volumes of the jobs.
      - type: gp3, io1 or io2. throughput_mibps applies to gp3 only.
      - The smallest volume follows from iops: gp3 gives at most 500 IOPS per GiB, io1 50, io2
        1000. So the smallest volume is iops / (IOPS per GiB), for example 32Gi for gp3 with 16000
        IOPS.
      - max_size: at least 16Ti, and not more than the type allows (gp3 and io1: 16Ti; io2: 64Ti).
      - encrypted: EBS encryption of the volumes, on by default.
  EOT
  type        = any
  default     = null
}

variable "data_libraries" {
  description = <<-EOT
    The S3 buckets of the data libraries. The backend identity gets read rights on them. The
    library settings themselves (id, name) are values of the backend service.
    - bucket: the name of the bucket. It can be in another account; that account must also allow
      the access (bucket policy).
    - prefix: optional. With a prefix, the backend can list and read only the keys that start with
      it, for example "projects/demo/". Empty = the whole bucket.
    Example: [{ bucket = "my-library-bucket", prefix = "projects/demo/" }]
  EOT
  type        = any
  default     = null
}

variable "jobs_policy_arns" {
  description = "IAM policy ARNs to attach to the cloud identity of the jobs. The jobs need no access to the primary storage or to the data libraries: default = none."
  type        = list(string)
  default     = []
  nullable    = false
}

# =============================================================================
# Entry point: hosts, DNS, TLS and the Gateway load balancer
# =============================================================================

variable "hosts" {
  description = <<-EOT
    The hosts of Platforma, for example ["platforma.example.com"] or ["*.platforma.example.com"].
    '*' matches exactly one label. DNS records and the TLS certificate cover the hosts. The Gateway
    gets one listener for each host. With dns, each host must be in the DNS zone.
  EOT
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(distinct([for h in var.hosts : lower(h)])) == length(var.hosts)
    error_message = "hosts: each host must be in the list one time only."
  }

  validation {
    condition = alltrue([
      for h in var.hosts : can(regex("^(\\*\\.)?([a-z0-9]([-a-z0-9]*[a-z0-9])?\\.)*[a-z0-9]([-a-z0-9]*[a-z0-9])?$", h))
    ])
    error_message = "hosts: each host must be a DNS name in lowercase, for example platforma.example.com. Only the first label can be '*'."
  }
}

variable "dns" {
  description = <<-EOT
    DNS of the hosts. Optional.
    - zone_id: an existing Route 53 public zone.
    - create_zone_name: the module creates a public zone with this name.
    Both null = no DNS. Then platforma-tf-cloud-cluster does not install external-dns.
  EOT
  type        = any
  default     = null
}

variable "tls" {
  description = <<-EOT
    TLS certificate of the hosts. The ALB has one HTTPS listener (port 443) for all Gateway listeners,
    so the certificates are for all hosts together.
    - mode "managed" (default): the module requests one ACM certificate. Its names are all hosts
      (the first host is the domain name, the others are the subject alternative names). The module
      validates it in the DNS zone, so it needs hosts and dns (the zone must be delegated). ACM
      gives at most 10 names to one certificate by default (a quota that you can increase).
    - mode "existing": certificates are ARNs of existing ACM certificates. The first one is the
      default certificate of the listener. The ALB selects one of the others by the host (SNI).
      Give at least one. You make sure that these certificates cover all hosts.
    - mode "none": no certificate. The Gateway listeners are plain HTTP and Platforma is not
      reachable over TLS (tests only: the Desktop App requires TLS).
    certificates: set it only with mode "existing".
  EOT
  type        = any
  default     = null
}

variable "gateway" {
  description = <<-EOT
    The settings of the load balancer of the entry point. The users (Desktop App) reach Platforma
    through a Kubernetes Gateway. On AWS, the Gateway is one ALB (Application Load Balancer).
    platforma-tf-cloud-cluster creates the Gateway, and the AWS Load Balancer Controller creates
    the ALB for it. This module creates the security group of the ALB. It gives the security
    group, the scheme and the idle timeout to platforma-tf-cloud-cluster in the output
    (platforma_infrastructure.gateway).
    - allowed_cidrs: the networks of the users that can reach the ALB (rules of the security group).
    - scheme: external (the ALB is in the public subnets and has public addresses) or
      internal (the ALB is in the private subnets; the users reach it through a VPN or another
      private connection to the VPC).
    - idle_timeout_seconds: the ALB idle timeout. platforma-tf-cloud-cluster sets it. Use at least
      300 s: this is more than the longest pause in a gRPC stream. The ALB accepts at most 4000 s.
      The backend sets no gRPC keepalive, so this value is the time that an idle stream stays open.
  EOT
  type        = any
  default     = null
}

# =============================================================================
# Registries and registry mirrors
# =============================================================================

variable "registries" {
  description = <<-EOT
    The registries of the backend. platforma-tf-cloud-cluster copies them to
    cluster_config.cloud_values.registries.
    - default_docker_registry: the registry path of the software images of the jobs. It replaces
      the default path containers.pl-open.science/milaboratories/pl-containers. Empty = the
      default path. With registry_mirrors.software.enabled and an empty value, the module sets the
      path of the software cache (the same images). A value that you set always wins.
    - trusted_docker_registries: more registries that the backend can pull images from. The
      backend compares the host only (the part before the first '/'). The default registry and
      default_docker_registry are always trusted.
    - assets_registry_url: the URL that replaces the default assets registry
      (https://bin.pl-open.science/). Empty = the default.
  EOT
  type        = any
  default     = null
}

variable "registry_mirrors" {
  description = <<-EOT
    ECR pull-through caches of the images. Both caches are on by default.
    - software = { enabled, upstream }: a cache of the software images of the jobs
      (milaboratories/pl-containers). When registries.default_docker_registry is empty, the module
      uses the path of this cache in its place.
    - backend = { enabled, upstream }: a cache of the backend image (milaboratories/platforma).
      Its path is in the output registries.backend_image_repository. The hand-off gives it to
      platforma-tf-services, which uses it for the backend pod when the administrator gives no
      backend image.
    - upstream: ECR supports only https://quay.io,
      https://public.ecr.aws and https://registry.k8s.io here.
    enabled = false: the module makes no cache. The jobs pull their software images from
    registries.default_docker_registry, or from containers.pl-open.science when it is empty. The
    backend pulls its image from the Platforma release registry.
  EOT
  type        = any
  default     = null
}
