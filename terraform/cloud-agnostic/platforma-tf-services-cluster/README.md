# platforma-tf-services-cluster

Terraform module that sets up the cluster-wide part of a Platforma cluster. It is the same for all
clouds. It creates the namespaces of Platforma, installs Kueue and AppWrapper, and creates the
ResourceFlavors, the ClusterQueues, the WorkloadPriorityClasses and the ProvisioningRequest
admission checks. The [Terms of the installation](../../GUIDE.md#terms) and the
[Terms](#terms) of this module explain these words. Start with [`../../GUIDE.md`](../../GUIDE.md)
for the whole installation.

- One module for all clouds. It reads no cloud value: `cluster_config.cloud_values` goes unchanged
  to the output `infrastructure`.
- It runs in the root `cluster`, after `platforma-tf-cloud-cluster`. `platforma-tf-cloud-cluster`
  is the module for one cloud (AWS or GCP): it installs the cloud parts of the cluster (storage,
  load balancer, autoscaler) and writes `cluster_config`, the input of this module. A customer with
  their own cluster does not use it and writes `cluster_config` by hand. The section
  [Order and Destroy](#order-and-destroy) shows all roots and their order.
- It needs cluster admin rights. It has no provider blocks: the root gives it the providers `helm`,
  `kubernetes` and `kubectl` (alekc/kubectl).

## Terms

The words that more than one module uses (root, hand-off file, contract version, chart and Helm
release, CRD, kubeconfig, Kueue, admission, workload, ClusterQueue, LocalQueue, ResourceFlavor,
WorkloadPriorityClass, cohort, AppWrapper, ProvisioningRequest, provisioning class, quota and
nominal quota, allocatable, node pool, job pool, node group, taint and toleration, cluster
autoscaler, cloud values, pinned version, Desktop App) are in the
[Terms of the installation](../../GUIDE.md#terms). This list has the words of this module only.

- **Integration**: a kind of job that Kueue manages, for example Kubernetes Jobs (`batch/job`) or
  AppWrappers.
- **lendingLimit, borrowingLimit**: `lendingLimit` is the maximum quota that a ClusterQueue lends
  to its cohort. `borrowingLimit` is the maximum quota that a ClusterQueue borrows from its cohort.
  A limit of 0 stops the lending or the borrowing.
- **AdmissionCheck**: a condition that Kueue checks before it admits a job. The ProvisioningRequest
  admission check admits a job only when the autoscaler has made its nodes ready.

## Usage

```hcl
module "services_cluster" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/cloud-agnostic/platforma-tf-services-cluster?ref=<release tag>"

  cluster_config = module.cloud_cluster.cluster_config   # or written by hand
  components     = {}                                    # optional
}

# The hand-off of the root `cluster` to the root `services`:
#   terraform output -json infrastructure > infrastructure.json
# The root `services` also reads cluster-connection.json, the file of the root `cloud`.
# The module does not read it.
output "infrastructure" { value = module.services_cluster.infrastructure }
```

Example roots:

- With a cloud module: the AWS and GCP example roots `cluster` apply `platforma-tf-cloud-cluster`
  and then this module (`../../aws/examples/cluster`, `../../gcp/examples/cluster`).
- With your own Kubernetes cluster: [`../examples/services-cluster`](../examples/services-cluster/).
  Use this root when you bring your own cluster, without a cloud module. It has a sample
  `cluster_config` and a sample connection file, with values that you replace.

## Inputs

Each object input is strict: an unknown key (a typo) at any depth stops the plan. `variables.tf`
declares the object inputs with the type `any`. Their types, default values and checks are in
[`inputs/variables.tf`](inputs/variables.tf). If an input contains a value that is known only after
apply, the check of this input occurs at apply, before the module changes resources.

### `cluster_config` (Required)

| Key | Description |
|---|---|
| `contract_version` | Required. A contract version that this release supports: `[1]`. Another value stops the plan |
| `namespaces` | Required. The Platforma namespaces. The module creates them, and the ClusterQueues admit only their workloads |
| `node_pools.backend` | Optional. `node_selector` and `tolerations` of the backend pod. If it is not set, the chart puts the backend pod on the nodes with the label `platforma.bio/pool=backend` |
| `node_pools.ui`, `node_pools.batch` | Required. The job pools of the UI tasks and the batch jobs. See [Node pools](#node-pools) |
| `node_pools.gpu` | Optional. The job pool of the GPU jobs. See [Node pools](#node-pools) |
| `autoscaling.enabled` | Required. Selects the quota rule. See [Autoscaling](#autoscaling) |
| `autoscaling.provisioning_request` | Required (its keys are optional). The ProvisioningRequest class of each kind of job. See [Autoscaling](#autoscaling) |
| `cloud_values` | Required. The values that the module copies unchanged to the output `infrastructure`. See [Cloud values](#cloud-values) |
| `cloud_values.network` | Optional. The hosts and the entry points. See [Network](#network) |

#### Node Pools

- Each job pool (`ui`, `batch`, `gpu`) has `node_selector`, `tolerations`, `node_groups` and an
  optional `quota { cpu, memory_gib }`.
- Each node group has `name`, `max_size` and an optional `allocatable { cpu, memory_gib }`.
  `allocatable` is what one job can use on one node: the allocatable of the node minus the
  requests of the DaemonSets. The module uses it as is, and the job limits come from it. The
  cloud modules subtract the DaemonSets already (their input `allocatable_reserve`). When you set
  `allocatable` by hand, subtract them yourself: with a larger value, a job of the maximum size
  cannot start.
- A node group of `gpu` also has `gpu_memory_gib` and `gpus_per_node` (default 1), and the `quota`
  of `gpu` also has `gpus`.
- `node_selector` and `tolerations` are Kubernetes objects. They use the field names and the shape
  of Kubernetes: `tolerations[] { key, operator, value, effect, tolerationSeconds }`. The module
  gives them unchanged to the ResourceFlavors and to the output `backend`.
- With `autoscaling.enabled = true`, each node group must have `allocatable`.
- With `autoscaling.enabled = false`, set `quota` and `allocatable` together, or none of them. See
  [Quotas without an autoscaler](#quotas-without-an-autoscaler-autoscalingenabled--false).

#### Autoscaling

- `autoscaling.enabled = true`: a cluster autoscaler adds and removes the nodes of the job pools.
  The quota of a queue is the sum of `max_size × allocatable` of the node groups.
- The cloud modules always set `true`, because their node groups use a cluster autoscaler.
- `autoscaling.enabled = false`: a custom cluster without an autoscaler. The quota is the capacity
  of the nodes that exist now (see below).
- `autoscaling.provisioning_request.cpu` and `.gpu`: the ProvisioningRequest class of CPU jobs
  (flavors `ui`, `batch`) and of GPU jobs (flavor `gpu`). An example class is
  `best-effort-atomic-scale-up.autoscaling.x-k8s.io`.
- `null` turns ProvisioningRequest off for this kind of job: Kueue admits these jobs by quota only.
- These values stop the plan: a class with `autoscaling.enabled = false`, an empty string, or a
  `gpu` class without `node_pools.gpu`.

#### Cloud Values

- The keys are `run_as`, `jobs`, `registries`, `backend`, `network`, `ca_bundle`, `volumes` and
  `primary_storage`. The type `cloud_values` in [`inputs/variables.tf`](inputs/variables.tf) gives
  the full shape.
- Required: `jobs.service_account.name`, `backend.service_account.name`, and exactly one of
  `primary_storage.s3` and `primary_storage.gcs`.
- A value that is not set stays `null`, and `platforma-tf-services` applies its default.
- `backend.allocatable { cpu, memory_gib }`: optional. What the backend pod can use on one node of
  the pool `backend` (CPU in cores, memory in GiB). Without explicit resources,
  `platforma-tf-services` gives the backend pod this value. An explicit value that is larger stops
  its plan. `null`: the pod gets 8 CPU and 32Gi.

#### Network

- `cloud_values.network` is `{ hosts, entry_points, backend_security_policy }`.
  `backend_security_policy` is optional: a reference to a security object that the Gateway
  implementation attaches to the backend Service (for `gke-gateway`, the name of a Cloud Armor
  policy), or `null`.
- `hosts`: the hosts that DNS and TLS cover. `*` matches exactly one label of a DNS name.
- `entry_points[]`: `{ host, gateway = { name, namespace, section_name, implementation,
  annotations } }` or `{ host, ingress = { class_name, annotations, tls_secret = { name } } }`.
- Each host is in the list one time only.
- Each entry point has exactly one of `gateway` and `ingress`.
- `gateway.implementation` is `aws-load-balancer-controller`, `gke-gateway`, `azure-agc` or
  `generic` (any other Gateway implementation).
- `gateway.name` and `ingress.class_name` must not be empty.
- DNS and TLS must work for the host of each entry point. So `hosts` must have the host itself, or
  the wildcard `*.<parent domain>`. This is the rule of TLS certificates: `*.example.com` is good
  for `a.example.com`, but not for `example.com` or `a.b.example.com`.
- A value that breaks one of these rules stops the plan.

### Quotas Without an Autoscaler (`autoscaling.enabled = false`)

Each job pool has one of two modes. A mix stops the plan.

- `quota` of the pool and `allocatable` of each node group are set: the module uses them and does
  not read the nodes of the pool.
- `quota` and `allocatable` are not set: the module reads the nodes of the pool at plan, with the
  `node_selector` of the pool as the label selector. The nodes that it reads give the quota and the
  allocatable.

When the module reads the nodes, only the nodes that are Ready and schedulable count. The room of
a node is the allocatable that the node reports, minus a margin for the DaemonSets: 0.7 CPU + 3 %
of the CPU, and 1 GiB + 5 % of the memory (`local.node_margin` in `capacity.tf`). The margin is
larger than the DaemonSets need, on purpose. GPUs have no margin.

- The quota of the pool is the sum of the room of its nodes.
- The `allocatable` of a node group is the smallest room of its nodes. The job limits come from it.
  The label `platforma.bio/node-group` of a node names its node group.

The plan stops and names the node when the node has no label `platforma.bio/node-group`, or when
the label names a node group that is not in `node_groups` of the pool. It also stops when a pool
has no Ready and schedulable node. A GPU node reports its GPUs only after the device plugin starts.
Apply the module again after a change of the nodes. The pools must be only for Platforma: when
other workloads use a pool, set `quota` and `allocatable` manually.

### `components` (Optional)

| Key | Default | Description |
|---|---|---|
| `queue_statistics.enabled` | `true` | Read rights of the backend on the two ClusterQueues. With `false`, the Desktop App shows no queue statistics |
| `kueue.cluster_queues` | `{ui = "platforma-ui", batch = "platforma-batch"}` | The names of the ClusterQueues |
| `kueue.priority_classes` | `{ui, low, normal, high}` = `platforma-<name>` | The names of the WorkloadPriorityClasses. Four different names: the UI tasks have their own class |
| `kueue.install` | `true` | The Kueue controller, its CRDs and its configuration |
| `kueue.create_queues` | `true` | ResourceFlavors, ClusterQueues, WorkloadPriorityClasses, admission checks. `false` with `install = true` stops the plan |
| `kueue.ui_borrows_batch_quota` | `true` | The UI queue can use the idle quota of the batch flavor. See below |
| `kueue.chart_repository` | `oci://registry.k8s.io/kueue/charts` | The source of the Kueue chart |
| `kueue.image` | `{repository = "registry.k8s.io/kueue/kueue", pull_policy = "IfNotPresent"}` | |
| `appwrapper.install` | `true` | The AppWrapper controller and its CRD |
| `appwrapper.chart_repository` | `oci://ghcr.io/milaboratory/platforma-install` | The source of the chart `appwrapper`: an OCI or HTTP(S) repository (the default, or a mirror), or a local directory that holds the directory `appwrapper`. A local directory, for example `helm/charts` of a checkout of platforma-install at the release tag, is for an install machine with no internet access; it must have the pinned version in its `Chart.yaml`, else the plan stops |
| `appwrapper.image` | `{repository = "containers.pl-open.science/milaboratories/pl-containers", pull_policy = "IfNotPresent"}` | |
| `appwrapper.webhooks_enabled` | `false` | The admission webhooks of AppWrapper (chart value `webhooks.enabled`). Platforma does not need them: only the backend creates AppWrappers. Set `true` when other users can create AppWrappers in the cluster. Then the validating webhook refuses an AppWrapper with objects that its creator cannot create directly |
| `namespaces.create` | `true` | Create the namespaces of `cluster_config.namespaces` |
| `rbac.namespace_admin_role` | `platforma-namespace-admin` | The name of the ClusterRole that adds the rights on the Kueue and AppWrapper objects to the role `admin`. Two installations of the module in one cluster need two different names |
| `rbac.queue_reader_role` | `platforma-queue-reader` | The name of the ClusterRole that lets the backend read its two ClusterQueues; its ClusterRoleBindings are `<name>-<namespace>`. Two installations of the module in one cluster need two different names |

`kueue.ui_borrows_batch_quota = true` lets the UI queue borrow the free batch quota:

- Both ClusterQueues are in the cohort `platforma`.
- The UI queue has two flavors. The first one is the UI flavor with the UI quota. The second one is
  the batch flavor with a nominal quota of 0.
- When the UI quota is full, Kueue tries the second flavor. Its own quota is 0, so the UI queue
  borrows the free quota of the batch queue on the batch flavor. Kueue then admits the UI task on
  the batch nodes.
- The UI queue lends nothing: its flavor has `lendingLimit: 0`. Thus the UI quota stays for the UI
  tasks.
- The batch queue borrows nothing: each of its resources has `borrowingLimit: 0`. Thus a batch job
  never uses the UI quota.
- The UI queue has no GPU resource, so it never borrows GPUs.
- With `false`, the two ClusterQueues are separate: no cohort and no limits.

The module pins the versions and the images. `chart_repository` and `image.repository` change
only the source: a mirror must hold the same versions.

| Component | Version | Image |
|---|---|---|
| Kueue | chart `0.16.9` | `kueue:v0.16.9@sha256:35237193...cd28a4` |
| AppWrapper | chart `appwrapper` `0.2.0` (upstream v1.2.3) | `pl-containers:appwrapper-v1.2.3-milab.1@sha256:17bd6b48...52dd35` |

The AppWrapper image is the MiLaboratories build of v1.2.3. The upstream controller can fail jobs
that are correct, and users then see jobs that fail without a reason. The comment "Pinned
versions" in `locals.tf` tells the details. The end of the tag is the number of this build.

## Outputs

| Output | Description |
|---|---|
| `infrastructure` | The input `infrastructure` of `platforma-tf-services`. Plain data with no credentials. You can write it to a JSON file and read it again with no change. The root `cluster` gives it as its output `infrastructure` |
| `quotas` | The nominal quotas of the ClusterQueues for each job pool (cores, GiB): `quota`, or the capacity by the rule of `autoscaling.enabled` |
| `versions` | The contract version and the pinned versions: `kueue_chart`, `kueue_image`, `appwrapper_chart`, `appwrapper_image` |

The module builds `infrastructure` from these values:

| Key | From |
|---|---|
| `contract_version`, `namespaces` | `cluster_config` |
| `jobs.cluster_queues` | `components.kueue.cluster_queues` and `priority_classes` |
| `jobs.queue_statistics` | `components.queue_statistics.enabled` |
| `jobs.max_request` | The size of the largest job. See below |
| `run_as`, `jobs.service_account`, `registries`, `ca_bundle`, `volumes`, `primary_storage` | `cluster_config.cloud_values`, unchanged |
| `network` | `cluster_config.cloud_values.network`. An entry point has no `null` keys: only its host and one of `gateway` and `ingress` |
| `backend.node_selector`, `backend.tolerations` | `cluster_config.node_pools.backend`, or `null` |
| `backend.service_account` | `cluster_config.cloud_values.backend.service_account` |

`jobs.max_request` is the largest job that one node can run. The backend makes a larger request of
a job smaller, down to these values. Thus each job can start on one node.

- `cpu`, `memory`: one node of the batch node group with the most memory.
- `gpu`: one node of the GPU node group with the most VRAM. If two groups have the same VRAM, the
  group with more memory. The value is `{vram, cpu, memory}`, or `{}` without a GPU pool.
- CPU is in whole cores, rounded down.

## Resources

| Resource | What it does and why | File |
|---|---|---|
| `module.inputs` | Converts the inputs to their types, applies the default values and runs the checks. An unknown key or a wrong value stops the plan with its path | `inputs.tf`, `inputs/` |
| `kubernetes_namespace_v1.platforma` | The Platforma namespaces (`components.namespaces.create`) | `namespaces.tf` |
| `kubernetes_namespace_v1.component` | The namespaces `kueue-system` and `appwrapper-system`, when the module installs these components | `namespaces.tf` |
| `helm_release.kueue` | Kueue, at the pinned version. Integrations `batch/job` and `workload.codeflare.dev/appwrapper` | `kueue.tf` |
| `helm_release.appwrapper` | The chart `appwrapper` with the MiLaboratories build of the controller image. A destroy removes its CRD too | `appwrapper.tf` |
| `kubectl_manifest.resource_flavor` | `platforma-ui-flavor`, `platforma-batch-flavor`, `platforma-gpu-flavor`, with the node selector and the tolerations of the pool | `queues.tf` |
| `kubectl_manifest.cluster_queue` | The ClusterQueues `ui` and `batch`. They admit only the workloads of `cluster_config.namespaces`. No preemption. The quota of each flavor comes from `capacity.tf` | `queues.tf`, `capacity.tf`, `quantities.tf` |
| `kubectl_manifest.priority_class` | The four WorkloadPriorityClasses of `components.kueue.priority_classes` (default `platforma-ui` 10000, `platforma-high` 1000, `platforma-normal` 100, `platforma-low` 10) | `queues.tf` |
| `kubectl_manifest.provisioning_request_config`, `kubectl_manifest.admission_check` | One pair for each provisioning class in use. See below | `queues.tf` |
| `data.kubernetes_resources.pool_nodes` | With `autoscaling.enabled = false`: the nodes of each job pool without `quota`. They give the quota and the allocatable | `capacity.tf` |
| `kubernetes_cluster_role_v1.queue_reader`, `kubernetes_cluster_role_binding_v1.queue_reader` | `components.rbac.queue_reader_role` (default `platforma-queue-reader`) and its bindings `<name>-<namespace>`: `get`, `list`, `watch` on the two ClusterQueues for the backend ServiceAccount of each namespace (`components.queue_statistics.enabled`) | `rbac.tf` |
| `kubernetes_cluster_role_v1.namespace_admin` | `components.rbac.namespace_admin_role`, default `platforma-namespace-admin`. It lets an installer with only `admin` in a namespace install the backend. See below | `rbac.tf` |
| `data.kubernetes_resources.namespace`, `required_crd`, `required_kueue_object` | Plan-time checks. A component that the module does not install must be in the cluster already: the namespaces, the Kueue CRDs, the ClusterQueues, the WorkloadPriorityClasses, the AppWrapper CRD. With a provisioning class, the ProvisioningRequest CRD must exist | `checks.tf` |
| `terraform_data.node_contract` | With `autoscaling.enabled = false`: stops the plan at a node without a known node group, or at a pool where the module counts no node | `capacity.tf` |

ProvisioningRequest checks:

- One class in use: one pair with the name `platforma-provisioning-request`.
- Two classes in use: two pairs, `platforma-provisioning-request-cpu` and
  `platforma-provisioning-request-gpu`.
- Each ClusterQueue uses a check only on the flavors of its kind of job (`onFlavors`). The check of
  the CPU jobs is on `ui` and `batch`. The check of the GPU jobs is on `gpu`.

The ClusterRole `platforma-namespace-admin` (`components.rbac.namespace_admin_role`):

- Kubernetes does not let a user give a right that the user does not have (the RBAC escalation
  check). The Role of the backend has rights on custom resources. The built-in ClusterRole `admin`
  has no rights on custom resources.
- This ClusterRole has the label `rbac.authorization.k8s.io/aggregate-to-admin`. Thus Kubernetes
  adds its rules to the ClusterRole `admin` (aggregation).
- Rules: all verbs on LocalQueues and AppWrappers; `get`, `list` and `watch` on Kueue Workloads.
- For each Gateway implementation in `cloud_values.network.entry_points`: all verbs on the route
  that the chart creates, and on the objects that the chart attaches to the route.

The values that many files read (contract version, pinned versions, names, switches, job pools)
are in `locals.tf`. A value that only one file uses is in that file. The helpers that parse
Kubernetes quantities are in `quantities.tf`. The validations of the inputs are in
[`inputs/variables.tf`](inputs/variables.tf).

### Copies to Keep the Same

Terraform cannot share these values, and no test compares them. When you change one copy, change
the other copies too.

- The checks of the tolerations, the network and the image pull policy: `inputs/variables.tf` of
  this module and of `platforma-tf-services`. Both modules accept input that is written by hand.
- The Gateway rules in `rbac.tf` (`gateway_admin_rules`): the kinds that the chart
  `platforma-backend` creates for each Gateway implementation.
- The Kueue configuration in `kueue.tf`: the copied chart defaults. Compare them with the new chart
  when you update Kueue.

## Order and Destroy

An installation has three roots. Apply them from left to right:

```
root cloud               root cluster                        root services
(cloud resources,   -->  1. platforma-tf-cloud-cluster   -->  platforma-tf-services
 Kubernetes cluster)     2. platforma-tf-services-cluster      (the Platforma backend)
```

- Each arrow is a set of hand-off files. The root `cloud` writes `platforma-infrastructure.json`
  (its cloud resources) and `cluster-connection.json`. The root `cluster` writes
  `infrastructure.json`. The root `services` reads `infrastructure.json` and the
  `cluster-connection.json` of the root `cloud`.
- After a change in one root, plan the later roots and apply where the plan shows changes. See
  [Changes After the First Install](../../GUIDE.md#changes-after-the-first-install).
- A destroy goes from right to left: first the root `services`, then `cluster`, then `cloud`.

In this module, Kueue goes first. Then come AppWrapper (a Kueue integration) and the Kueue objects
(the Kueue webhooks check them). A destroy goes in the opposite order. A destroy removes only what
the module installed or created.

At destroy, the module waits until the Platforma namespaces are gone, for at most 30 minutes. The
load balancer controller of the cloud deletes its cloud objects some minutes after the destroy of
the root `services`. Until then, its objects in the namespace keep finalizers, and the namespace
stays in the state `Terminating`. If the wait ends too early, run the destroy again.

Dangerous operations:

- **A destroy deletes the AppWrapper CRD** (`crd.keep = false`). When Kubernetes deletes a CRD, it
  deletes all objects of this kind. So all AppWrappers are deleted, and the running jobs of
  Platforma stop. Destroy the root `services` first, when no job runs.
- **Setting `install = false` deletes the component.** If the module installed Kueue or AppWrapper,
  and you then set `install = false`, the apply uninstalls it. The plan-time check reads the
  cluster before the apply, so it still finds the old installation and does not stop the plan.
  After the apply, the cluster has no Kueue (or no AppWrapper), and no job of Platforma can start.
  Install the other copy of the component first, and only then set `install = false`.
