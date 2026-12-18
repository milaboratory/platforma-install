# platforma-tf-cloud-base (AWS)

This module creates the cloud resources of one Platforma installation on AWS: the network, the EKS
cluster and its node pools, the cloud identities, the kept data stores, the entry point (DNS, TLS
and the load balancer security group) and the registry mirrors.

An installation has three roots, applied in this order:

1. The root `cloud` calls this module. It makes the cloud resources.
2. The root `cluster` calls `platforma-tf-cloud-cluster` for AWS and the cloud-agnostic
   `platforma-tf-services-cluster`. They configure the inside of the cluster: the controllers, the
   StorageClasses, the Gateway, the ServiceAccounts, the namespaces and the job queues.
3. The root `services` calls `platforma-tf-services`. It installs the Platforma instances.

The roots hand off through output files. A root never reads the state of another root. This module
and `platforma-tf-cloud-cluster` are a module pair: the cloud half and the cluster half of one
cloud. For the full procedure, see
[Install in cloud with Terraform](https://docs.platforma.bio/install-cloud-terraform/).

## Scope

- The module uses no Kubernetes or Helm provider. Terraform configures the providers of a root
  before it applies the root, and the cluster does not exist then. Thus each Kubernetes object
  belongs to the root `cluster`.
- The module has no `provider` blocks. The root gives the AWS provider, with the rights of the
  cloud administrator.
- One call of the module makes one installation. The input `name` is the name of the cluster and
  the prefix of the resource names, so two installations can share one AWS account.
- One installation can hold several Platforma instances, one in each namespace of the input
  `namespaces`. The cloud identities of the backend and of the jobs trust one ServiceAccount in
  each of these namespaces.

## Hand-off Contract

The module takes a description of the installation: its name and hosts, the network mode, the
node pools, the storage settings, the entry point (DNS, TLS, the networks of the users) and the
registries. `variables.tf` describes each input. The types and the default values of the object
inputs are in `inputs/variables.tf`. One exception: the defaults of a created VPC are in
`network.tf`, because they apply only when the module creates the VPC.

Some inputs are not for this module. The module only passes them on to the cluster module, for
example the user and group of the pods, the disk settings, the autoscaling classes and the
registries. Thus the root `cloud` holds all the cloud configuration of the installation. The root
`cluster` needs no inputs of its own about the cloud. The user and group of the pods are here for
one more reason. This module owns the workspace file system, and its files belong to them.

The module gives three outputs. `outputs.tf` describes each key.

- `platforma_infrastructure` is the hand-off to `platforma-tf-cloud-cluster`. It is plain data
  with no credentials: all that the cluster module must know about the cloud. For example, for
  each node pool it tells how to put a pod on its nodes, and how much one pod can use there. It
  also holds the values that this module passes on. It carries the name of the cloud and the
  version of the module pair. The cluster module refuses a hand-off with another cloud or another
  version. Increase the version when the shape of the output changes.
- `cluster_connection` holds what the next roots need to reach the Kubernetes API: the endpoint,
  the CA certificate, the cluster name and the region. It has no token: the roots get one at run
  time. No module reads it, only the providers of the roots `cluster` and `services`.
- `dns_name_servers` gives the name servers of the DNS zone. A zone that the module creates
  works only after its parent zone delegates it to them.

The output `platforma_infrastructure` waits for the node groups, the mount targets and the
security group rules. Thus the cluster module never starts on a cluster that cannot run pods.

The output has the same shape as the output of the GCP module where the clouds agree, so the
cluster modules of both clouds read it in the same way. The pages
[Infrastructure contract](https://docs.platforma.bio/infrastructure-contract/) and
[Modules of the infrastructure contract](https://docs.platforma.bio/infrastructure-contract-modules/)
tell what the installation needs from the infrastructure, and which module gives each part.

## Structure

Each file holds one concern. Its header comment tells what is in it and why.

| File | Concern |
|---|---|
| `versions.tf` | The Terraform and provider requirements. |
| `variables.tf` | The inputs and their descriptions. The object inputs have the type `any` here. |
| `inputs.tf`, `inputs/` | The types, the default values and the checks of the object inputs. `inputs/unknown-keys-level/` is one level of the search for unknown keys. |
| `locals.tf` | The values that many files read: the version of the module pair, the AWS account, the tags. |
| `network.tf` | The created VPC, or the read of an existing VPC and the checks of its subnets. |
| `cluster.tf` | The EKS control plane, its IAM role and log group, its OIDC provider, the admin access entries. |
| `node-pools.tf` | The node groups, their labels and taints, the node role, the launch templates, the scale-from-zero tags. |
| `allocatable.tf` | Helper: what one pod can use on one node of each instance type. |
| `identity.tf` | The IAM roles of the backend, the jobs and the controllers, their rights, and the trust policies of all roles. |
| `storage.tf` | The primary storage bucket, the workspace file system, the read of a kept database volume, the smallest scratch volume. |
| `entry-point.tf` | The DNS zone, the TLS certificate, the security group of the Gateway load balancer. |
| `registry-mirrors.tf` | The ECR pull-through caches of the job images and of the backend image. |
| `checks.tf` | The checks that need a value that the module computes, or a value of the cloud. |
| `outputs.tf` | The three outputs. |
| `policies/` | The IAM policy of the AWS Load Balancer Controller, as its project gives it. |

The other files read the network only through a small set of locals in `network.tf`, so they do
not see the two network modes.

## Design Decisions

### Strict Inputs

Terraform drops an unknown key of an object type with no error. A typo in an optional key then
gives the default value. For example, a typo in the scheme of the Gateway gives a public load
balancer. To prevent this, the module receives each object input two times: as the caller gave it,
and after the type conversion. The submodule `inputs/` compares the two values, level by level,
and stops the plan at an unknown key. The other files read the object inputs only through
`module.inputs`, so every use of an object input waits for this check. If an input holds a value
that is known only after apply, its check occurs at apply, before the module changes resources.
The search has a fixed depth, deeper than the deepest key of the inputs.

### Network

The module creates a VPC, or uses an existing VPC of the administrator. In the second mode it
creates no network resources: it only reads the VPC and the subnets, and checks their zones. The nodes are in private subnets. The load balancer is in public subnets, or in the private
subnets when the Gateway is internal; then the users reach it through a VPN or another private
connection. A created VPC also has an S3 gateway endpoint, so the S3 traffic does not go through
NAT. An existing VPC gets no endpoint, because its route tables belong to the administrator.

A created VPC has one NAT gateway for all zones, or one in each zone. One NAT gateway costs less.
But when its zone fails, the nodes of all zones lose their outbound traffic.

### Cluster

The API endpoint is private and public. The nodes use the private endpoint. The roots `cluster`
and `services` use the public endpoint, so the module has no private-only mode. The public endpoint
accepts only the networks that the administrator gives: the module has no open default. Access to
the cluster uses EKS access entries only, not the `aws-auth` ConfigMap.

The cluster uses standard support only, so it has no cost of extended support. When the standard
support of its Kubernetes version ends, EKS upgrades the control plane automatically. See
[Upgrading](https://docs.platforma.bio/maintain-upgrading/).

### Node Pools

The pools have fixed roles: `system` for the cluster controllers, `backend` for the backend pod,
and the job pools `ui`, `batch` and `gpu`. Each pool except `system` has a label and a `NoSchedule`
taint with its name, so only the pods of the pool run on its nodes. The output gives the matching
node selector and tolerations. A job node also has a label with its node group name, so the
scheduler can put a job on one node group.

- All nodes are on-demand: no spot reclaim stops a running job.
- The node groups have no Kubernetes version. Thus EKS does not upgrade the nodes on its own, for
  example after a control plane upgrade. A change of a node group replaces one node at a time.
- A job pool has node groups of two or more instance types, so a small job does not start a large
  node.
- The job node groups can scale from zero. EKS does not copy the labels and taints of a node group
  to its Auto Scaling group, so the module writes them as node-template tags on each group except
  `system`. The cluster autoscaler then knows the nodes of an empty group.
- A GPU node starts with a startup taint. A component of the cluster module removes it when the
  GPUs are ready, so no job starts on a GPU node too early.
- The backend node group is in one zone: the zone of the database volume. An EBS volume attaches
  only to a node in its zone.
- The launch template sets the open files limit of all containers and blocks the access of the
  pods to the node role (instance metadata hop limit 1).

### Allocatable

The cluster module and the backend need to know how much CPU and memory one pod can use on one
node. `allocatable.tf` calculates it from the instance type, with the reservation rules of the EKS
node image, minus a reserve for the DaemonSets. It rounds down, so the value is never more than
the node has. A job node group can give its own value instead.

The value of the backend node goes through the cluster module to `platforma-tf-services`. When the
administrator sets no resources for the backend pod, the pod gets this value. Thus a larger backend
instance type gives the backend more resources. `checks.tf` refuses a backend node that is too
small for the backend.

### Cloud Identities

The backend, the jobs and each cluster controller that calls AWS get their own IAM role through
IRSA (IAM Roles for Service Accounts). A role trusts only the ServiceAccounts of its component in
this cluster. The output gives the ServiceAccount names and their annotations, and the cluster
module creates the ServiceAccounts.

- The backend can list the primary storage bucket and read and write the objects under its
  prefix. It can also read the data libraries. A data library with a prefix gives access only to the keys under the prefix.
- The jobs get no rights by default. The administrator can attach policies.
- Each controller gets only what it needs. For example, the cluster autoscaler can resize only the
  groups of this cluster, and external-dns can write only in the zone of the installation.
- The policy of the AWS Load Balancer Controller is a file for one controller version. The cluster
  module installs that version. Update both together.
- An optional permissions boundary applies to each role that the module creates.

See [Identity](https://docs.platforma.bio/infrastructure-contract-identity/).

### Kept Data

The primary storage bucket, the workspace file system and the database volume hold the data of
the users. They stay when the infrastructure is destroyed:

- The bucket and the file system that the module creates have `prevent_destroy`. The bucket also
  refuses a destroy while it has objects.
- The database volume is not in this module: the CSI driver creates it with a `Retain` reclaim
  policy.

Thus a destroy of the root `cloud` stops until the kept resources are out of the Terraform state.
A new installation uses the kept data again through the input `existing_storages`: the module then
does not create these resources, but uses them. A kept database volume binds to one claim, so it
needs one namespace and the zone of the backend node group.

ECR, not Terraform, creates the repositories of the registry caches. Thus they are not in the
state, and they stay in the account after a destroy. See
[Storage](https://docs.platforma.bio/infrastructure-contract-storage/),
[Uninstall](https://docs.platforma.bio/maintain-uninstalling/) and
[Back up and restore](https://docs.platforma.bio/maintain-backup-and-restore/).

### Storage Access and Encryption

A bucket that the module creates blocks all public access and refuses requests without TLS. Its
policy has no network condition: the Desktop App downloads with signed links from any network. An
existing bucket keeps the policy of the administrator. The bucket and the registry caches use
S3-managed encryption. EFS uses the AWS managed KMS key of its service. The boot disks use the
default EBS encryption key of the account. The module sets no customer managed KMS key.

A bucket that the module creates moves its objects to S3 Intelligent-Tiering, with the instant
tiers only (input `primary_storage.intelligent_tiering`, on by default). The backend reads each
object as before, with no restore. Objects under 128 KB stay in S3 Standard. An existing bucket
keeps the lifecycle rules of the administrator.

### Entry Point

The Gateway is an ALB that the AWS Load Balancer Controller creates for the cluster module. This
module gives what the load balancer needs from the cloud:

- DNS (optional): an existing Route 53 zone, or a zone that the module creates. external-dns writes
  the records only in this zone, so each host must be in it.
- TLS: one ACM certificate for all hosts that the module validates by DNS, the certificates of the
  administrator, or no TLS (for tests only).
- The security group of the load balancer, and the rules between it and the nodes. The controller
  then creates no security groups of its own, and leaves none after a destroy.

By design, the Gateway is open to all networks unless the administrator limits it, because the
users of the Desktop App can be on any network. See
[Domain and TLS](https://docs.platforma.bio/configuration-domain-and-tls/) and
[Entry point](https://docs.platforma.bio/infrastructure-contract-entry-point/).

### Registry Mirrors

By default, the module creates ECR pull-through caches of the job software images and of the
backend image. The administrator can turn each one off. At the first pull, ECR copies an image into
the account. Later pulls read the cache. ECR accepts only some public registries as an upstream
without credentials, so the default upstream is a public registry that has both images. When the
software cache is on and the registry of the job images is not set, the module sets it to the
cache. A value that the administrator sets always has priority. The hand-off gives the path of the
backend cache to `platforma-tf-services`, which uses it when the administrator sets no backend
image. The nodes pull through the caches with the rights of the node role. See [Registries mirroring](https://docs.platforma.bio/registries-mirroring/).

### Tags

Each resource gets the tag `platforma-installation` with the installation name, and the tag
`platforma-component` with the purpose of the resource. The resources of the nodes get
`platforma-node-pool` instead of `platforma-component`. The cluster module gives the same tags to
the controllers, so the volumes, the access points and the load balancer have them too. With these
tags, an administrator can find all resources of an installation and split the bill by
installation, component and node pool. The GCP module uses the same keys as labels, so the keys
obey the stricter label rules of GCP. The keys of the module always have priority over the tags of
the input. See [Sizing and cost](https://docs.platforma.bio/plan-sizing-and-cost/).

### Checks

A check of the inputs is a validation: in `inputs/variables.tf` for an object input, in
`variables.tf` for a simple input. A check that needs a value that the module computes or reads
from AWS is a precondition in `checks.tf`. A few checks are on
the resource or data source that they protect. Some must stop the plan before the module uses an
input. Others need the value that the data source reads, for example the zone of a kept volume.
Each message names the input to change.

## Limits

- All nodes are x86_64 (amd64).
- A created VPC has room for at most four zones, because of its subnet layout.
- The backend runs in one zone. A failure of that zone stops the backend until the zone is back.
- AWS gives the names of some resources, so they do not start with `name`: the Auto Scaling
  groups of the node groups, the cluster security group and the log group of the control plane.
  Some resources cannot have tags, for example the EFS mount targets and the routes.
- The administrator needs the right to create IAM roles and attach policies. This right can give
  more rights than the module needs. A permissions boundary limits it. For the list of rights, see
  [Permissions](https://docs.platforma.bio/plan-permissions/).

## Related Pages

- [Install on custom infrastructure](https://docs.platforma.bio/install-custom-infrastructure/)
- [Terraform modules reference](https://docs.platforma.bio/reference-terraform-modules/)
- [Versions](https://docs.platforma.bio/reference-versions/)
