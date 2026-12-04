# platforma-tf-services-cluster

This Terraform module sets up the cluster-wide part of a Platforma installation on Kubernetes. It
is the same for all clouds. It does these tasks:

- It creates the Platforma namespaces.
- It installs the job queue controller Kueue and the AppWrapper controller.
- It creates the Kueue objects that Platforma uses: the ResourceFlavors, the ClusterQueues, the
  WorkloadPriorityClasses and the ProvisioningRequest admission checks.
- It gives the access rights that the backend and the installer of the backend need.
- It writes the hand-off value `infrastructure` for the module `platforma-tf-services`.

This README tells the design of the module. For the installation steps, see
[Install in cloud with Terraform](https://docs.platforma.bio/install-cloud-terraform/) and
[Install on your own infrastructure](https://docs.platforma.bio/install-custom-infrastructure/).
For the place of each module, see
[Terraform modules of the contract](https://docs.platforma.bio/infrastructure-contract-modules/)
and the [Terraform modules reference](https://docs.platforma.bio/reference-terraform-modules/).

## Terms

- **Job pool**: a node pool for jobs: `ui` (UI tasks), `batch` (batch jobs) and, optionally, `gpu`
  (GPU jobs). Each job pool has one ResourceFlavor and its own quota.
- **Node group**: a group of nodes of the same size in one job pool. A cluster autoscaler can add
  nodes to a node group, up to its maximum size.
- **Allocatable of a node group**: the CPU and the memory that one job can use on one node of the
  group. It is smaller than the allocatable that Kubernetes reports for the node, because the
  DaemonSets also use the node.
- **Integration**: a kind of job that Kueue manages, for example a Kubernetes Job or an
  AppWrapper.

## Place in the Installation

An installation on Kubernetes has three Terraform roots. Each root writes hand-off files that the
next root reads. A root never reads the state of another root.

```
root cloud               root cluster                        root services
(cloud resources,   -->  1. platforma-tf-cloud-cluster   -->  platforma-tf-services
 Kubernetes cluster)     2. platforma-tf-services-cluster      (the Platforma backend)
```

- This module runs in the root `cluster`, after the cloud module `platforma-tf-cloud-cluster`. The
  cloud module installs the cloud parts of the cluster (for example storage and load balancer) and
  writes `cluster_config`, the input of this module.
- A cluster that is not made by a cloud module does not need the cloud module. Its owner writes
  `cluster_config` manually. The example root [`../examples/services-cluster`](../examples/services-cluster/)
  shows this case.
- The module makes no cloud resources. It checks the cloud values and copies them to its output.
  It removes only the keys without a value from the network entry points. It uses only two of the
  cloud values: the name of the backend ServiceAccount (for the access rights) and the
  Gateway implementations of the entry points (for the install rights).
- The module has no provider blocks. The root gives it the providers `helm`, `kubernetes` and
  `kubectl` (alekc/kubectl), with cluster admin rights. Thus the root can use the module with
  `count` or `for_each`, and can remove it without errors.

## Hand-off Contract

The contract is the set of agreements between the infrastructure and the backend: which values
the infrastructure gives, and in which shape. A contract version (a number) is in the input
`cluster_config` and in the output `infrastructure`. The module stops the plan when the input has a
contract version that this release does not support. See
[Infrastructure contract](https://docs.platforma.bio/infrastructure-contract/).

The module takes two inputs:

- `cluster_config` (required): what the cluster gives. It has the contract version, the Platforma
  namespaces, the node pools with their node groups, the autoscaling settings, and the cloud
  values. The cloud values are the facts of the cloud that the backend needs: identities, storage,
  registries, network entry points and similar values.
- `components` (optional): what the module installs and creates, the names of the objects, and
  the sources of the charts and the images.

The module gives three outputs:

- `infrastructure`: the input `infrastructure` of `platforma-tf-services`. It is plain data with no
  credentials, so the root can write it to a JSON file and the next root can read it unchanged. It
  has the namespaces and the cloud values of `cluster_config`. It also has the values that this
  module adds: the names of the queues and of the priority classes, the switch of the queue
  statistics, the largest job, and the placement of the backend pod.
- `quotas`: the quotas of the job pools before the module rounds them. They are for the operator
  to see.
- `versions`: the contract version and the pinned versions of the components.

The output `infrastructure` depends on all resources and checks of the module. Thus the next root
gets it only when the cluster part is ready.

[`variables.tf`](variables.tf) and [`outputs.tf`](outputs.tf) describe each input and output. The
types, the default values and the checks of the inputs are in
[`inputs/variables.tf`](inputs/variables.tf).

## Structure

| File | Concern |
|---|---|
| `variables.tf`, `outputs.tf` | The interface of the module |
| `versions.tf` | The versions of Terraform and of the providers |
| `inputs.tf`, `inputs/` | The submodule that gives the inputs their types and default values, and checks them |
| `locals.tf` | The values that many files read: contract version, pinned versions, names, switches, job pools |
| `namespaces.tf` | The Platforma namespaces, and the namespaces of the components that the module installs |
| `kueue.tf` | The Helm release of Kueue and its configuration |
| `appwrapper.tf` | The Helm release of AppWrapper and the source of its chart |
| `capacity-nodes.tf` | The nodes of a pool without an autoscaler: their read and their checks |
| `capacity.tf` | From the node groups to the quotas and the job limits |
| `quantities.tf` | Helpers that parse Kubernetes quantities (for example `16Gi` or `3920m`) |
| `queues.tf` | The Kueue objects of Platforma |
| `rbac.tf` | The access rights of the backend and of the installer |
| `checks.tf` | Plan-time checks of the components that the module does not install or create, and of the ProvisioningRequest CRD |

The checks of the nodes are in `capacity-nodes.tf`, next to the code that reads the nodes. A value that
only one file uses is in that file. The files read the inputs only through the
submodule `inputs/`, never through the variables.

## Design

### Strict Inputs

People often write the inputs manually, so a typo must stop the plan. Terraform drops an unknown
key of an object type with no error, and then uses the default value of the key. For example, a
typo in the name of the switch that turns off the install of Kueue would install Kueue.

For this reason, `variables.tf` declares the object inputs with the type `any`. The submodule
`inputs/` gets each input two times: as given, and converted to its type. It compares the two
values level by level and stops the plan at each key that the type does not know. Terraform has no
recursion, so a small submodule (`inputs/unknown-keys-level/`) does one level, and the module calls
it once for each level. The number of levels is fixed. It is larger than the depth of the deepest
key of the inputs.

Each output of `inputs/` has the check as a precondition. Thus no resource uses an input before the
check. When an input has a value that is known only after apply, its check occurs at apply, before
the module changes resources.

### Two Queues and Their Flavors

The backend sends two kinds of work: short UI tasks that a user waits for, and batch jobs. Each
kind has its own ClusterQueue, so that a large batch load does not block the UI. Each job pool has
one ResourceFlavor with the node selector and the tolerations of the pool. Kueue adds them to each
pod that it admits on the flavor.

- The UI queue uses the `ui` flavor.
- The batch queue uses the `batch` flavor and, when the GPU pool is set, the `gpu` flavor. The
  `batch` flavor has a GPU quota of 0, so Kueue puts each GPU job on the `gpu` flavor.
- The ClusterQueues admit only the workloads of the Platforma namespaces.

The UI queue can borrow the free quota of the batch queue. A switch
(`components.kueue.ui_borrows_batch_quota`) can turn this off.

- Both ClusterQueues are in one cohort.
- The UI queue also has the `batch` flavor with a nominal quota of 0. When the UI quota is full,
  Kueue tries this flavor and borrows the free batch quota. The UI task then runs on the batch
  nodes.
- The UI queue lends nothing (`lendingLimit` 0), so the UI quota stays for the UI tasks.
- The batch queue borrows nothing (`borrowingLimit` 0), so a batch job never uses the UI quota.
- The UI queue has no GPU resource, so it never borrows GPUs.

There is no preemption. A job of Platforma fails when one of its pods stops before its end. So
Kueue must never stop a running job to make room for another job.

The WorkloadPriorityClasses order the jobs in one queue only. The UI tasks have one class of their
own. The batch jobs have three classes: low, normal and high. The backend reads the names of the
ClusterQueues and of the WorkloadPriorityClasses from `infrastructure`. The other Kueue names are
internal to the cluster. See [Jobs](https://docs.platforma.bio/infrastructure-contract-jobs/) and
[Names](https://docs.platforma.bio/infrastructure-contract-names/).

### Quotas

The quota of a job pool is the amount of CPU, memory and GPUs that Kueue admits in the pool at the
same time. When `cluster_config` gives a quota, the module uses it. With an autoscaler, this quota
must not be larger than the capacity of the node groups at their maximum size. When
`cluster_config` gives no quota, `autoscaling.enabled` selects the rule:

- `true`: a cluster autoscaler adds and removes the nodes. The quota is the capacity when each
  node group has its maximum size: the sum of the maximum size × the allocatable of each node
  group. Each node group must give its allocatable. The producer of `cluster_config` must subtract
  the requests of the DaemonSets from it. If not, a job of the maximum size cannot start.
- `false`: there is no autoscaler. For each job pool, the input gives the quota and the
  allocatable together, or none of them. With none of them, the module reads the nodes of the pool
  at plan and computes them:
  - Each node that the module reads must have a node group of its pool. A pool with an empty node
    selector reads all nodes of the cluster.
  - Only the nodes that are Ready and schedulable count for the capacity.
  - The label `platforma.bio/node-group` of a node names its node group. The plan stops at a node
    without this label, at a node with an unknown node group, and at a pool with no counted node.
  - The room of a node is the allocatable that Kubernetes reports for the node, minus a margin for
    the DaemonSets. The margin is simple and larger than necessary, on purpose: it must hold the
    DaemonSets of any cluster. GPUs have no margin.
  - The quota of the pool is the sum of the room of its nodes. The allocatable of a node group is
    the smallest room of its nodes.

  This rule has two limits. The quota follows the nodes only when the module is applied again.
  And the pools must be only for Platforma: when other workloads use a pool, give the quota and the
  allocatable manually.

The module rounds the quotas of the ClusterQueues down, so that a quota is never larger than the
capacity.

### The Largest Job

`infrastructure` tells the backend the largest job that one node can run (`max_request`). The
backend makes a larger request of a job smaller, down to this value, so that each job can start on
one node. The value is always the size of one node of one node group, never the CPU of one group
with the memory of another:

- CPU jobs: the batch node group with the most memory.
- GPU jobs: the GPU node group with the most GPU memory, then with the most memory.

CPU is in whole cores, rounded down, because the backend accepts only whole cores.

### ProvisioningRequest Admission Checks

With a ProvisioningRequest, Kueue asks the cluster autoscaler for all nodes of a job before it
admits the job. Thus a job does not start on part of its nodes. `cluster_config` can give a
provisioning class for CPU jobs and a class for GPU jobs. Each class is optional, and one class can
be for both kinds of job.

- The module makes one AdmissionCheck and one ProvisioningRequestConfig for each different class.
- Each check applies only to the flavors of its kind of job: the CPU check to `ui` and `batch`, the
  GPU check to `gpu`.
- A class without an autoscaler, or a GPU class without a GPU pool, stops the plan.
- Kueue starts its ProvisioningRequest controller only when the ProvisioningRequest CRD exists at
  the start of Kueue. So the module checks this CRD at plan, before it installs Kueue.

### Install or Use Existing Components

Each component is optional: Kueue, AppWrapper, the Kueue objects and the Platforma namespaces. A
cluster can have them already, for example from another team. When the module does not install or
create a component, `checks.tf` reads the cluster at plan and stops the plan when the component is
not there. The module reads a Kueue object only when its CRD exists, so a cluster without Kueue
gives a clear message, not an API error.

- The module does not support a new Kueue without the Kueue objects: `install = true` with
  `create_queues = false` stops the plan.
- A change from `install = true` to `install = false` uninstalls the component that the module
  installed. The plan-time check still finds the old installation, so it does not stop the plan.
  Thus the other copy of the component must exist before this change. See
  [Upgrading](https://docs.platforma.bio/maintain-upgrading/).
- Some cluster-wide names are fixed: the component namespaces, the Helm releases, the
  ResourceFlavors, the cohort and the admission checks. Thus only one installation of the module in
  a cluster can install the components and create the Kueue objects. A second installation uses
  the same components and queues, and only its ClusterRoles need other names.
- The ClusterQueues admit only the namespaces of the installation that created them. So the
  namespaces of a second installation must also be in the `cluster_config` of the first one, or
  the queues do not admit their jobs. Then the first installation can also own these namespaces,
  and its destroy deletes them with their data.

### Pinned Versions and Mirrors

The module pins the chart versions of Kueue and AppWrapper, and the tag and digest of the Kueue
image. The AppWrapper chart of MiLaboratories pins the tag and digest of its image itself, so the
pinned chart version also pins the image. A digest pins the content of an image: a tag can move, a digest cannot. The inputs can
change only the source of a chart or an image, for example a mirror. The mirror must hold the same
versions. See [Versions](https://docs.platforma.bio/reference-versions/),
[Mirror Helm charts](https://docs.platforma.bio/registries-mirroring-helm-charts/) and
[Mirror images](https://docs.platforma.bio/registries-mirroring-images/).

- The AppWrapper image is a MiLaboratories build of the upstream controller. The upstream
  controller can read a Job that it has just created from a cache that is not current. Then it
  fails a correct job, and the users see a job that fails with no reason. `locals.tf` tells the
  details.
- The admission webhooks of AppWrapper are off by default, because only the backend creates
  AppWrappers. They are necessary when other users can create AppWrappers in the cluster: then
  the webhook refuses an AppWrapper with objects that its creator cannot create directly.
- The AppWrapper chart can come from a local directory, for an install machine with no internet
  access. Helm cannot select a version in a directory, so a precondition compares the version in
  `Chart.yaml` with the pinned version.

### Kueue Configuration

- The Kueue configuration file replaces the whole file of the chart. So the module also sets the
  values that it does not change, as copies of the chart defaults.
- Kueue manages only the integrations that Platforma uses: Kubernetes Jobs and AppWrappers. The
  backend wraps each job in an AppWrapper, so all parts of a job start together or not at all.
- Kueue does not manage the jobs of `kube-system` and of the namespaces of Kueue and AppWrapper.
- Kueue exports the metrics of the quota and the usage of each ClusterQueue.

The module applies the Kueue objects with the `kubectl` provider. Their CRDs do not exist at the
first plan, and the `kubernetes` provider needs the CRD at plan. The provider uses server-side
apply, and at destroy it waits until each object is gone.

### Access Rights

- **Queue statistics** (optional): the backend shows the quota and the usage of its two
  ClusterQueues to the users. ClusterQueues are cluster-scoped, so the module makes a ClusterRole
  with read rights on these two queues only, and binds it to the backend ServiceAccount of each
  Platforma namespace. All instances of the installation share the queues, so the numbers include
  all of them.
- **Install with namespace admin rights**: the module always makes this role. The release of the
  backend creates objects of custom resources: LocalQueues, Gateway routes and the objects that
  the Gateway implementation attaches. Its Role gives the backend rights on AppWrappers and Kueue
  Workloads. Kubernetes does not let a user give a right that the user does not have. The built-in
  ClusterRole `admin` has no rights on custom resources. So the module makes a ClusterRole with the
  label `aggregate-to-admin`, and Kubernetes adds its rules to `admin`. An installer with only
  `admin` in a namespace can then install the backend there. The module adds the rules of a
  Gateway implementation only when an entry point uses it.

See [Permissions](https://docs.platforma.bio/plan-permissions/).

### Order and Destroy

The roots apply from left to right and destroy from right to left. In this module, the namespaces
and the plan-time checks go first, then Kueue. Then come AppWrapper (a Kueue integration) and the Kueue objects (the Kueue webhooks
validate them). A destroy goes in the opposite order and removes only what the module installed or
created. The output `infrastructure` comes last. See [Upgrading](https://docs.platforma.bio/maintain-upgrading/) and
[Uninstalling](https://docs.platforma.bio/maintain-uninstalling/).

Three effects of a destroy are important:

- **A destroy deletes the AppWrapper CRD, and with it all AppWrappers.** The running jobs of
  Platforma stop. Thus the root `services` must go first, when no job runs.
- **A destroy deletes the data that the backend keeps.** The chart of the backend keeps its
  PersistentVolumeClaims at uninstall, but this module owns the Platforma namespaces. When the
  module deletes a namespace, Kubernetes deletes the claims in it. The data on their volumes can
  then go too. A change of `components.namespaces.create` from true to false has the same effect.
- **The destroy of the Platforma namespaces can take a long time.** The load balancer controller of
  the cloud deletes its cloud objects some minutes after the destroy of the backend, and until
  then its finalizers keep the namespace. The module waits longer than the provider default. If the
  wait still ends too early, the destroy can run again.

### Copies to Keep the Same

Terraform cannot share these values between modules, and no test compares them. A change of one
copy needs a change of the other copies.

- The checks of the tolerations, the network and the image pull policy: `inputs/variables.tf` of
  this module and of `platforma-tf-services`. Both modules accept input that is written manually.
- The Gateway rules in `rbac.tf`: the kinds that the chart `platforma-backend` creates for each
  Gateway implementation.
- The Kueue configuration in `kueue.tf`: the copied chart defaults. Compare them with the new chart
  when Kueue is updated.
