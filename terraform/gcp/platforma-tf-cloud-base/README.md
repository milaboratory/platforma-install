# platforma-tf-cloud-base (GCP)

The first module of the GCP module pair. It creates all cloud resources of one Platforma
installation on Google Cloud. Root: `cloud`. Rights: cloud admin.

It creates the GKE cluster, but it configures nothing inside the cluster: it has no Kubernetes
provider. The next module, `platforma-tf-cloud-cluster` of GCP, reads the output
`platforma_infrastructure` of this module from a JSON file.

Start with [`../../GUIDE.md`](../../GUIDE.md) for the whole installation.

## Terms

The words that more than one module uses (root, hand-off file, module pair, node group,
allocatable, ProvisioningRequest, certificate map, pre-shared certificate, proxy-only subnet,
Hyperdisk, NEG) are in the [Terms of the installation](../../GUIDE.md#terms). The hand-off object
of this module is its output `platforma_infrastructure`. This list has the words of this module
only.

- **GKE node pool**: a group of VMs of the same machine type in a GKE cluster. The GKE cluster
  autoscaler adds and removes the nodes of a node pool between its minimum and maximum size.
- **Workload Identity**: a GKE feature. A Kubernetes ServiceAccount gets the rights of a Google
  service account, with no key file.
- **Filestore**: the managed NFS service of Google Cloud. It holds the workspace of Platforma.
- **Certificate Manager**: a Google Cloud service that makes and renews TLS certificates. It checks
  the ownership of a domain through a DNS record (DNS authorization).
- **Release channel**: a GKE upgrade track (REGULAR, STABLE, RAPID, EXTENDED). GKE upgrades the
  clusters of a channel on its own.
- **Maintenance exclusion**: a time window in which GKE does not upgrade the cluster or its nodes.

## Usage

```hcl
module "cloud_base" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/gcp/platforma-tf-cloud-base?ref=<release tag>"

  project_id = "my-project"
  region     = "europe-west1"
  zone       = "europe-west1-b"
  name       = "platforma"
  hosts      = ["platforma.example.com"]
  tls        = { mode = "existing", certificates = ["platforma-example-cert"] }
}
```

See `../examples/` for complete roots.

## What It Creates

| File | Content |
|---|---|
| `apis.tf` | `google_project_service` for each API (never disabled at destroy) |
| `network.tf` | VPC, subnet with the pod and service ranges, Cloud Router and Cloud NAT, firewall rule for the load balancer health checks; with `gateway.scheme = internal`: proxy-only subnet and firewall rule from it to the backend |
| `cluster.tf` | zonal GKE cluster: the latest GKE version at create, the REGULAR release channel by default with the maintenance exclusion `platforma-no-node-upgrades`, private nodes, Workload Identity, Gateway API (standard channel), PD CSI driver, autoscaler profile `BALANCED`, maintenance window and exclusions |
| `node-pools.tf` | one GKE node pool for each node group: `system` and `backend` in `zone`, the node groups of `ui`, `batch` and `gpu` (optional) in their zones; the node labels and taints; the zones of each node group |
| `allocatable.tf` | helper: the allocatable of one node of each node group |
| `identity.tf` | node service account; the Google service account of the backend with Workload Identity (the jobs get none); IAM on the primary bucket and on the data library buckets |
| `storage.tf` | primary storage bucket (GCS), Filestore instance of the workspace (kept data), read of a kept database disk, size limits of the scratch volumes |
| `entry-point.tf` | static address of the Gateway (global external, or regional internal with `gateway.scheme = internal`); optional Certificate Manager certificate with DNS authorization (regional for internal); optional A records in Cloud DNS; optional Cloud Armor policy for `gateway.allowed_cidrs` (global for external, regional for internal) |
| `registry-mirrors.tf` | Artifact Registry remote repositories: cache of `containers.pl-open.science` and of `quay.io` |
| `checks.tf` | plan-time checks that need more than one input or a value from Google Cloud |
| `locals.tf` | values that many files read: the hand-off version, the labels of each component, the node tag |
| `outputs.tf` | `platforma_infrastructure`, `cluster_connection` |
| `inputs.tf`, `inputs/` | the types, defaults and checks of the object inputs; refuses unknown keys |

## Inputs

Each object input is strict: an unknown key (a typo) at any depth stops the plan. `variables.tf`
declares the object inputs with the type `any`. Their types, default values and checks are in
`inputs/variables.tf`. If an input contains a value that is known only after apply, the check of
this input occurs at apply, before the module changes resources.

See `variables.tf`: each input has a description. The main ones:

| Input | Default | Note |
|---|---|---|
| `project_id`, `region`, `zone`, `name` | — | `name` is the cluster name and the prefix of all names |
| `labels` | `{}` | on each resource that supports labels, also on the disks that the CSI driver creates. Do not use the keys `platforma-installation` and `platforma-component`: the module sets them. See "Labels and Billing" |
| `namespaces` | `["platforma"]` | the module binds the backend identity in each namespace; the namespaces do not have to exist yet |
| `service_account_names` | `platforma-backend`, `platforma-jobs` | the names of the Kubernetes ServiceAccounts that the chart creates |
| `run_as` | `1010:1010` | the owner of the workspace directories; the same as runAs of the backend service |
| `kubernetes` | REGULAR channel; `block_node_upgrades = true`; the latest version of the channel; `min_version = 1.36`; `api_allowed_cidrs`: no default, required | see [Kubernetes Version and Upgrades](#kubernetes-version-and-upgrades). `api_allowed_cidrs`: the CIDRs that can reach the Kubernetes API. Give your own networks. With `0.0.0.0/0` in the list, the API is open to the whole internet and the module does not restrict the access; else the GKE master authorized networks get these CIDRs (names `allowed-<index>`) |
| `node_pools` | system e2-standard-4, backend n4-standard-8; ui: n4-standard-2 and n4-standard-4; batch: n4-standard-4, n4-standard-16 and n4-highmem-32; gpu off | each job pool needs node groups of 2 or more machine types. `quota` of a job pool: the quota of its queue; `null` = `max_size × allocatable`. A gpu node group needs `gpu = { type, gpus_per_node, gpu_memory_gib }` |
| `job_zones` | `[]` = all zones of the region | the zones of the job node groups; a node group uses the zones where its machine type exists; `zones` of a node group overrides it |
| `allocatable_reserve` | 0.7 CPU, 1 GiB, 3 % of the memory | the part of a node that the GKE DaemonSets and the kernel use |
| `provisioning_request` | `best-effort-atomic-scale-up.autoscaling.x-k8s.io` for CPU and GPU jobs | `null` for a kind of job = no ProvisioningRequest |
| `existing_storages` | `{}` | kept data of an earlier installation: `bucket` (name), `workspace` (`{ip_address, share_name, capacity_gib}` of a kept NFS share), `database_volume` (disk name in `zone`). A key that is set: the module uses that resource and does not create it. See "Destroy and Kept Data" |
| `primary_storage` | new bucket `<name>-primary-<project number>` | `prefix`, `abort_incomplete_multipart_days`. A bucket with another name: `existing_storages.bucket` |
| `data_libraries` | `[]` | buckets of the data libraries, `[{ bucket, prefix }]`; see [Data Libraries](#data-libraries) |
| `workspace` | ZONAL 1024 GiB, `deletion_protection = true` | the Filestore instance; only when `existing_storages.workspace` is not set |
| `disks` | hyperdisk-balanced; scratch 16000 IOPS / 1000 MiB/s; `logs.reclaim_policy = "Delete"` | `logs.reclaim_policy`: `Delete` or `Retain` |
| `network` | nodes `10.10.0.0/20`, pods `10.16.0.0/14`, services `10.20.0.0/20`, proxy-only `10.24.0.0/23` | the proxy-only range is used only with `gateway.scheme = internal` |
| `gateway` | `scheme = "external"`, `allowed_cidrs = ["0.0.0.0/0"]` | `scheme`: `external` or `internal`; see [Private Entry Point](#private-entry-point). `allowed_cidrs`: the networks of the users that can reach the entry point. A list without `0.0.0.0/0` restricts the addresses: the module creates a Cloud Armor backend security policy (global for `external`, regional for `internal`) that allows the list and refuses all other addresses with HTTP 403. The default `["0.0.0.0/0"]` creates no policy. The address of the entry point is IPv4 only. A Cloud Armor policy has a cost |
| `hosts`, `tls`, `dns` | no hosts; `tls.mode = "managed"`; no DNS zone | at least one host; only `tls.mode = none` (tests only) accepts no hosts. `tls.mode`: `managed` (a Google-managed certificate; needs `dns.managed_zone`), `existing` (the pre-shared SSL certificates of `tls.certificates`) or `none` |
| `registry_mirrors` | both caches on | `software` and `backend`, each `{ enabled, upstream }`; `grant_node_access` |
| `registries` | all empty | the registries of the backend. An empty `default_docker_registry` gets the path of the software cache |

### Kubernetes Version and Upgrades

- GKE refuses a new cluster without a release channel, except for some old projects.
- In a channel, GKE needs automatic node upgrades on. So the module adds a maintenance exclusion
  (`block_node_upgrades = true`): GKE does not upgrade the nodes on its own. A node upgrade drains
  the node, and the running jobs fail.
- `block_node_upgrades = false` turns on automatic node upgrades. Then GKE upgrades the nodes and
  stops the running jobs.
- `min_version = 1.35` works too, but the Gateway API CRDs of GKE 1.35 are below v1.5.0.

### Data Libraries

Each library is a bucket, and optionally a prefix in it. The backend gets
`roles/storage.objectViewer` on the bucket. With a prefix, the grant has an IAM condition: the
backend can read only the objects whose names start with the prefix. Cloud Storage gives the list
permission on the bucket, not on objects, so the backend can still list the names of all objects
of the bucket. This is not a risk to the data: the backend itself lists only under the prefix of
the library, and it cannot read the other objects. A bucket with a prefix must have uniform bucket-level access (IAM conditions need
it). The same input shape works for the AWS module.

```hcl
data_libraries = [
  { bucket = "my-library-bucket", prefix = "projects/demo/" },
]
```

For a bucket in another project, the administrator needs the right to change the IAM policy of
that bucket: the module adds the grant to the bucket itself.

## Outputs

- `platforma_infrastructure`: one object with `cloud = "gcp"` and `cloud_infra_version = 1`, the
  autoscaling settings (`autoscaling.provisioning_request`), the namespaces, `run_as`, `identity`
  (`backend` and `jobs`, each `{ service_account, annotations }`), the node pools with their
  selectors, tolerations, allocatable (also of the backend node; it goes on to
  `cluster_config.cloud_values.backend.allocatable`) and quota, `storage` (`disks`, `workspace`,
  `database_volume`, `primary.gcs`), `gateway` (`scheme`, `hosts`, `tls = { mode, certificates,
  certificate_map }`, `dns = { managed_zone, project_id }`, and `class_name`, `address_name`,
  `address`, `security_policy` (the Cloud Armor policy, or `null`)), and the registries. It holds no credentials.
- `cluster_connection = { endpoint, ca_certificate }`: the address of the Kubernetes API
  (`https://` and the GKE endpoint) and the CA certificate (PEM, base64). The roots `cluster` and
  `services` configure their providers from it. No module reads it. It holds no token.

## Resources

| Resource | What it does and why | File |
|---|---|---|
| `google_container_cluster.this` | the zonal cluster, with GKE cost allocation on (see "Labels and Billing"). The version from `data.google_container_engine_versions.this` is set only at create (`lifecycle.ignore_changes`), so a later plan does not upgrade the cluster | `cluster.tf` |
| `time_static.exclusion_start` | the start of the maintenance exclusion `platforma-no-node-upgrades` (scope `NO_MINOR_OR_NODE_UPGRADES`, until the end of support of the minor version) | `cluster.tf` |
| `google_container_node_pool.this` | one node pool for each node group, with the label and taint `platforma.bio/pool=<pool>` (`system` without them) and the label `platforma.bio/node-group=<name>` on the job nodes. Autoscaling from `min_size` to `max_size`, `location_policy = ANY`, surge upgrade with `max_unavailable = 0`, `auto_repair = true`. GPU node groups: `guest_accelerator` with driver install and the label `platforma.bio/gpu-memory-gib` | `node-pools.tf` |
| `terraform_data.checks` | plan-time checks: the zones, the machine types, the backend node size (at least 7 CPU, 24 GiB allocatable), amd64 job nodes, the disk types of the machine series, the hosts and TLS, the cluster version | `checks.tf` |
| `google_compute_network.this`, `google_compute_subnetwork.nodes`, `google_compute_router.this`, `google_compute_router_nat.this` | the VPC; the nodes have private addresses and reach the license server and the registries through Cloud NAT. GKE nodes take the time (NTP) from the metadata server | `network.tf` |
| `google_compute_firewall.lb_health_checks` | the health checks of the load balancers reach the backend pods (gRPC port and HTTP health port) | `network.tf` |
| `google_compute_subnetwork.proxy_only`, `google_compute_firewall.lb_proxies` | `gateway.scheme = internal` only: the proxies of the internal load balancer | `network.tf` |
| `google_compute_global_address.gateway` or `google_compute_address.gateway` | the static address of the Gateway | `entry-point.tf` |
| `google_certificate_manager_*`, `google_dns_record_set.*` | the TLS certificate with its DNS authorizations (and a certificate map for the external Gateway), the A records of the hosts | `entry-point.tf` |
| `google_storage_bucket.primary` | the primary storage, when `existing_storages.bucket` is not set. `prevent_destroy`, `force_destroy = false`. One lifecycle rule only: abort incomplete multipart uploads. Public access prevention does not block signed links | `storage.tf` |
| `data.google_compute_disk.database` | reads a kept database disk (`existing_storages.database_volume`) in `zone`. The output gives its handle, zone and size to `platforma-tf-cloud-cluster` | `storage.tf` |
| `google_filestore_instance.workspace` | the workspace, when `existing_storages.workspace` is not set (NFSv3, no squash, VPC ranges only, `prevent_destroy`, deletion protection on by default for ZONAL and REGIONAL) | `storage.tf` |
| `google_service_account.nodes`, `google_project_iam_member.nodes` | the node identity; logs and metrics of the nodes | `identity.tf` |
| `google_service_account.backend`, `google_service_account_iam_member.workload_identity` | the backend identity, bound to the backend ServiceAccount of each namespace. The jobs get no Google identity | `identity.tf` |
| `google_service_account_iam_member.backend_signs` | the backend signs the links to the primary storage (signBlob, through the Token Creator role on its own account) | `identity.tf` |
| `google_storage_bucket_iam_member.backend`, `google_storage_bucket_iam_member.data_libraries` | `roles/storage.objectUser` on the primary bucket; `roles/storage.objectViewer` on the library buckets | `identity.tf` |
| `google_artifact_registry_repository.mirror`, `google_artifact_registry_repository_iam_member.nodes` | the image caches, and the read right of the nodes on them | `registry-mirrors.tf` |

## Labels and Billing

Each cloud resource of the installation that supports labels gets two labels. The module sets them
on its own resources. `platforma-tf-cloud-cluster` sets them on the disks that the CSI driver
creates.

| Key | Value |
|---|---|
| `platforma-installation` | the input `name`: the installation that owns the resource |
| `platforma-component` | what the resource is for. See the next table |
| `platforma-node-pool` | only on the node VMs, instead of `platforma-component`: the pool (`system`, `backend`, `ui`, `batch`, `gpu`). GKE copies the labels of a node pool to the disks that are attached to its nodes. With a separate key, the disks keep their `platforma-component` |

| `platforma-component` | Resources |
|---|---|
| `primary-storage` | the primary storage bucket |
| `workspace` | the Filestore instance |
| `database`, `logs`, `scratch` | the disks of the StorageClass of the same name (`platforma-tf-cloud-cluster`) |
| `entry-point` | the static address of the Gateway, the Certificate Manager certificate, its DNS authorizations, its map and map entries |
| `registry-mirrors` | the Artifact Registry remote repositories |

The labels of the input `labels` are also on each resource. The keys of the module always win.

- The cluster gets only `platforma-installation` and the input labels. GKE copies the labels of
  the cluster to the node VMs and to the disks that are attached to them. A component label on the
  cluster could replace the component of these resources.
- These resources support no labels: the VPC network, the subnets, the router, Cloud NAT, the
  firewall rules, the service accounts, the IAM bindings and the DNS records.
- The load balancer of the Gateway is a resource of the GKE Gateway controller. It gets no labels
  of the module.

To find all resources of an installation, search for the label
`platforma-installation:<name>` (for example in Cloud Asset Inventory:
`gcloud asset search-all-resources --query="labels.platforma-installation=<name>"`).

To split the bill by installation and by component:

- The Cloud Billing reports group and filter the costs by label keys ("Label keys" in the
  "Group by" list). This needs billing account permissions. The reports show the cost of a label
  only from the time when the label is on the resource.
- The Cloud Billing export to BigQuery has the labels of each resource in the column `labels`.
- GKE cost allocation is on (`cost_management_config`). It splits the cost of the nodes between
  the pods, by their CPU and memory requests. The detailed usage cost export to BigQuery then has
  the labels `goog-k8s-cluster-name`, `k8s-namespace` and `k8s-label/<pod label key>`. The data
  is only in the detailed usage cost export: set it up for the billing account. The first data
  can take up to 3 days.

## Rights of the Administrator

The administrator applies and destroys the root `cloud`.

- The project must have a billing account:
  `gcloud billing projects link <project> --billing-account=<billing account ID>`. Without it,
  Google Cloud refuses to make the cluster, the VMs and Filestore.
- With `enable_apis = true` (the default), the module enables these APIs (`apis.tf`):
  `compute`, `container`, `file`, `storage`, `iam`, `iamcredentials`, `artifactregistry`; also
  `certificatemanager` with `tls.mode = "managed"`, and `dns` with
  `dns.managed_zone` (each one `<name>.googleapis.com`). They stay on after a destroy. With
  `enable_apis = false`, enable them before the apply.
- The predefined roles on the project (the project owner has all of them):

| Role | For | Necessary |
|---|---|---|
| `roles/compute.networkAdmin` | the network, the subnets, the router and the NAT, the addresses | always |
| `roles/compute.securityAdmin` | the firewall rules | always |
| `roles/container.clusterAdmin` | the GKE cluster and its node pools | always |
| `roles/iam.serviceAccountUser` | the nodes run as the node service account | always |
| `roles/iam.serviceAccountAdmin` | the service accounts and their IAM policy (`iam.serviceAccounts.setIamPolicy`: Workload Identity and the signing right of the backend) | always |
| `roles/storage.admin` | the bucket and its IAM policy | always |
| `roles/file.editor` | the Filestore instance | always |
| `roles/serviceusage.serviceUsageAdmin` | enable the APIs (`apis.tf`) | with `enable_apis = true` |
| `roles/artifactregistry.admin` | the image caches and their IAM policy (`artifactregistry.repositories.setIamPolicy`) | with `registry_mirrors` |
| `roles/certificatemanager.editor` | the certificate and its DNS authorizations | with `tls.mode = "managed"` |
| `roles/dns.admin`, in the project of the zone | the DNS records | with `dns.managed_zone` |
| `roles/resourcemanager.projectIamAdmin` | the project role of the node service account | with `node_service_account.grant_project_roles = true` |

### Node Logs and Metrics

The node service account needs the role `roles/container.defaultNodeServiceAccount` on the
project. The role gives the permissions to write log entries to Cloud Logging and metrics to Cloud
Monitoring (`logging.logEntries.create`, `monitoring.metricDescriptors.create`,
`monitoring.metricDescriptors.list`, `monitoring.timeSeries.create`, `monitoring.timeSeries.list`,
`autoscaling.sites.writeMetrics`). Without it, the nodes and the jobs still run, but there are no
node logs and no node metrics.

- The module creates the account (`node_service_account.email` is `null`) and grants the role when
  `node_service_account.grant_project_roles = true` (the default). This needs
  `roles/resourcemanager.projectIamAdmin`.
- With `grant_project_roles = false`, the plan shows a warning with the command below.
- With an existing account (`node_service_account.email`), the module does not change its roles.
  The account must have the role already.

A project admin grants the role with:

```sh
gcloud projects add-iam-policy-binding <project> \
  --member="serviceAccount:<e-mail of the node service account>" \
  --role="roles/container.defaultNodeServiceAccount"
```

## Notes About GKE

- The version of a new cluster: the module reads the versions that GKE offers in the zone at plan,
  and takes the latest version of the release channel (or the latest version that starts with
  `kubernetes.version_prefix`). So the version changes over time: in November 2026, the REGULAR
  channel gave 1.37. `kubernetes.min_version` is only the lowest version that the module accepts.
  The output `platforma_infrastructure.cluster.kubernetes_version` gives the version.
- GKE 1.36.4 gives Gateway API v1.6.0 (standard channel). GKE 1.36 and 1.37 have no GRPCRoute CRD.
- The module rounds the allocatable down: CPU to 0.1 CPU, memory to whole GiB.
- The `allocatable_reserve` defaults come from an n4-standard-2 node: GKE allocatable 1.93 CPU and
  5.88 GiB, DaemonSet requests 0.48 CPU and 0.85 GiB. The formula of GKE gives 0.22 GiB more
  memory than the node really has, hence `allocatable_reserve.memory_fraction`.
- The CPU default is 0.7, not 0.5: on a 2-CPU batch node the free room was 1.35 CPU, and 0.5 gave
  1.4 CPU of allocatable.
- The soft limit of open files in a pod on a batch node is 1048576. The jobs need at least 500000.
- GKE accepts ProvisioningRequests of the class `best-effort-atomic-scale-up.autoscaling.x-k8s.io`.
- The GKE Gateway controller makes its own firewall rule for the health check ranges.
  `google_compute_firewall.lb_health_checks` is then not necessary. It stays for other load
  balancers.
- GKE still upgrades the control plane to new patch versions on its own. It also forces a node
  upgrade at the end of support of a version. Upgrade the nodes in a planned window, when no job
  runs.

## Private Entry Point

`gateway = { scheme = "internal" }` gives a load balancer with a private address only. The default
`external` is a global external load balancer.

| | `external` | `internal` |
|---|---|---|
| GatewayClass (in `platforma_infrastructure.gateway.class_name`) | `gke-l7-global-external-managed` | `gke-l7-rilb` (regional internal Application Load Balancer) |
| Address | `google_compute_global_address.gateway` | `google_compute_address.gateway`: regional, `INTERNAL`, purpose `SHARED_LOADBALANCER_VIP`, in the subnet of the nodes |
| Proxy-only subnet | — | `google_compute_subnetwork.proxy_only`: `REGIONAL_MANAGED_PROXY`, `ACTIVE`, `network.proxy_only_cidr` |
| Firewall | `lb_health_checks` | `lb_health_checks` and `lb_proxies` (proxy-only range to the gRPC port of the backend) |
| `tls.mode = managed` | global certificate, global DNS authorization, certificate map (hand-off `tls.certificate_map`) | regional certificate and regional DNS authorization (type `PER_PROJECT_RECORD`) in `region`; the zone must be public |
| `tls.mode = existing` (`tls.certificates`) | global SSL certificates | regional self-managed SSL certificates in `region` (create them before the apply; Google-managed Compute Engine certificates are not available for this class) |
| `tls.mode = none` | HTTP listener, tests only | the same |
| `gateway.allowed_cidrs` without `0.0.0.0/0` | `google_compute_security_policy.gateway` (global Cloud Armor policy) | `google_compute_region_security_policy.gateway` (regional Cloud Armor policy in `region`) |
| DNS (`dns.managed_zone`) | A records to the public address | A records to the private address |

- The hand-off has the same shape for both schemes: `class_name`, `address_name` and `address`
  carry the scheme to `platforma-tf-cloud-cluster`.
- DNS: the module writes the A records into the zone that you give. A public zone gives the
  private address to each resolver. A private zone gives it only to the networks that the zone is
  bound to, or that forward to it. The module does not create a private zone: the users resolve
  the name through the DNS of their own network, not through the VPC. Some resolvers refuse
  private addresses in public answers (DNS rebinding protection).
- The users: the load balancer is reachable from the VPC and from the networks connected to it
  (Cloud VPN, Interconnect, peering) in `region`. The module sets no global access: a client in
  another region cannot reach it. The external scheme has no source range limit, so the internal
  scheme has none either. Limit the access in the network that connects the users.
- The health checks of the regional internal load balancer come from the same ranges as for the
  external one (`lb_health_checks`).
- A change of the scheme replaces the address, the certificate and the DNS records. The Gateway in
  the root `cluster` must be replaced too (a new class).

## Destroy and Kept Data

The primary storage bucket, the workspace file system and the database disk stay when the
infrastructure is destroyed:

- The bucket and the Filestore instance that the module creates have
  `lifecycle { prevent_destroy = true }`: a plan that deletes them stops with an error. The bucket
  also has `force_destroy = false`, and the Filestore instance has `workspace.deletion_protection`
  (ZONAL and REGIONAL tiers).
- The database disk is a disk that the PD CSI driver creates from the database StorageClass
  (reclaim policy `Retain`). It stays after the destroy of the cluster.

Thus `terraform destroy` of the root `cloud` stops until the kept resources are out of the state.
A `removed` block does not help here: it acts only when a resource is gone from the configuration,
and `terraform destroy` destroys every resource that the state has. The tools of the installation
remove the kept resources from the state automatically. The manual step is the same:

```sh
terraform state rm 'module.cloud_base.google_storage_bucket.primary[0]' \
                   'module.cloud_base.google_filestore_instance.workspace[0]'
terraform destroy -var-file=<the .tfvars file of the apply>
```

Write down the bucket name, the address and the share of the Filestore instance, and the name of
the database disk first. A new installation uses them again with `existing_storages`:

```hcl
existing_storages = {
  bucket          = "<bucket name>"
  workspace       = { ip_address = "10.0.0.2", share_name = "workspace", capacity_gib = 1024 }
  database_volume = "<disk name>"
}
```

- `bucket`, `workspace`: the module does not create them. It gives the backend service account
  rights on the kept bucket. The kept NFS share must be reachable from the network of the
  installation.
- `database_volume`: the module reads the disk in `zone`. `namespaces` must have one namespace (a
  disk binds to one claim). The output `platforma_infrastructure` gives the disk in
  `storage.database_volume`. `platforma-tf-cloud-cluster` makes a static PersistentVolume for it,
  with the zone in its node affinity. The claim size (`backend_service.volumes.database.size` of
  `platforma-tf-services`) must not be more than the size of the disk.

The Filestore instance is tied to the VPC of the installation: its network cannot change. A kept
instance is usable again only when the network is kept too. See `../examples/README.md`.

To delete the Filestore instance in a test, set `workspace = { deletion_protection = false }`,
apply, remove `prevent_destroy` from `storage.tf` of a local copy of the module, then destroy.
