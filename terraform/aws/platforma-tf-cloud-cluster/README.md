# platforma-tf-cloud-cluster (AWS)

This module configures the cluster-wide objects of an EKS cluster that depend on AWS. It is the
second step of the AWS installation:

1. `platforma-tf-cloud-base` creates the AWS resources: the network, the EKS cluster, the node
   groups, the storage, the IAM roles.
2. This module installs into that cluster the objects that connect Kubernetes to AWS: the Gateway
   API CRDs, the cloud controllers, the CSI drivers, the StorageClasses, the GPU support and the
   Gateway.
3. `platforma-tf-services-cluster` and `platforma-tf-services` (cloud-agnostic) install Platforma
   on the cluster.

For the installation procedure, see
[Install in cloud with Terraform](https://docs.platforma.bio/install-cloud-terraform/). For the
roles of the modules, see
[How the modules split the work](https://docs.platforma.bio/infrastructure-contract-modules/) and
[Terraform modules](https://docs.platforma.bio/reference-terraform-modules/).

## Why a Separate Module

- The Kubernetes and Helm providers need a cluster that exists. `platforma-tf-cloud-base` creates
  that cluster, so the two modules are in different roots. Terraform applies them one after the
  other.
- The module creates Kubernetes objects. It has no AWS provider. The controllers that it installs
  create the cloud resources: the load balancer, the EBS volumes, the EFS access points and the
  DNS records. Only the destroy-time cleanup calls AWS directly, through the AWS CLI.
- The AWS-specific parts end in this module. Its output has the same keys for each cloud, so the
  services modules after it are cloud-agnostic. The GCP module of the same name gives the same
  output for GKE.

## Hand-Off Contract

### What It Takes

- `platforma_infrastructure`: the output object of `platforma-tf-cloud-base` for AWS. It tells the
  module about the cluster and its network, the node pools, the identities, the storage and the
  gateway. It also holds the settings of the installation. The module refuses an object of another
  cloud, or of another version of the hand-off contract.
- The settings of the installation are inputs of `platforma-tf-cloud-base`. This module reads them
  from the hand-off and does not ask for them again. Thus each setting has one source.
- The other inputs are only about the module itself: the names of the cluster-wide objects (see
  [Names](https://docs.platforma.bio/infrastructure-contract-names/)), which components to install
  and from which source, and the destroy-time cleanup.

`variables.tf` holds the descriptions of the inputs. `inputs/variables.tf` holds their types and
default values.

### What It Gives

The output `cluster_config` is the input of `platforma-tf-services-cluster`. It is plain data with
no credentials, and it has a contract version. It holds:

- the namespaces of the Platforma instances;
- the node pools: how a pod gets to the nodes of each pool, and for a job pool its node groups and
  the quota of its queue;
- the autoscaling: the cluster always has an autoscaler, and the ProvisioningRequest classes are
  optional;
- the cloud values: the identities, the registries, the resources of the backend node, the entry
  points, the volumes and the primary storage. Each entry point is a route to the Gateway listener
  of one host.

`outputs.tf` holds the output and the comments on its values. The
[Kubernetes contract](https://docs.platforma.bio/infrastructure-contract/) describes what the
services modules expect from it.

Two decisions of the output:

- The backend reaches S3 with its cloud identity (IRSA), so the S3 Secret names are empty.
- The module does not set the CA bundle and some S3 settings. Then `platforma-tf-services` applies
  its own defaults.

## Structure

Each file holds one concern. A value goes in the file of its concern.

| File | Concern |
|---|---|
| `versions.tf` | The versions of Terraform and of the providers. The module has no `provider` blocks. The root gives the providers. |
| `locals.tf` | The values that are not part of one concern. |
| `variables.tf`, `inputs.tf`, `inputs/` | The inputs, and their type conversion and checks. |
| `gateway.tf` | The entry point: the Gateway API CRDs, the AWS Load Balancer Controller, the namespace of the Gateway and the Gateway. |
| `dns.tf` | external-dns. |
| `autoscaler.tf` | The cluster autoscaler and the ProvisioningRequest CRD. |
| `storage.tf` | The EBS and EFS CSI drivers, the StorageClasses and the PersistentVolume of a kept database volume. |
| `gpu.tf` | The GPU support and the startup taint of a GPU node. |
| `cleanup.tf`, `scripts/` | The destroy-time cleanup. |
| `outputs.tf` | The output `cluster_config`. |
| `charts/` | The local Helm charts. |

## Design

### Strict Inputs

Terraform removes an unknown attribute of an object type with no error. Thus a typo in an optional
key is lost, and the module uses the default value. To stop this, the object inputs of the module
have the type `any` in `variables.tf`. The submodule `inputs/` converts them to their types and
compares the result with the raw value. A key that the type does not know stops the plan. The
other files read these inputs only through the submodule, so no resource uses them before the
check.

Terraform has no recursion. Thus the search goes down one depth level in each call of the
submodule `inputs/unknown-keys-level/`, and the depth of the search has a limit.

`platforma_infrastructure` is not part of this check. It comes unchanged from
`platforma-tf-cloud-base`, so the module checks only its cloud and its version.

### Components and Pinned Versions

- The module pins the version of each chart. A repository input changes only the source of a
  chart, for example a mirror. The mirror must hold the same versions. See
  [Helm charts](https://docs.platforma.bio/registries-mirroring-helm-charts/).
- Some versions must change together:
  - the AWS Load Balancer Controller and its IAM policy file in `platforma-tf-cloud-base`;
  - the AWS Load Balancer Controller and the Gateway API CRDs that it is built for;
  - the image of the cluster autoscaler and the ProvisioningRequest CRD of the local chart.
- `install = false` for a component means that the cluster already has it.
- A controller release waits until its pods are ready. Thus Terraform creates the objects that
  need a controller, for example the StorageClasses and the Gateway, only when the controller
  works.

For the current versions, see [Versions](https://docs.platforma.bio/reference-versions/) and
`locals.tf`. For a change of the pinned versions, see
[Upgrade Platforma](https://docs.platforma.bio/maintain-upgrading/).

### No Instance Metadata in Pods

`platforma-tf-cloud-base` sets the IMDS hop limit 1 on the nodes, so a pod in the pod network cannot read the instance metadata.
Thus each controller that calls an AWS API gets its region (and the VPC, when it needs it) from its
values or from the labels of its node. No controller depends on IMDS.

### IAM Identities

`platforma-tf-cloud-base` creates the IAM roles. This module gives each controller chart the
values of its ServiceAccount, with the IRSA annotation of the hand-off, and the chart creates the
ServiceAccount. The module gives the ServiceAccount values of the backend and of the jobs in the
output. See [Identity](https://docs.platforma.bio/infrastructure-contract-identity/).

### Gateway

- The AWS Load Balancer Controller implements the Gateway API. Each Gateway of the GatewayClass of
  this module gets one ALB.
- EKS has no Gateway API CRDs, so the module installs them before the controller. The controller
  enables its Gateway API support only when the CRDs exist at its start.
- The Gateway has one listener for each host, because a listener has at most one hostname. The
  name of a listener comes from a hash of its host. Thus it does not change when you add or remove
  other hosts, or change their order. The GCP module uses the same rule.
- With no host, the Gateway has one listener with no hostname, and the output has no entry point.
  This is for tests only.
- With TLS, the listeners are HTTPS with the ACM certificates of the hand-off. The ALB selects the
  certificate by the host (SNI) and uses HTTP/2 with the client, as gRPC needs. Without TLS, the
  listeners are HTTP. This is for tests only: the Desktop App requires TLS, and the ALB sends gRPC
  only on an HTTPS listener.
- The idle timeout of the ALB is above the longest pause in a gRPC stream. The chart refuses a
  value below a minimum, as `platforma-tf-cloud-base` does.
- The listeners accept routes only from the namespaces of the Platforma instances.
- The scheme of the gateway (external or internal) selects the public or the private subnets.
- The security group of the ALB comes from `platforma-tf-cloud-base`. The controller is set to
  create no security group and to change no rule of the nodes.

See [Entry point and TLS](https://docs.platforma.bio/infrastructure-contract-entry-point/) and
[Domain and TLS](https://docs.platforma.bio/configuration-domain-and-tls/).

### DNS

external-dns exists only when the installation has a DNS zone. It writes a record for each host of
the routes, only in that zone. It also deletes the record of a removed route. Its owner ID is the
name of the cluster, so it touches only the records of this cluster.

### Autoscaling

- The cluster autoscaler changes the sizes of the node groups of the cluster, which it finds by the
  cluster name. With the node-template tags of `platforma-tf-cloud-base`, it can scale a node
  group from zero.
- A new node comes from the node group that leaves the least free CPU and memory. Similar node
  groups get the same size.
- A running job must not stop. The job pods tell the autoscaler not to remove their node.
- A pod with local storage does not keep its node for all time: the autoscaler can remove that
  node.
- The jobs of a block run come in waves. Thus an idle node stays for some time, so that the next
  wave does not wait for a new node. The module sets these delays explicitly, so that a new
  version of the autoscaler cannot change them.
- A ProvisioningRequest asks the autoscaler for all nodes of one job at one time. The module
  installs the CRD and enables the feature only when a class is set. They come only with the
  autoscaler of this module. Thus with no autoscaler of this module, the output has no
  ProvisioningRequest classes.

See [Nodes, job queues and GPU](https://docs.platforma.bio/infrastructure-contract-jobs/).

### Storage

The module creates the StorageClasses itself, not through the charts of the drivers, so that it
controls their names, settings and tags. The database and logs EBS volumes are always
encrypted. `platforma-tf-cloud-base` sets the encryption of the scratch volumes. The workspace
mount uses TLS.

- **Database**: an EBS volume in the zone of the pod. It is kept (`Retain`).
- **Logs**: an EBS volume. `platforma-tf-cloud-base` sets whether it is kept.
- **Scratch**: an ephemeral EBS volume of a job pod. It goes with the pod. It cannot expand,
  because the backend sets its size at creation.
- **Workspace**: an EFS access point, shared by all pods (`ReadWriteMany`) and kept. Its owner is
  the `run_as` user and group of the hand-off, the user of the Platforma pods. Its mode lets only
  that user and group in. The contract fixes the mode, so it is not an input. The mount keeps no
  cache of absent names, so the backend sees a new file of a job at once.
- **Kept database volume**: when `platforma-tf-cloud-base` names an existing EBS volume, the module
  makes a static PersistentVolume for it. The backend claim binds to it, and the driver creates no
  new volume. The PersistentVolume has the size of the volume, so the claim must not ask for more.
  The PersistentVolume is in the zone of the volume, so the backend pod goes there.

See [Storage](https://docs.platforma.bio/infrastructure-contract-storage/).

### GPU

- The GPU nodes have the NVIDIA driver but no device plugin. The module installs the device plugin
  only when the hand-off has a GPU pool. The node selector of the GPU pool selects its nodes,
  because the cluster has no GPU feature discovery to label them.
- A new GPU node has a startup taint, so no job starts there before its GPUs are ready. The local
  chart `gpu-node-ready` removes the taint when the node reports its GPUs. The autoscaler knows
  this taint and does not count it as a reason that a pod cannot start.
- These releases do not wait for their pods, because the GPU nodes start later, when jobs need
  them.

### Labels and Tags

- The Kubernetes objects that the module creates directly, and the Gateway objects, have the labels
  `app.kubernetes.io/part-of` and `app.kubernetes.io/managed-by`.
- The load balancer, its target groups, the EBS volumes and the EFS access points get the tags of
  the installation from the hand-off, and the tag `platforma-component`. Its value tells what the
  resource is for: the volume kind, the workspace or the entry point. `platforma-tf-cloud-base`
  uses the same key on its own resources, so the costs of an installation can be split by
  component.

### Local Charts

`charts/` holds the objects that the module puts in the cluster as Helm charts of its own:

- The Gateway API CRDs and the ProvisioningRequest CRD: the upstream files, unchanged. Each file
  becomes one release with one lifecycle.
- The Gateway objects. They are objects of CRDs that the same apply installs. A Helm release can
  hold them, but a `kubernetes_manifest` resource needs the CRD at plan time.
- `gpu-node-ready`: a small DaemonSet that has no upstream chart.

The Helm provider updates a release of a local chart only when the chart version changes. Thus a
change of a template that changes the rendered objects needs a new chart version.

### Destroy

- The controllers create cloud resources that Terraform does not know. If Terraform removes the
  controllers first, these resources stay, and they can block the destroy of the VPC and of the DNS zone in
  `platforma-tf-cloud-base`.
- Thus the destroy order is: the Gateway, then the cleanup, then the controllers. The cleanup
  waits until the controllers delete the load balancer and the DNS records. If target groups or
  security groups of the controller stay, for example from an older configuration, it tries to
  delete them. It selects only the resources of this cluster by their tags and by the DNS owner
  ID. If the wait for the load balancer or for the DNS records has a timeout, the destroy fails.
- The cleanup runs the AWS CLI on the machine of the destroy. That machine needs AWS credentials
  with the rights of the cleanup. See
  [Permissions](https://docs.platforma.bio/plan-permissions/).
- The destroy reads the cleanup switch from the state. Thus a change of the switch has an effect
  only after an apply.
- The services and their workloads (routes, volume claims, job pods) use the controllers of this
  module. Thus the services must be destroyed before this module.
- The kept volumes (the database, the workspace, and the logs when kept) and their data stay after
  the destroy, outside Terraform.

See [Uninstall Platforma](https://docs.platforma.bio/maintain-uninstalling/).
