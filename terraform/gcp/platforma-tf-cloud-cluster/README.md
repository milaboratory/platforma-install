# platforma-tf-cloud-cluster (GCP)

This module is the second module of the GCP module pair. It configures the part of a GKE cluster
that is cluster-wide and that depends on Google Cloud: the entry point, the storage classes and
the workspace volumes. It creates only Kubernetes objects. At destroy, it also removes cloud
resources that the GKE controllers leave. The module
[`platforma-tf-cloud-base`](../platforma-tf-cloud-base/README.md) of GCP creates the cloud
resources before it. The cloud-agnostic module
[`platforma-tf-services-cluster`](../../cloud-agnostic/platforma-tf-services-cluster/README.md)
comes after it.

This README tells what the module does and why. For the steps of an installation, see
[Install with Terraform](https://docs.platforma.bio/install-cloud-terraform/). For the place of
this module in the full set, see
[Terraform modules](https://docs.platforma.bio/reference-terraform-modules/).

## Purpose

The cloud-agnostic modules install Platforma on any Kubernetes cluster. They need cluster objects
that depend on the cloud: a Gateway on a cloud load balancer, StorageClasses on cloud disks and a
shared workspace volume. They also need cloud values, for example the node pools and the service
account annotations. This module makes the objects for GKE and collects the values from the
hand-off. Then it describes all of them in one plain data object, `cluster_config`, in the shape
that `platforma-tf-services-cluster` expects.

The module does not create what GKE gives with the cluster: the Gateway API CRDs, the Gateway
controller, the PD CSI driver, the cluster autoscaler and the GPU device plugin. It needs no DNS
controller: the static address of the Gateway does not change, and `platforma-tf-cloud-base`
writes the DNS records.

## Structure

| File | Concern |
|---|---|
| `variables.tf` | The inputs and their descriptions. |
| `inputs.tf`, `inputs/` | The types, the default values and the checks of the object inputs. The search for unknown keys. |
| `locals.tf` | The values that many files read, and the job pools of `cluster_config`. |
| `gateway.tf` | The entry point: the gateway namespace and the GKE Gateway with its listeners and TLS settings. |
| `storage.tf` | The StorageClasses of the block volumes, and the static PersistentVolume of a kept database disk. |
| `workspace.tf` | The workspace: its StorageClass, the static NFS PersistentVolumes and the init Job. |
| `cleanup.tf`, `scripts/destroy-cleanup.sh` | The cleanup at destroy of what the GKE controllers leave in the network. |
| `outputs.tf` | `cluster_config` and the names of the workspace PersistentVolumes. |
| `versions.tf` | The Terraform and provider versions. |

The module has no provider blocks. The root gives the Kubernetes provider.

## Hand-Off Contract

The module is one step in a chain of roots. For the full contract between the modules, see
[Module contract](https://docs.platforma.bio/infrastructure-contract-modules/).

**What it takes.** The main input is `platforma_infrastructure`, the output of
`platforma-tf-cloud-base` of GCP. The root reads it from the hand-off file. The module does not
copy its type: the object comes unchanged from the paired module. Two checks guard its shape: the
cloud must be GCP, and the hand-off version must be equal to the version that this module knows.
A different version stops the plan. Thus the two modules of the pair must come from the same
release. The module does not apply the strict key check of its own
inputs to this object (see Strict Inputs). Some preconditions check the gateway values (see Entry
Point).

**What it gives.** The output `cluster_config` is the input of `platforma-tf-services-cluster`.
It is plain data, so a JSON round trip does not change it. A root can write it to a file. It
has these parts as concepts:

- a contract version, that tells the next module which shape of `cluster_config` this module
  writes;
- the namespaces of the instances;
- the node pools: the backend pool, and the job pools with their node groups and queue quotas;
- the autoscaling settings: GKE always has the autoscaler and the ProvisioningRequest API;
- the cloud values of the backend service: the run-as user, the service accounts, the
  registries, the entry points and their optional Cloud Armor policy, the volumes and the
  primary storage.

The module copies most cloud values from the hand-off, in the exact shape of the contract. It
adds only the names of the objects that it creates and some fixed GKE facts, for example the
gateway implementation. It leaves the CA bundle empty, so the services module uses its default.
One source holds each fact. For example, the run-as user comes from the input of `platforma-tf-cloud-base` only,
and the workspace init Job and the backend service both read it from there.

The exact keys, types and defaults are in `variables.tf`, `inputs/variables.tf` and
`outputs.tf`. For the meaning of each value in the backend service, see
[Infrastructure contract](https://docs.platforma.bio/infrastructure-contract/).

## Design

### Strict Inputs

Terraform removes an unknown attribute of an object type with no error. Thus a typo in an
optional key is lost, and the module uses the default value. To prevent this, `variables.tf`
declares each object input with the type `any`. The submodule `inputs/` converts it to its type
and compares the two values. A key that the type does not know stops the plan. The other files
read these inputs only through `module.inputs`, never through `var`, so each use waits for this
check. Terraform has no recursion, so `inputs/unknown-keys.tf` calls a small submodule one time
for each depth level.

### Entry Point

The module makes one Gateway on the static address of `platforma-tf-cloud-base`. The GKE Gateway
controller makes the load balancer. The hand-off selects the Gateway class:

- a global external Application Load Balancer for a public entry point;
- a regional internal Application Load Balancer for a private entry point.

The listeners are the same for both classes. Only the TLS settings are different, because the
two load balancers take certificates in different ways. The global external load balancer takes
a Certificate Manager certificate only through a certificate map on the Gateway. The regional
load balancer takes certificates through listener options. Pre-shared SSL certificates use a
listener option for both classes. A precondition accepts only the two known classes.

A listener has at most one hostname. Thus the Gateway has one listener for each host, and each
host gets one entry point that names its listener. The name of a listener comes from a hash of
its host. Thus the name does not change when other hosts are added, removed or put in a different
order. The [AWS cloud-cluster module](../../aws/platforma-tf-cloud-cluster/README.md) uses the
same rule. A listener accepts routes only from the namespaces of the instances.

A Gateway with no host has a listener that takes all hosts. The module accepts it only in the
test mode without TLS.

The backend service needs long gRPC streams. The default timeout of a GKE backend service cuts
them. The fix is a `GCPBackendPolicy` on the Service of the backend. This policy is an object in
a namespace. Thus the backend chart creates it when an entry point uses the GKE Gateway, not this
module. This module marks each entry point with the GKE Gateway implementation for this purpose.
The same policy also holds the optional Cloud Armor policy that `platforma-tf-cloud-base` makes
to limit the client addresses. This module only gives its name to the chart. See
[Entry point](https://docs.platforma.bio/infrastructure-contract-entry-point/) and
[Connection problems](https://docs.platforma.bio/maintain-troubleshooting-connection/).

### Block Volumes

The database, logs and scratch volumes are disks that the PD CSI driver creates. Each class has
its own disk type and, for Hyperdisk, its own IOPS and throughput. The settings come from the
hand-off. All classes create the disk in the zone of the pod (`WaitForFirstConsumer`).

- **Database**: kept data. The disk stays when its claim is deleted.
- **Logs**: the hand-off selects whether the disk stays.
- **Scratch**: the temporary volume of a job. The disk goes with its claim. The class has no
  volume expansion, because the backend sets the size of a scratch volume when it creates it.
  The class exists only when scratch volumes are enabled.

Each disk gets the labels of the installation and a label with the name of its class. Thus the
billing data shows the cost of each volume kind, with the same label key as the resources of
`platforma-tf-cloud-base`.

**Kept database disk.** `platforma-tf-cloud-base` can name an existing disk. Then this module
makes a static PersistentVolume for it, and gives its name in `cluster_config`. The claim of the
backend binds to this volume, and the driver creates no new disk. The volume has the zone of the
disk as node affinity, so the scheduler puts the backend pod in that zone.

### Workspace

The workspace is a directory on the Filestore share of `platforma-tf-cloud-base`. The module
mounts it through static NFS PersistentVolumes, not through the Filestore CSI driver. The reasons
are:

- The Filestore CSI driver makes a new Filestore instance for each claim. A kept workspace needs
  the same instance at each install.
- The kubelet mounts NFS with no extra controller.
- NFS gives ReadWriteMany. Filestore keeps the POSIX features that Platforma needs: hard links,
  inode numbers, atomic rename and chmod.

A PersistentVolume binds to one claim only. Thus each namespace gets its own PersistentVolume, on
its own directory of the share. With one namespace, `cluster_config` names the volume, and the
claim binds to it. With more namespaces, `cluster_config` names no volume, and the claim of an
instance binds to any free workspace volume. Thus, after a reinstall, an instance can get the
directory of a different namespace.

The mount options are fixed in the module, because Platforma depends on them:

- hard mounts: an NFS error stops the I/O until the server is back, and does not give an I/O
  error to a job;
- close-to-open consistency and no cache of absent names: a file that a job writes on one node
  is found at once on the backend node;
- no `noexec`: the jobs run programs from the workspace.

NFS keeps an attribute cache. After a rename or a chmod on one node, a `stat` on another node
can show the old state for some seconds. An `open` checks the file again, so the file contents
are always current.

Filestore keeps the user IDs. A short init Job makes the directory of each namespace, owned by
the run-as user and group, with no access for other users. Thus the backend and the jobs read
and write all files. The Job runs as root, because only root can change the owner of a
directory. It runs in `kube-system`, because that namespace exists before the
namespaces of Platforma. An operator can turn the Job off when the directories exist already.

### Destroy

The GKE controllers create cloud resources that Terraform does not know: the load balancer, the
network endpoint groups (NEGs) and firewall rules. Some of them stay after the Gateway is deleted.
They block the destroy of the network in the cloud root.

The module solves this with a cleanup resource. The Gateway, its namespace and the workspace
PersistentVolumes depend on it, so Terraform destroys them first. The Gateway has a finalizer, so
its delete ends only when the controller has deleted the load balancer. Then the cleanup script
waits until no forwarding rule uses the static address, and deletes the NEGs and the controller
firewall rules in the network of the installation. It touches no other network. In this network, it
deletes all such resources, not only those of this Gateway. Thus the network must serve this
installation only. The wait has a
time limit. When the time is out, the script fails, and the destroy stops.

The script runs the `gcloud` CLI on the machine that runs Terraform. Thus a destroy needs cloud
rights in addition to the cluster admin rights of an apply: the rights to list forwarding rules
and to list and delete NEGs and firewall rules. For the exact roles, see
[Permissions](https://docs.platforma.bio/plan-permissions/).

The cleanup resource always exists, and its on/off switch is in its input. Thus a change of the
switch does not run the script. The destroy uses the value of the switch from the last apply. To
turn the cleanup off, change the switch and apply before the destroy.

The workspace and the database disk have the reclaim policy `Retain`. The logs disk has it too
when the hand-off keeps it. A destroy of this module does not delete the files on the Filestore
share or these disks. To remove this data is a separate step. See
[Uninstalling](https://docs.platforma.bio/maintain-uninstalling/).

## Related Pages

- [Use your own infrastructure](https://docs.platforma.bio/install-custom-infrastructure/): the
  same contract without these modules
- [Upgrading](https://docs.platforma.bio/maintain-upgrading/)
- [Chart values](https://docs.platforma.bio/reference-chart-values/)
