# platforma-tf-cloud-base (GCP)

This module creates all Google Cloud resources of one Platforma installation. These are the
network, the GKE cluster and its node pools, the cloud identities, the storage, the entry point and
the registry mirrors. It is the first module of the GCP module pair. The root `cloud` calls it,
with the rights of a cloud administrator.

The module stops at the border of the cluster. It creates the GKE cluster, but it has no
Kubernetes provider and it configures nothing inside the cluster. The second module of the pair,
[`platforma-tf-cloud-cluster`](../platforma-tf-cloud-cluster/README.md), does that work. The root
`cluster` calls it and reads the output of this module from a file. For the roots and the order of
all modules, see [Terraform modules](https://docs.platforma.bio/reference-terraform-modules/).

## Why the Module Pair Is Split Here

- **Different rights.** This module needs the rights of a cloud administrator. The next roots work
  through the Kubernetes API. Only at destroy, the root `cluster` also needs cloud credentials to
  remove what the GKE controllers leave in the network. With the split, each root runs with its own
  rights.
- **Provider configuration.** A Kubernetes provider cannot get its configuration from a cluster
  that the same plan creates. The cloud resources are in a separate root. So the next roots
  configure their providers from a cluster that exists already.
- **One cloud, one place.** All the decisions that are specific to Google Cloud are in this module
  and in its partner module. The modules after the pair are the same for all clouds.

## Hand-Off Contract

**What the module takes.** The module takes the project, the region, the zone and the installation
name. It takes the namespaces of the Platforma instances: one installation can hold one instance in
each namespace. It takes the hosts of the entry point and the labels of the resources. It also
takes an object input for each concern: the Kubernetes settings, the node pools, the network
ranges, the storage, the entry point and the registries. It can also take kept data of an earlier
installation (see [Storage and Kept Data](#storage-and-kept-data)). Each input has a description in `variables.tf`.

**What the module gives.** Two outputs. `outputs.tf` describes each field.

- `platforma_infrastructure` is the hand-off object to `platforma-tf-cloud-cluster`. It tells what
  the cloud gives, not how the cloud made it. It holds the identification of the cluster and the
  network, the namespaces, the user of the pods and the installation labels. It holds the node pools
  with their selectors, tolerations, allocatable and quotas, and the ProvisioningRequest classes. It
  also holds the identity annotations of the ServiceAccounts, the storage, the entry point and the
  registries. It holds no credentials.
- `cluster_connection` gives the address and the CA certificate of the Kubernetes API. The next
  roots configure their providers from it. Each root gets its own token at run time. No module reads
  this output.

**The version of the contract.** The hand-off object carries the name of the cloud and a version
number. The partner module accepts only the same cloud and the same version. Change the version
only together with the shape of the object and the check in the partner module.

**Order.** The hand-off output waits for the node pools, the IAM grants and the network parts of
the internal entry point. The value does not read these resources, but the next root uses the
cluster immediately.

## Structure

One file holds one concern.

| File | Concern |
|---|---|
| `versions.tf` | Terraform and provider versions. The module has no provider blocks: the root gives them |
| `variables.tf` | The inputs and their descriptions |
| `inputs.tf`, `inputs/` | The types, the default values and the checks of the object inputs; the refusal of unknown keys |
| `locals.tf` | The values that many files read: the hand-off version, the labels, the node network tag |
| `apis.tf` | The Google APIs that the module needs |
| `network.tf` | The VPC, the subnet of the nodes, Cloud NAT, the firewall rules for the load balancers, the proxy-only subnet of the internal entry point |
| `cluster.tf` | The zonal GKE cluster: release channel, upgrade policy, access to the API, Workload Identity, Gateway API, add-ons |
| `node-pools.tf` | One GKE node pool for each node group, with its zones, labels and taints |
| `machine-series.tf` | The disk types and the CPU architecture of each machine series |
| `allocatable.tf` | The computation of what one job can use on one node of each node group |
| `identity.tf` | The node service account, the backend service account, the IAM grants on the buckets |
| `storage.tf` | The primary storage bucket, the Filestore workspace, the kept database disk, the limits of the scratch volumes |
| `entry-point.tf` | The static address and the TLS certificate of the entry point |
| `entry-point-allow-list.tf` | The address allow-list of the entry point (Cloud Armor) |
| `dns.tf` | The DNS zone of the hosts and their records |
| `registry-mirrors.tf` | The pull-through caches of the image registries |
| `checks.tf` | The checks that need a value that the module computes or reads from Google Cloud |
| `outputs.tf` | The hand-off object and the connection data |
| `tests/` | Offline tests with a mock provider |

The other files read the object inputs only through `module.inputs`, never through `var.<input>`.

## Design Decisions

### Strict Inputs

Terraform drops an unknown key of an object type without an error. So a typo in an optional key
gives the default value with no message. To prevent this, `variables.tf` declares the object inputs
with the type `any`. The submodule `inputs/` converts them to their types and compares the result
with the raw value at each depth level. An unknown key stops the plan. Terraform has no recursion,
so the submodule `inputs/unknown-keys-level/` does the step of one level. The search covers a fixed
number of levels.

A variable validation can read only its own variable. Some checks need more than one input, or data
from Google Cloud: the zones of the region, the machine types, the DNS zone, the versions that GKE
offers. Most of these checks are in `checks.tf`, and the cluster waits for them. A check about one
resource stays on that resource.

### Cluster and Upgrades

- The cluster is zonal. The system and backend nodes are in the zone of the cluster. It is also the
  zone of the database disk.
- The nodes have private addresses only. Cloud NAT gives them access to the license server and the
  image registries. The NAT keeps idle TCP connections for a long time, because jobs and some
  clients of the backend keep idle connections open.
- The module sets the Kubernetes version only at create. It takes the latest version that GKE
  offers: the latest version of the release channel, the latest version with a given prefix, or
  the latest valid version. If this version is below the minimum that the module accepts, the plan
  stops. The minimum comes from Platforma: it needs Gateway API CRDs that older GKE versions do not
  have. A later plan does not upgrade the cluster or the nodes. The administrator upgrades in a
  planned window.
- A node upgrade drains the node, and a running job fails. So the nodes do not upgrade on their own.
  Without a release channel, automatic node upgrades are off. In a release channel, GKE needs them
  on. There the module adds a maintenance exclusion that stops the node upgrades and the minor
  upgrades, if the input does not turn it off. In both cases, GKE still applies patch upgrades to the
  control plane on its own. It also forces an upgrade at the end of support. See
  [Upgrading](https://docs.platforma.bio/maintain-upgrading/).
- GKE manages the Gateway API CRDs and the Gateway controller. The next modules do not install them.
- The workspace mounts as a static NFS volume, so the Filestore CSI driver is off.
- Only the networks that the administrator gives can reach the public Kubernetes API. To open it to
  the whole internet, the administrator must give all addresses.

### Node Pools and Allocatable

- The node groups come from pools: `system`, `backend`, and the job pools `ui`, `batch` and the
  optional `gpu`. One node group is one GKE node pool. Each pool except `system` puts a label and a
  taint with the pool name on its nodes. So only the correct pods run on them. Each job node also
  gets a label with the name of its node group, and each GPU node gets a label with the memory of
  one GPU. The jobs select nodes by these labels.
- A job pool has node groups of different machine types. The jobs request very different CPU and
  memory. The cluster autoscaler adds a node of the group with the lowest cost that can hold the
  waiting pods.
  One large machine type for all jobs costs much more.
- A job node group can be in more zones than the cluster. When one zone has no free machines, the
  autoscaler adds the node in another zone. The module uses only the zones where the machine type
  exists.
- The module computes the allocatable of one node of each group. It starts from the machine size.
  It subtracts the reservation formula of GKE and a reserve for the GKE DaemonSets and the kernel.
  Then it rounds the result down. The administrator can set a measured value instead.
- The hand-off gives the allocatable and the queue quotas to the next modules. It also gives the
  ProvisioningRequest class of the CPU jobs and of the GPU jobs. With this class, the autoscaler
  adds all nodes of a job before the job starts.
- The backend node must be large enough for the backend pod. The job nodes must be amd64. The
  machine series must support the disk types of the volumes. Checks stop the plan when a rule fails.

See [Jobs](https://docs.platforma.bio/infrastructure-contract-jobs/) and
[Sizing and cost](https://docs.platforma.bio/plan-sizing-and-cost/).

### Identities

- **Nodes.** A node service account, created by the module or given by the administrator. The
  module grants a created account the role for node logs and metrics when the input allows it. If
  not, the plan shows a warning. The module never grants project roles to a given account.
- **Backend.** A Google service account, bound through Workload Identity to the backend
  ServiceAccount in each namespace. The backend signs the links to the primary storage with this
  account. A direct Workload Identity principal cannot sign, so a Google service account is
  necessary. The backend gets the predefined token creator role on its own account. The role gives
  more than the signing right, but the tokens have no more rights than the backend has already.
- **Jobs.** No Google identity and no Google Cloud permission.
- **Data libraries.** The backend gets read access to each library bucket. A library with a prefix
  gets an IAM condition on the object names. Cloud Storage checks the list permission on the
  bucket, not on each object, so the condition cannot limit the list. The backend can list all
  object names of the bucket, but it can read only the objects under the prefix.
  A bucket with a prefix must have uniform bucket-level access.

See [Identity](https://docs.platforma.bio/infrastructure-contract-identity/),
[Data libraries](https://docs.platforma.bio/configuration-data-libraries/) and
[Data library access](https://docs.platforma.bio/security-data-library-access/).

### Storage and Kept Data

- The **primary storage** is a GCS bucket with uniform bucket-level access and no public access.
  Signed links still work, because the signer is authenticated. The bucket name includes the
  project number, because a bucket name is global. The only lifecycle rule stops incomplete
  multipart uploads. No rule deletes or moves objects.
- The **workspace** is a Filestore NFS share. Only the node and pod ranges of the VPC can mount it.
  The share does not squash root: root on a client keeps its rights. So the next module can make
  the user that runs Platforma the owner of the workspace.
- The **database disk** is not created here. The CSI driver creates it from a StorageClass of the
  next module. This module only reads a kept disk and gives it to the next module. A disk binds to
  one claim, so a kept disk needs exactly one namespace.
- The module gives only the size limits of the **scratch volumes**. The StorageClasses are in the
  next module.

The bucket, the workspace and the database disk hold the data of the users. They must stay when the
infrastructure is destroyed:

- The bucket and the Filestore instance have `prevent_destroy`, so a plan that deletes them stops.
  A `removed` block cannot help, because a destroy deletes every resource in the state. So the kept
  resources must leave the state before a destroy.
- The database disk stays because its StorageClass retains it.
- A new installation takes the kept bucket and the kept disk through the input
  `existing_storages`. Then the module does not create them.
- For the workspace, the same input takes any NFS share that the new VPC can reach. A Filestore
  instance connects to the VPC of its installation by peering. The module always creates its own
  VPC. So after a destroy of the old VPC, the new VPC cannot reach a kept Filestore instance. To
  use its data again, keep the old network, or copy the data to a share that the new VPC can reach.
  See [Backup and restore](https://docs.platforma.bio/maintain-backup-and-restore/).

See [Storage](https://docs.platforma.bio/infrastructure-contract-storage/),
[Storage configuration](https://docs.platforma.bio/configuration-storage/) and
[Uninstalling](https://docs.platforma.bio/maintain-uninstalling/).

### Entry Point

The entry point is a GKE Gateway. The next module creates the Gateway, and the GKE Gateway
controller creates the load balancer. This module creates what the Gateway needs from the cloud.
Two schemes give the same hand-off shape:

- **external**: a global external load balancer on a static global address.
- **internal**: a regional internal load balancer on a private address in the subnet of the nodes.
  It needs a proxy-only subnet and a firewall rule from it. Only the VPC and the networks connected
  to it in the region can reach it.

TLS has three modes:

- A Google-managed certificate of Certificate Manager. It needs a public DNS zone, because the CA
  checks a DNS record. The global load balancer takes it through a certificate map. The regional
  load balancer takes a regional certificate without a map.
- Existing certificates.
- No TLS, for tests only.

With a DNS zone, the module writes an A record for each host. The address does not change while the
root `cloud` exists, so the cluster needs no DNS controller.

The load balancer is a proxy, so a firewall rule cannot see the address of a user. To limit the
users to some networks, the module creates a Cloud Armor policy, global or regional to match the
scheme. The backend Service of a later module names the policy. A policy has a cost, so the module
creates none when all addresses are allowed. A new policy can start to block only some minutes
after the apply. See [Entry point](https://docs.platforma.bio/infrastructure-contract-entry-point/).

A change of the scheme replaces the address, the certificate and the DNS records. The Gateway must
move to the new class before the old objects can go. So the change crosses the border between the
roots `cloud` and `cluster`. See
[Domain and TLS](https://docs.platforma.bio/configuration-domain-and-tls/).

### Registry Mirrors

The module can create pull-through caches of the software image registry and of the backend image
registry in Artifact Registry. It can let the nodes pull through the mirrors with the node service
account. Only then does the hand-off give the paths of the mirrors: the backend image repository,
and the default software registry when the administrator gives none. See
[Mirroring images](https://docs.platforma.bio/registries-mirroring-images/) and
[Registries](https://docs.platforma.bio/configuration-registries/).

### Labels

Each resource that supports labels gets two labels. `platforma-installation` holds the installation
name. `platforma-component` holds the purpose of the resource. With these labels, an administrator
can find all resources of an installation and split the bill by component. The AWS modules use the
same keys as tags.

- The node VMs get `platforma-node-pool` instead of `platforma-component`. GKE copies the labels of
  a node pool to the disks of its nodes. One key for both would hide the component of the disks.
- The cluster gets no component label for the same reason: GKE copies its labels to the nodes and
  their disks.
- The labels of the input cannot replace the keys of the module.
- GKE cost allocation is on. So the detailed billing export can also split the node cost by
  namespace and by pod label.

## Limits

- One cluster, in one zone, for each installation. The job nodes can use more zones of the region.
- The module always creates its own VPC.
- The entry point address is IPv4 only.
- The internal entry point has no global access: clients in other regions cannot reach it.
- The module turns on the Google APIs that it needs, but it never turns them off. Other workloads of
  the project can use them.
- The administrator needs a set of predefined roles on the project. See
  [Permissions](https://docs.platforma.bio/plan-permissions/).

## Related Documentation

- [Install with Terraform](https://docs.platforma.bio/install-cloud-terraform/)
- [Custom infrastructure](https://docs.platforma.bio/install-custom-infrastructure/)
- [Kubernetes contract](https://docs.platforma.bio/infrastructure-contract/)
- [Modules of the contract](https://docs.platforma.bio/infrastructure-contract-modules/)
- [Outbound connections](https://docs.platforma.bio/security-outbound-connections/)
- [Monitoring](https://docs.platforma.bio/maintain-monitoring/)
- [Versions](https://docs.platforma.bio/reference-versions/)
