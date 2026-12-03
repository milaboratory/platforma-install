# platforma-tf-services

Terraform module that installs the Platforma backend service in one namespace. It installs the
chart `platforma-backend` at the version that the module pins (a fixed version).

Start with [`../../GUIDE.md`](../../GUIDE.md) for the whole installation.

- It runs in the root `services`, after the root `cluster`. It reads no state of another root. The
  root gives it the hand-off file `infrastructure` unchanged. The section
  [Order and Destroy](#order-and-destroy) shows all roots and their order.
- Write rights in the namespace of the instance are enough. The namespace and the Secrets must
  exist before the apply. The module creates no Secrets: see
  [the Secrets of the example root](../examples/services/README.md#secrets).
- It has no provider blocks. The root gives it the provider `helm`.
- It has no cloud logic. Only two values depend on the cloud: the type of the primary storage
  (`s3` or `gcs`) and the Gateway implementation.

## Terms

The words that more than one module uses (administrator, root, hand-off file, chart, release,
contract version, pinned version, instance, entry point, Gateway, IngressClass, Kueue, admission,
workload, ClusterQueue, LocalQueue, ResourceFlavor, WorkloadPriorityClass, AppWrapper, allocatable,
cloud identity, data library, Desktop App) are in the [Terms of the
installation](../../GUIDE.md#terms). This list has the words of this module only.

- **Chart values**: the settings that Helm gives to the chart. The module builds them from its two
  object inputs (`chart-values.tf`).
- **Jobs of Platforma**: the backend sends its jobs as AppWrappers to the LocalQueues of the
  namespace. The LocalQueues send them to the ClusterQueues that the infrastructure gives. A
  CronJob of the chart deletes old AppWrappers.

## Usage

```hcl
module "platforma" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/cloud-agnostic/platforma-tf-services?ref=<release tag>"

  namespace       = "platforma"
  infrastructure  = jsondecode(file("infrastructure.json"))   # hand-off file of the root `cluster`
  backend_service = {
    auth = { single_user = { enabled = true } }
  }
}
```

The module installs the chart `platforma-backend` from the OCI repository of the release (see
[Chart Source](#chart-source)).

A full example root, with the provider `helm` configured from `cluster_connection` for AWS and
GCP: [`../examples/services`](../examples/services/).

## Chart Source

`backend_service.chart_repository` is one of:

| Value | The module installs |
|---|---|
| An OCI or HTTP(S) repository (default `oci://ghcr.io/milaboratory/platforma-install`, or a mirror) | The chart `platforma-backend` from that repository, at the pinned version |
| A local directory | The chart directory `<directory>/platforma-backend`, for example `helm/charts` of a checkout of platforma-install at the release tag. Use it for an install machine with no internet access. Its `Chart.yaml` must have the pinned version, else the plan stops |

`null` gives the default.

The module pins `platforma-backend` `0.1.0` (`local.versions` in `locals.tf`). To update Platforma,
use a new release of the module. A mirror must hold the same versions.

## Inputs

Each object input is strict: an unknown key (a typo) at any depth stops the plan. `variables.tf`
declares the object inputs with the type `any`. Their types, default values and checks are in
`inputs/variables.tf`. If an input contains a value that is known only after apply, the check of
this input occurs at apply, before the module changes resources.

How an input key becomes a chart value:

- Each key of an object input has the same path as its chart value. The input uses snake_case,
  and the chart uses camelCase. For example, `jobs.max_request` becomes `jobs.maxRequest`.
- A few keys are for Terraform only, for example `contract_version`, and `release_name` and
  `chart_repository` of `backend_service`.
- Each chart value comes from one input only: `infrastructure` or `backend_service`.
- `chart-values.tf` builds the chart values from the two inputs.

| Input | Default | Description |
|---|---|---|
| `namespace` | `platforma` | The namespace of the release. It must be in `infrastructure.namespaces` |
| `infrastructure` | required | The values of the infrastructure. Use the output `infrastructure` of `platforma-tf-services-cluster`, or write the value by hand. A key with the value `null` gets its default (see below) |
| `backend_service` | `{}` | The values that the administrator sets |

In the output of `platforma-tf-services-cluster`, a value that is not set stays `null`.
`terraform output -json` keeps these `null` values. This module gives each `null` key its default
value. Thus the module accepts the hand-off file `infrastructure` as it is.

In the tables below, the column "Default" gives the default of each key as `key = value`.

### `infrastructure`

| Key | Chart value | Default |
|---|---|---|
| `contract_version` | — (Terraform only) | Required. One of `[1]` |
| `namespaces` | — (Terraform only) | `namespaces = ["platforma"]` |
| `run_as {user, group}` | `runAs` | `user = 1010`<br>`group = 1010` |
| `jobs.cluster_queues.ui {name, priority_class}` | `jobs.clusterQueues.ui {name, priorityClass}` | `name = "platforma-ui"`<br>`priority_class = "platforma-ui"` |
| `jobs.cluster_queues.batch {name, priority_classes {low, normal, high}}` | `jobs.clusterQueues.batch {name, priorityClasses}` | `name = "platforma-batch"`<br>`low = "platforma-low"`<br>`normal = "platforma-normal"`<br>`high = "platforma-high"` |
| `jobs.queue_statistics` | `jobs.queueStatistics` | `queue_statistics = true` |
| `jobs.max_request {cpu, memory, gpu {vram, cpu, memory}}` | `jobs.maxRequest` | `cpu` and `memory` are required<br>`cpu`: a whole number of cores, at least 1 (for example `15`)<br>`memory`, `vram`: a string with a unit (for example `"55Gi"`)<br>`gpu = {}` (no GPU jobs) |
| `jobs.service_account {create, name, annotations}` | `jobs.serviceAccount` | `create = true`<br>`name` is required<br>`annotations = {}` |
| `registries {default_docker_registry, trusted_docker_registries, assets_registry_url}` | `registries {defaultDockerRegistry, trustedDockerRegistries, assetsRegistryURL}` | `default_docker_registry = ""`<br>`trusted_docker_registries = []`<br>`assets_registry_url = ""` |
| `backend.node_selector`, `backend.tolerations` | `backend.nodeSelector`, `backend.tolerations` | `node_selector = null`<br>`tolerations = null`<br>With `null`, the chart puts the pod on its pool `backend` |
| `backend.service_account {create, name, annotations}` | `backend.serviceAccount` | `create = true`<br>`name` is required<br>`annotations = {}` |
| `backend.allocatable {cpu, memory_gib}` | — (Terraform only) | `allocatable = null`. What the backend pod can use on its node: `cpu` in cores, `memory_gib` in GiB. It sets the default resources of the backend pod. See [Backend Resources](#backend-resources) |
| `network.hosts` | — (Terraform only) | `hosts = []` |
| `network.entry_points[] {host, gateway {name, namespace, section_name, implementation, annotations}}` | `network.entryPoints[] {host, gateway {…, sectionName, …}}` | `entry_points = []`<br>`name = "platforma-gateway"`<br>`namespace = "platforma-gateway"`<br>`section_name = "platforma"`<br>`implementation` is required<br>`annotations = {}` |
| `network.backend_security_policy` | `network.backendSecurityPolicy` | `""` (no policy). A reference to a security object that the Gateway implementation attaches to the backend Service. `gke-gateway`: the name of a Cloud Armor policy (GCPBackendPolicy `securityPolicy`). The other implementations do not support it: the chart refuses a value |
| `network.entry_points[] {host, ingress {class_name, annotations, tls_secret {name}}}` | `network.entryPoints[] {host, ingress {className, annotations, tlsSecret}}` | `class_name` is required<br>`annotations = {}`<br>`tls_secret.name = ""` |
| `ca_bundle {config_map {name, key}, file_path}` | `caBundle {configMap, filePath}` | `config_map.name = ""` (no custom bundle)<br>`config_map.key = "ca-certificates.crt"`<br>`file_path = "/etc/ssl/certs/ca-certificates.crt"` |
| `volumes.<database\|logs\|workspace> {storage_class, volume_name}` | `volumes.<name> {storageClass, volumeName}` | `storage_class = "platforma-<name>"`<br>`volume_name = ""` |
| `volumes.scratch {enabled, storage_class, min_size, max_size}` | `volumes.scratch {enabled, storageClass, minSize, maxSize}` | `enabled = false`<br>`storage_class = "platforma-scratch"`<br>`min_size = ""`<br>`max_size = "16Ti"` |
| `primary_storage.s3 {bucket, region, prefix, endpoint, external_endpoint, data_integrity_checks, secret {access_key, secret_key}}` | `primaryStorage.s3 {…, externalEndpoint, dataIntegrityChecks, secret {accessKey, secretKey}}` | Set exactly one of `s3` and `gcs`<br>`bucket` is required<br>`data_integrity_checks = true`<br>`secret.access_key = { name = "", key = "access-key" }`<br>`secret.secret_key = { name = "", key = "secret-key" }`<br>other keys `= ""` |
| `primary_storage.gcs {bucket, project_id, prefix, service_account}` | `primaryStorage.gcs {bucket, projectID, prefix, serviceAccount}` | `bucket` is required<br>other keys `= ""` |

Notes:

- `network.hosts`: the host names that have DNS records and a TLS certificate. The host of each
  entry point must be in this list, or match a wildcard in it.
- `backend.node_selector` and `backend.tolerations` are Kubernetes objects. They use the Kubernetes
  field names (for example `tolerationSeconds`) and go to the chart unchanged.
- An empty Secret name in `primary_storage.s3.secret`: the backend uses its cloud identity, not a
  Secret.

### `backend_service`

| Key | Chart value | Default |
|---|---|---|
| `release_name` | — (Terraform only) | `release_name = "platforma"`. The name of the Helm release. The chart names the objects of the instance after it: the Service, the volume claims `<name>-database`, `<name>-logs`, `<name>-workspace` (when the chart creates it) and the LocalQueues `<name>-ui-tasks`, `<name>-batch-tasks`. Give each instance its own name when one namespace holds several instances. At most 32 characters |
| `chart_repository` | — (Terraform only) | `chart_repository = "oci://ghcr.io/milaboratory/platforma-install"`. See [Chart Source](#chart-source) |
| `debug` | `debug` | `debug = false` |
| `jobs {image_pull_max_retries, image {pull_secrets}, pod_annotations}` | `jobs {imagePullMaxRetries, image {pullSecrets}, podAnnotations}` | `image_pull_max_retries = 2`<br>`image.pull_secrets = []`<br>`pod_annotations = {}` |
| `jobs.scheduling {max_attempts, warmup_timeout, gpu_timeout}` | `jobs.scheduling {maxAttempts, warmupTimeout, gpuTimeout}` | `max_attempts = 3`<br>`warmup_timeout = "30m"`<br>`gpu_timeout = "10m"` |
| `jobs.secrets {name}` | `jobs.secrets` | `name = ""` (the license Secret) |
| `network.service {annotations, app_protocol}` | `network.service {annotations, appProtocol}` | `annotations = {}`<br>`app_protocol = null` (the chart selects the protocol) |
| `network.tls {enabled, secret {name}}` | `network.tls` | `enabled = false`<br>`secret.name = "platforma-backend-tls"` |
| `secrets.license`, `secrets.master_secret` | `secrets.license`, `secrets.masterSecret` | `license = { name = "platforma-license", key = "MI_LICENSE" }`<br>`master_secret = { name = "platforma-master-secret", key = "master-secret" }` |
| `volumes.database {size}` | `volumes.database {size}` | `size = "50Gi"` |
| `volumes.logs {enabled, size}` | `volumes.logs {enabled, size}` | `enabled = true`<br>`size = "30Gi"` |
| `volumes.workspace {size, existing_claim, sub_path}` | `volumes.workspace {size, existingClaim, subPath}` | `size = "1Ti"`<br>`existing_claim = ""`<br>`sub_path = ""` |
| `data_libraries[] {id, name, s3 \| gcs \| pvc}` | `dataLibraries[]` (`external_endpoint` → `externalEndpoint`, `existing_claim` → `existingClaim`, …) | `data_libraries = []` |
| `backend.image {repository, tag, pull_policy, pull_secrets}` | `backend.image {repository, tag, pullPolicy, pullSecrets}` | `repository = "quay.io/milaboratories/platforma"`<br>`tag = ""` (the app version of the chart)<br>`pull_policy = "IfNotPresent"`<br>`pull_secrets = []` |
| `backend {pod_annotations, pod_labels, affinity, resources}` | `backend {podAnnotations, podLabels, affinity, resources}` | `pod_annotations = {}`<br>`pod_labels = {}`<br>`affinity = {}`<br>`resources = null`: requests = limits = `infrastructure.backend.allocatable`, or 8 CPU and 32Gi. See [Backend Resources](#backend-resources) |
| `auth {show_user_list_to, single_user {enabled, token}, providers, extension_fields}` | `auth {showUserListTo, singleUser, providers, extensionFields}` | Exactly one sign-in mode is required<br>`show_user_list_to = "users"` (`users`, `admins` or `nobody`)<br>`single_user.enabled = false`<br>`single_user.token = { name = "platforma-single-user-token", key = "token" }`<br>`providers = []`<br>`extension_fields = []` |
| `extra_args` | `extraArgs` | `extra_args = []` |
| `env {variables, secret_variables[] {name, secret}, config_map_variables[] {name, config_map}}` | `env {variables, secretVariables, configMapVariables[] {name, configMap}}` | `variables = {}`<br>`secret_variables = []`<br>`config_map_variables = []` |
| `logging.rotation {size, count}` | `logging.rotation` | `size = "1Gi"`<br>`count = 10` |
| `logging.tree_changelog {enabled, max_size, max_backups}` | `logging.treeChangelog {enabled, maxSize, maxBackups}` | `enabled = true`<br>`max_size = "1Gi"`<br>`max_backups = 200` |
| `cleanup.app_wrappers {enabled, schedule, max_age, image {…}}` | `cleanup.appWrappers {enabled, schedule, maxAge, image {…}}` | `enabled = true`<br>`schedule = "0 3 * * *"`<br>`max_age = "120h"`<br>`image.repository = "containers.pl-open.science/milaboratories/pl-containers"`<br>`image.tag = "alpine.k8s.1.35.10"` |

Notes:

- `jobs.scheduling.warmup_timeout`: after Kueue admits a job, all its pods must be ready in this
  time. Else the job fails. The time includes the start of new nodes, the volumes and the image
  pull.
- `jobs.scheduling.gpu_timeout`: a GPU job fails when its pod is not on a GPU node in this time.
  Then the workflow can run the CPU variant of the job. It must be lower than `warmup_timeout`.
  The chart checks this rule at render time. `"0"` sets the limit off.
- `jobs.secrets.name`: the Secret with the values that a job can ask for, for example the license
  key `MI_LICENSE`. A job pod gets only the keys that it asks for, as environment variables.
- `logging.tree_changelog`: a log file with a summary of the changes of each transaction of the
  backend. It has its own size limit and number of old files.
- `cleanup.app_wrappers`: a CronJob deletes the finished AppWrappers of this release when they are
  older than `max_age`. Its image must have `kubectl` and `jq`.
- `backend.affinity`, `backend.resources` and the `pull_secrets` lists (`[{ name = "regcred" }]`)
  are Kubernetes objects. The module gives them to the chart unchanged.

### Backend Resources

The backend pod gets requests = limits (`backend.tf`):

| `backend_service.backend.resources` | `infrastructure.backend.allocatable` | The backend pod gets |
|---|---|---|
| not set | set, for example `{ cpu = 7.2, memory_gib = 26 }` | `cpu = "7.2"`, `memory = "26Gi"`: all of its node |
| not set | `null` (infrastructure written by hand) | `cpu = "8"`, `memory = "32Gi"`, the chart default |
| set | any | the value that you set. Only `requests` or only `limits`: the other one gets the same value |

When `infrastructure.backend.allocatable` is set, the plan stops for an explicit CPU or memory, in
`requests` or in `limits`, that is larger than the allocatable. Such a pod finds no node. The
module reads these forms of a Kubernetes quantity:

- CPU: cores (`"8"`, `"7.5"`) or millicores (`"7500m"`).
- Memory: bytes (`"34359738368"`), a binary suffix `Ki`, `Mi`, `Gi`, `Ti`, `Pi`, `Ei` (`"32Gi"`,
  `"32768Mi"`), or a decimal suffix `k`, `M`, `G`, `T`, `P`, `E` (`"30G"`).

The plan stops for a value in another form too, for example `"1e3"`.

`validation.checkSecrets` has no input. The module always sets it to `true`, so the chart checks at
install that each Secret that the values name exists and has its key.

Names that are not the plain camelCase of the input name:

| Input | Chart value |
|---|---|
| `registries.assets_registry_url` | `registries.assetsRegistryURL` |
| `auth.providers[].ldap.user_dn`, `bind_dn`, `base_dn`, `group_base_dn` | `userDN`, `bindDN`, `baseDN`, `groupBaseDN` |
| `auth.providers[].ldap.start_tls`, `insecure_tls`, `trusted_ca` | `startTLS`, `insecureTLS`, `trustedCA` |

A Kubernetes object keeps the Kubernetes field names and shape in the input too:
`infrastructure.backend.node_selector`, `infrastructure.backend.tolerations`,
`backend_service.backend.affinity`, `backend_service.backend.resources`, the annotations and the
labels go to the chart unchanged. The keys of `auth.providers[].map_fields` and `env.variables` go
to the chart unchanged too.

## Outputs

| Output | Description |
|---|---|
| `release` | The name (`platforma`), the namespace, the chart and its version, the app version |
| `entry_points` | The host of each entry point, and how the traffic gets to the backend (a Gateway or an IngressClass) |
| `chart_values` | The chart values as YAML, for debugging. They hold no secret: only references to Secrets. `terraform output -raw chart_values > values.yaml`, then `helm template` |
| `versions` | The contract version and the pinned chart version |

## Resources

| Resource | What it does and why | File |
|---|---|---|
| `helm_release.platforma_backend` | One release (`backend_service.release_name`, default `platforma`) of the chart `platforma-backend` in `namespace`. The chart creates the namespace objects of the backend: Deployment, Services, PersistentVolumeClaims, LocalQueues, job templates, ServiceAccounts, Role, routes or Ingresses, cleanup CronJob. `create_namespace = false`: the namespace exists before the apply, so write rights in it are enough | `backend.tf` |
| Precondition: namespace | `namespace` must be in `infrastructure.namespaces`. The infrastructure prepares only these namespaces for Platforma | `backend.tf` |
| Precondition: local chart | A local chart directory must hold the pinned chart version | `backend.tf` |
| Precondition: backend resources | An explicit CPU or memory of the backend pod must not be larger than `infrastructure.backend.allocatable`, and the module must be able to read it. See [Backend Resources](#backend-resources) | `backend.tf` |
| `module.inputs` | Gives the object inputs their types and default values, checks them, and stops the plan on an unknown key. A missing required value or a wrong type stops the plan with its path | `inputs.tf`, `inputs/` |
| Chart values | An explicit map from the two inputs to the chart values. A null value is left out, so that the chart default applies. No value selects a cloud | `chart-values.tf` |
| Contract version and pinned chart version | The contract version (`1`) and the chart version (`0.1.0`) of this release of the module. The accepted contract versions are in the first validation of `inputs/variables.tf` | `locals.tf`, `inputs/variables.tf` |

The checks at plan time are in `inputs/variables.tf`. Each failed check stops the plan:

- The contract version is not in the supported list.
- A required value is missing: `jobs.max_request`, a ServiceAccount name, the bucket, the Gateway
  implementation or the IngressClass.
- An entry point is wrong: the host is not a DNS name, a host is in the list two times, or the
  entry point sets none or both of `gateway` and `ingress`.
- The host of an entry point is not in `network.hosts`.
- The sign-in mode is wrong, or a sign-in provider is wrong.
- A Secret reference has no name.

Each secret input is a reference `{name, key}` to a Secret (the TLS Secret of an Ingress: `{name}`).
You cannot write a password or a key into the input. Such a value does not match the type, and the
plan stops.

## Order and Destroy

An installation has three roots. Apply them from left to right:

```
root cloud               root cluster                        root services
(cloud resources,   -->  1. platforma-tf-cloud-cluster   -->  platforma-tf-services
 Kubernetes cluster)     2. platforma-tf-services-cluster      (the Platforma backend)
```

- Each arrow is a set of hand-off files. The root `cloud` gives the description of its cloud
  resources and `cluster-connection.json`. The root `cluster` gives `infrastructure.json` and
  `cluster-connection.json`.
- A destroy goes from right to left: first the root `services`, then `cluster`, then `cloud`.

This module is the last step. Before the apply, the namespace must have the Secrets that
`backend_service` names.

A destroy of this module uninstalls the release with its routes or Ingresses. Then the load
balancer controller and the DNS controller of the cluster (if the cluster has them) delete the
load balancer and the DNS records of these routes.

The chart marks its PersistentVolumeClaims with `helm.sh/resource-policy: keep`. Thus a destroy
keeps the claims and their data. A new install with the same release name in the same namespace
uses them again. To remove the data, delete the claims by hand.

## Validation Without a Cluster

The plan of the module does not connect to the cluster for a new release. A root with the provider
`helm` set to an address that does not answer can plan the module. Then
`terraform show -json <plan> | jq -r .planned_values.outputs.chart_values.value` gives the values
for `helm template` and `helm lint`.
