# =============================================================================
# Inputs
# =============================================================================
# The object inputs have the type `any` in this file. Their types, their
# default values and their checks are in inputs/variables.tf. The submodule
# inputs/ converts them to their types and refuses unknown keys (typos).
# =============================================================================

# -----------------------------------------------------------------------------
# Location and naming
# -----------------------------------------------------------------------------

variable "project_id" {
  description = "The ID of the Google Cloud project for all resources of the installation."
  type        = string
}

variable "region" {
  description = <<-EOT
    The region of the network, the bucket, the registry mirrors and the NAT.
    Example: europe-west1.
  EOT
  type        = string
}

variable "zone" {
  description = <<-EOT
    The zone of the zonal GKE cluster, of its system and backend node pools,
    and of the zonal Filestore instance. It must be in var.region.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+-[a-z]$", var.zone))
    error_message = "zone must be a zone name, for example europe-west1-b."
  }

  validation {
    condition     = startswith(var.zone, "${var.region}-")
    error_message = "zone ${var.zone} is not in the region ${var.region}."
  }
}

variable "name" {
  description = <<-EOT
    The name of the installation. It is the name of the GKE cluster. It is also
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

variable "labels" {
  description = <<-EOT
    Labels for each cloud resource that supports labels: the cluster, the node
    VMs, the disks that the CSI driver creates, the bucket, the Filestore
    instance, the registry mirrors and the addresses. The module sets the keys
    platforma-installation, platforma-component and platforma-node-pool
    itself: do not use them here.
  EOT
  type        = map(string)
  nullable    = false
  default     = {}

  validation {
    condition     = length(setintersection(keys(var.labels), ["platforma-installation", "platforma-component", "platforma-node-pool"])) == 0
    error_message = "labels: do not set the keys platforma-installation, platforma-component and platforma-node-pool. The module sets them on each resource."
  }
}

variable "enable_apis" {
  description = <<-EOT
    Enable the Google APIs that the module needs. The module never disables an
    API at destroy: other workloads of the project can use it.
  EOT
  type        = bool
  nullable    = false
  default     = true
}

# -----------------------------------------------------------------------------
# Namespaces and ServiceAccounts of Platforma
# -----------------------------------------------------------------------------

variable "namespaces" {
  description = <<-EOT
    The namespaces of the Platforma instances: one instance in each namespace.
    The module binds the cloud identity to the backend ServiceAccount in each of
    these namespaces. The namespaces do not have to exist yet.
  EOT
  type        = list(string)
  nullable    = false
  default     = ["platforma"]

  validation {
    condition     = length(var.namespaces) > 0 && alltrue([for n in var.namespaces : can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", n))])
    error_message = "namespaces must hold at least one namespace name (RFC 1123 label)."
  }
}

variable "service_account_names" {
  description = <<-EOT
    The names of the Kubernetes ServiceAccounts of the backend and of the jobs.
    The chart creates them. The module binds the backend name to the backend
    Google service account. The jobs get no cloud identity.
  EOT
  type        = any
  default     = null
}

variable "run_as" {
  description = <<-EOT
    The user and the group of the backend pod and of the job pods (default
    1010:1010). The workspace directories are owned by them. It must be the
    same as runAs of the backend service.
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Network
# -----------------------------------------------------------------------------

variable "network" {
  description = <<-EOT
    The VPC of the installation. The module creates the VPC, one subnet with
    the secondary ranges of the pods and the services, a Cloud Router with Cloud
    NAT (the nodes have private IP addresses only), and a firewall rule for the
    health checks of the load balancers.
    - nodes_cidr, pods_cidr, services_cidr: the ranges of the subnet.
    - proxy_only_cidr: the proxy-only subnet of the regional internal load
      balancer. The module creates it only with gateway.scheme = internal. It
      must not overlap the other ranges. The mask must be /26 or larger (/23 is
      recommended).
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Kubernetes cluster
# -----------------------------------------------------------------------------

variable "kubernetes" {
  description = <<-EOT
    The GKE cluster.
    - release_channel: REGULAR (default), STABLE, RAPID, EXTENDED or
      UNSPECIFIED (no channel). GKE refuses a new cluster without a channel,
      except for some old projects. In a channel, GKE needs auto_upgrade = true
      on the node pools.
    - block_node_upgrades: true (default) = in a channel, the module adds the
      maintenance exclusion "platforma-no-node-upgrades" with the scope
      NO_MINOR_OR_NODE_UPGRADES, until the end of support of the minor version.
      Thus GKE does not upgrade the nodes on its own. A node upgrade drains the
      node, and the running jobs fail. GKE still upgrades the control plane to
      new patch versions. It also forces an upgrade at the end of support.
      false = GKE upgrades the nodes on its own.
    - version_prefix: the Kubernetes version of a new cluster, for example
      "1.36." for the latest 1.36 patch. null = the latest version that GKE
      offers in the zone. The module reads the version at plan and sets it only
      at create. A later plan does not upgrade the cluster or the nodes.
    - min_version: the lowest version that the module accepts. Platforma needs
      1.35 or later. On GKE 1.35 the managed Gateway API CRDs are below v1.5.0,
      and Platforma needs v1.5.0 or later. Thus the default is 1.36.
    - api_allowed_cidrs: required, no default. The CIDRs that can reach the
      public endpoint of the control plane (the Kubernetes API), for example
      ["203.0.113.0/24"]. Give only your own networks: the machines that run
      Terraform and kubectl. The module sets the GKE master authorized networks
      to these CIDRs, with the names "allowed-<index>". ["0.0.0.0/0"] opens the
      API to the whole internet: the module then does not restrict the access.
      Set it only when you want that.
    - deletion_protection: refuse to delete the cluster with Terraform.
    - maintenance_window: a daily window ("HH:MM" UTC). In this window GKE
      upgrades the control plane and repairs nodes. In a release channel GKE
      also upgrades the nodes in it. A node upgrade drains the node.
    - maintenance_exclusions: more time windows without upgrades. In a release
      channel the scope is NO_MINOR_OR_NODE_UPGRADES. Without a channel, GKE
      accepts only the scope NO_UPGRADES (at most 30 days).
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Node pools
# -----------------------------------------------------------------------------

variable "node_pools" {
  description = <<-EOT
    The node pools. One node group is one GKE node pool, with the name of the
    group.
    - system: one node group "system" in var.zone. No label and no taint. It
      runs the components of the cluster.
    - backend: one node group "backend" in var.zone, the zone of the database
      volume. The label and the taint platforma.bio/pool=backend.
    - ui, batch, gpu: the job pools. Each one is a list of node groups.
      - The nodes have the label and the taint platforma.bio/pool=<pool>, and
        the label platforma.bio/node-group=<name of the group>.
      - ui and batch are required. gpu is optional: no node groups = no GPU
        pool.
      - Each job pool needs node groups of 2 or more machine types. The jobs
        request very different CPU and memory. When all nodes have the size of
        the largest job, each small job starts a large node, and the jobs cost
        much more. The GKE autoscaler adds a node of the cheapest node group
        that can hold the waiting pods.
      - zones: the zones of the node group. null = job_zones. Use it when a
        GPU type is not in all zones.
    - The nodes do not upgrade on their own. In a release channel:
      auto_upgrade = true (GKE needs it) and the maintenance exclusion of
      kubernetes.block_node_upgrades. Without a channel: auto_upgrade = false.
      auto_repair = true in both cases.
    - min_size, max_size: the total number of nodes of the group, in all its
      zones. min_size = 0 lets the group scale from zero.
    - boot_disk_type: null = hyperdisk-balanced for the machine series that
      support only Hyperdisk, else pd-balanced.
    - boot_disk_size_gib: the size of the boot disk of each node, in GiB.
    - allocatable: what one job can use on one node. null = the GKE allocatable
      formula minus allocatable_reserve (the DaemonSets). Measure it on a real
      node, and set it when you know it.
    - quota: the quota of the queue of the pool (ui, batch and gpu only):
      cpu and memory_gib, and gpus for gpu. null = max_size x allocatable.
    - gpu: the GPU of a gpu node group (required there): type (for example
      nvidia-l4), gpus_per_node, and gpu_memory_gib (the memory of one GPU,
      the value of the label platforma.bio/gpu-memory-gib).
    - spot: system only. A Spot reclaim stops a running job or the backend.
  EOT
  type        = any
  default     = null
}

variable "job_zones" {
  description = <<-EOT
    The zones of the node groups of the job pools (ui, batch, gpu), in
    var.region. A node group uses the zones of this list where its machine type
    exists.
    - Several zones are recommended: when one zone has no free machines of a
      type, the autoscaler adds the node in another zone.
    - [] = all zones of var.region.
    - [var.zone] keeps all nodes in one zone.
    The system and backend node groups are always in var.zone.
  EOT
  type        = list(string)
  nullable    = false
  default     = []
}

variable "allocatable_reserve" {
  description = <<-EOT
    What the module subtracts from the GKE allocatable of one node to get what
    one job can use.
    - cpu, memory_gib: the requests of the GKE DaemonSets (anetd, fluentbit,
      gke-metadata-server, gke-metrics-agent, netd, node-local-dns, pdcsi-node,
      collector). Default: 0.7 CPU and 1 GiB. Measured on GKE 1.36
      (n4-standard-2): 0.48 CPU, 0.85 GiB.
    - memory_fraction: the part of the nominal memory of the machine type that
      the node does not show as capacity (the kernel keeps it). Default: 0.03.
      Measured: about 3 %.
  EOT
  type        = any
  default     = null
}

variable "provisioning_request" {
  description = <<-EOT
    The ProvisioningRequest class of the CPU jobs (cpu) and of the GPU jobs
    (gpu). A ProvisioningRequest asks the cluster autoscaler for all nodes of
    one job before the job starts. GKE has the autoscaler and the
    ProvisioningRequest API built in.
    - null class = off: Kueue admits these jobs by quota only.
    - null (not set): both use best-effort-atomic-scale-up.autoscaling.x-k8s.io.
    - When the object is set, a key that is not set is off.
    - Without a GPU node group, gpu goes on as null.
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Node identity
# -----------------------------------------------------------------------------

variable "node_service_account" {
  description = <<-EOT
    The Google service account of the nodes.
    - email: an existing service account. null = the module creates one.
      The module grants no project role to an existing account. It gives the
      account the reader role on the registry caches (registry_mirrors). It must
      have the role roles/container.defaultNodeServiceAccount on the project,
      or the nodes write no logs and no metrics:
      gcloud projects add-iam-policy-binding <project> --member="serviceAccount:<email>" --role="roles/container.defaultNodeServiceAccount"
    - grant_project_roles: give the created account the role
      roles/container.defaultNodeServiceAccount on the project (logs and
      metrics of the nodes). This changes the IAM policy of the project.
      false = no grant: the plan shows a warning with the command above, and
      a project admin must grant the role.
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Storage
# -----------------------------------------------------------------------------

variable "existing_storages" {
  description = <<-EOT
    Kept data of an earlier installation. A key that is set: the module uses
    that resource and does not create it. A key that is not set (null): the
    module creates the bucket and the Filestore instance, and the PD CSI
    driver creates the database disk.
    - bucket: the name of a kept primary storage bucket (GCS).
    - workspace: a kept NFS share (a kept Filestore instance): ip_address,
      share_name, capacity_gib. The share must be reachable from the VPC
      network of this module.
    - database_volume: the name of a kept disk of the database. The disk must
      be in var.zone (the zone of the backend node pool), and namespaces must
      have one namespace. platforma-tf-cloud-cluster makes a static
      PersistentVolume for it.
  EOT
  type        = any
  default     = null
}

variable "primary_storage" {
  description = <<-EOT
    The primary storage bucket (kept data).
    The name of a created bucket is "<name>-primary-<project number>". To use
    a bucket with another name, give it in existing_storages.bucket.
    - prefix: the prefix of the objects of the backend.
    - abort_incomplete_multipart_days: the recommended lifecycle rule of a
      created bucket (7 days). 0 = no rule.
  EOT
  type        = any
  default     = null
}

variable "data_libraries" {
  description = <<-EOT
    The GCS buckets of the data libraries. The backend Google service account
    gets read rights on them (roles/storage.objectViewer). The library settings
    themselves (id, name) are values of the backend service.
    - bucket: the name of the bucket. It can be in another project.
    - prefix: optional. With a prefix, the backend can read only the objects
      whose names start with it, for example "projects/demo/". It can still
      list the names of all objects of the bucket (a limit of Cloud Storage
      IAM), but the backend itself lists only under the prefix. The bucket must have uniform bucket-level access. Empty = the whole
      bucket.
    Example: [{ bucket = "my-library-bucket", prefix = "projects/demo/" }]
  EOT
  type        = any
  default     = null
}

variable "workspace" {
  description = <<-EOT
    The workspace file system (kept data): a Filestore instance, mounted over
    NFSv3.
    - tier: BASIC_HDD (min 1024 GiB), BASIC_SSD (min 2560 GiB), ZONAL (min
      1024 GiB) or REGIONAL (min 1024 GiB).
    - capacity_gib: the size of the share.
    - share_name: the name of the file share.
    - deletion_protection: refuse to delete the instance (ZONAL and REGIONAL
      tiers only). Default true: the workspace is kept data. Set false for a
      test that deletes all.
    The module creates the instance only when existing_storages.workspace is
    null.
  EOT
  type        = any
  default     = null
}

variable "disks" {
  description = <<-EOT
    The block volumes that the PD CSI driver creates (the StorageClasses of
    platforma-tf-cloud-cluster).
    - database and logs: the minimum IOPS is not defined yet. database
      applies only to a disk that the PD CSI driver creates
      (existing_storages.database_volume = null).
    - logs.reclaim_policy: Delete (default) or Retain. Persistence of the logs
      volume is optional.
    - scratch: the temporary volumes of the jobs. Recommended: 16000 IOPS and
      1000 MiB/s.
    - type: hyperdisk-balanced (IOPS and throughput do not depend on the size)
      or pd-ssd / pd-balanced (they grow with the size).
    - iops, throughput_mibps: for hyperdisk-balanced only.
    The machine series of the pools that mount a volume must support its type:
    the backend pool for database and logs, the ui, batch and gpu pools for
    scratch.
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Entry point: address, TLS, DNS
# -----------------------------------------------------------------------------

variable "gateway" {
  description = <<-EOT
    The load balancer of the entry point: its type and the networks that can
    reach it. It does not name the Gateway object: the input names.gateway of
    platforma-tf-cloud-cluster has the names (name, namespace, section_name).
    - scheme "external" (default): a global external Application Load Balancer
      (GatewayClass gke-l7-global-external-managed) on a static global external
      address. The users reach it over the internet.
    - scheme "internal": a regional internal Application Load Balancer
      (GatewayClass gke-l7-rilb) on a static regional internal address in the
      subnet of the nodes. It has no public address. The users reach it through
      a VPN or another private connection to the VPC, in var.region. The module
      also creates the proxy-only subnet (network.proxy_only_cidr) and a
      firewall rule from it to the backend port. See tls and dns for what
      changes.
    - allowed_cidrs: the networks of the users that can reach the entry point,
      for example ["203.0.113.0/24"]. Default ["0.0.0.0/0"] = all addresses,
      and no policy. A list without "0.0.0.0/0" restricts the addresses: the
      module creates a Cloud Armor backend security policy (global for
      "external", regional in var.region for "internal"). The policy allows
      these networks and refuses all other addresses with HTTP 403. The
      GCPBackendPolicy of the backend Service gets the policy. The address of
      the entry point is IPv4 only. A Cloud Armor policy has a cost.
  EOT
  type        = any
  default     = null
}

variable "hosts" {
  description = <<-EOT
    The hosts of Platforma (network.hosts of the backend service). '*' matches
    exactly one label. The DNS records and the TLS certificate cover them. The
    Gateway gets one listener for each host. At least one host is necessary.
    Only with tls.mode = none (tests) can the list be empty: then the Gateway
    has one listener without hostname.
  EOT
  type        = list(string)
  nullable    = false
  default     = []
}

variable "tls" {
  description = <<-EOT
    The TLS certificate of the Gateway listeners.
    - mode "managed" (default): a Google-managed certificate of Certificate
      Manager, with DNS authorization in dns.managed_zone. It needs hosts and
      dns.managed_zone. The zone must be public: the certificate authority
      checks the DNS authorization records. With gateway.scheme = internal, the
      certificate and its DNS authorizations are regional (in var.region, DNS
      authorization type PER_PROJECT_RECORD).
    - mode "existing": existing Compute Engine SSL certificates (pre-shared
      certificates). The module does not read their keys. With
      gateway.scheme = external: global SSL certificates. With gateway.scheme =
      internal: regional self-managed SSL certificates in var.region.
    - mode "none": no TLS. The Gateway listener is HTTP. The Desktop App needs
      TLS: use this mode for tests only.
    - certificates: mode "existing" only. The names of the SSL certificates.
      At least one is necessary.
  EOT
  type        = any
  default     = null
}

variable "dns" {
  description = <<-EOT
    The Cloud DNS zone of the hosts.
    - managed_zone: the name of the zone. null = no DNS records. The module
      creates an A record for each host to the static address of the Gateway,
      and the DNS authorization records of Certificate Manager.
    - project_id: the project of the zone. null = project_id.
    With gateway.scheme = internal, the A records point to the private address.
    The zone can be public (each resolver gets the private address) or private
    (only the networks that the zone is bound to, or that forward to it, get the
    address). tls.mode = managed needs a public zone.
  EOT
  type        = any
  default     = null
}

# -----------------------------------------------------------------------------
# Registry mirrors and registries
# -----------------------------------------------------------------------------

variable "registry_mirrors" {
  description = <<-EOT
    Artifact Registry remote repositories (pull-through caches). Both caches
    are on by default.
    - software = { enabled, upstream }: a cache of the software images of the
      jobs (milaboratories/pl-containers). Default upstream:
      https://containers.pl-open.science. When
      registries.default_docker_registry is empty, the module uses the path of
      this cache in its place.
    - backend = { enabled, upstream }: a cache of the backend image
      (milaboratories/platforma). Default upstream: https://quay.io. Its path
      is in the output registries.backend_image_repository. The hand-off
      gives it to platforma-tf-services, which uses it for the backend pod
      when the administrator gives no backend image.
    - grant_node_access: give the node service account the role
      roles/artifactregistry.reader on the caches. It needs the permission
      artifactregistry.repositories.setIamPolicy. false = the nodes cannot pull
      from the caches, and the module does not use their paths.
  EOT
  type        = any
  default     = null
}

variable "registries" {
  description = <<-EOT
    The registries of the backend. platforma-tf-cloud-cluster copies them to
    cluster_config.cloud_values.registries.
    - default_docker_registry: a registry, cache or mirror of the software
      images of the public blocks. It replaces
      containers.pl-open.science/milaboratories/pl-containers in the image
      names. Empty = the path of the software cache (registry_mirrors.software),
      or no change when that cache is off or the nodes cannot read it.
    - trusted_docker_registries: more registry hosts for the software of
      custom blocks.
    - assets_registry_url: the URL of the static assets. It replaces
      https://bin.pl-open.science/. Empty = no change.
  EOT
  type        = any
  default     = null
}
