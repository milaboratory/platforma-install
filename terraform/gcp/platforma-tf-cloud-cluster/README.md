# platforma-tf-cloud-cluster (GCP)

The second module of the GCP module pair. It configures the cluster-wide part of the GKE cluster
that depends on the cloud. Root: `cluster`, before `platforma-tf-services-cluster`. Rights:
cluster admin. At destroy it also needs cloud rights and the `gcloud` CLI on the machine that runs
Terraform (see [Rights of the Administrator](#rights-of-the-administrator)).

It creates Kubernetes objects only. It reads the output `platforma_infrastructure` of
`platforma-tf-cloud-base` of GCP from the hand-off file. It refuses an object of another cloud or
of another `cloud_infra_version` (strict equality).

Start with [`../../GUIDE.md`](../../GUIDE.md) for the whole installation.

## Terms

This module has no words of its own. The words that it uses (root, hand-off file, module pair,
Gateway, GatewayClass, listener, Gateway implementation, entry point, workspace, scratch volume,
StorageClass, CSI driver, PersistentVolume, NEG, ProvisioningRequest, finalizer) are in the
[Terms of the installation](../../GUIDE.md#terms). The hand-off object of this module is the
output `platforma_infrastructure` of `platforma-tf-cloud-base`.

## Usage

```hcl
module "cloud_cluster" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/gcp/platforma-tf-cloud-cluster?ref=<release tag>"

  platforma_infrastructure = jsondecode(file("../handoff/platforma-infrastructure.json"))
}

module "services_cluster" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/cloud-agnostic/platforma-tf-services-cluster?ref=<release tag>"

  cluster_config = module.cloud_cluster.cluster_config
}
```

See `../examples/cluster/` for a complete root.

## What It Creates

| File | Content |
|---|---|
| `storage.tf` | StorageClasses of the database (Retain), logs (Delete or Retain), scratch (Delete) and workspace (no provisioner); the static NFS PersistentVolume of the workspace for each namespace; the Job `kube-system/platforma-workspace-init` that makes the workspace directories owned by `run_as`; optional static PersistentVolume of a kept database disk. Default names: see `names.storage_classes` |
| `gateway.tf` | the gateway namespace and the Gateway (default names `platforma-gateway`; see `names.gateway`). The class comes from `platforma_infrastructure.gateway.class_name`: `gke-l7-global-external-managed`, or `gke-l7-rilb` for a private entry point. Static address; one listener for each host |
| `cleanup.tf`, `scripts/destroy-cleanup.sh` | destroy-time wait and cleanup of what the GKE controllers leave |
| `locals.tf` | the contract version, the Kubernetes labels, the job pools of `cluster_config` |
| `outputs.tf` | `cluster_config`, `workspace_volumes` |
| `inputs.tf`, `inputs/` | the types, defaults and checks of the object inputs; refuses unknown keys |

What it does not create, because GKE gives it:

| Component | On GKE |
|---|---|
| Gateway API CRDs | `gateway_api_config` of the cluster (standard channel) |
| CSI driver settings | the PD CSI driver add-on of the cluster; the StorageClasses here |
| cluster autoscaler | built into GKE (node pool autoscaling) |
| load balancer controller | the GKE Gateway controller |
| DNS controller | not necessary: the static address does not change, and `platforma-tf-cloud-base` writes the A records |
| GPU device plugin | GKE installs the driver and the device plugin on GPU node pools |

## Inputs

Each object input is strict: an unknown key (a typo) at any depth stops the plan. `variables.tf`
declares the object inputs with the type `any`. Their types, default values and checks are in
`inputs/variables.tf`. If an input contains a value that is known only after apply, the check of
this input occurs at apply, before the module changes resources.

See `variables.tf`. Only `platforma_infrastructure` is required. The other inputs are `names`
(the default names of the backend service), `components` (`workspace_init = { install, image }`:
the init Job of the workspace; `image = null` = the default busybox image) and `destroy_cleanup`.
The name of the workspace PersistentVolume (`platforma-workspace`) and its NFS mount options
(`hard`, close-to-open consistency, `lookupcache=positive`, no `noexec`) are fixed in
`storage.tf`.

## Outputs

### `cluster_config`

The input of `platforma-tf-services-cluster`:

- `contract_version`: the shape of `cluster_config` (1).
- `namespaces`.
- `node_pools`: `backend`, `ui`, `batch` and an optional `gpu`. Each job pool has `node_groups`
  and `quota` (from `node_pools.<pool>.quota` of `platforma-tf-cloud-base`; `null` = the capacity
  of the node groups). `node_groups[].name` is the name of the GKE node pool: the value of the
  node label `platforma.bio/node-group`.
- `autoscaling`: `enabled` is always `true` (GKE has the autoscaler), and `provisioning_request`.
- `cloud_values`: `run_as`, `jobs`, `registries`, `backend`, `network`, `ca_bundle`, `volumes`,
  `primary_storage`. `ca_bundle` is `null`: `platforma-tf-services` uses its default (the system
  bundle of the image). `primary_storage` holds `gcs`. `volumes.scratch` has `enabled = true`,
  `min_size = "32Gi"` and `max_size = "64Ti"` for Hyperdisk Balanced at 16000 IOPS (at most
  500 IOPS per GiB; the largest volume is 64 TiB).

### Gateway Listeners

`cloud_values.network` is `{ hosts, entry_points }`: one entry point for each host,
`{ host, gateway = { name, namespace, section_name, implementation = "gke-gateway" } }`. The
listeners of the Gateway and the `section_name` of the entry points:

| Hosts | Listeners | `section_name` |
|---|---|---|
| one or more | one for each host, name `<section_name>-<first 8 hex characters of sha1(host)>` (`gateway.section_name`, default `platforma`), with the hostname | the name of the listener of the host |
| none (only with `tls.mode = none`, tests) | one, name `gateway.section_name`, without hostname | no entry point (`entry_points = []`): an entry point needs a host |

Data libraries are not in `cloud_values`: their settings are values of the backend service
(`backend_service.data_libraries`). `platforma-tf-cloud-base` gives the backend the read rights on
their buckets.

### `workspace_volumes`

The names of the workspace PersistentVolumes, by namespace.

## Resources

| Resource | What it does and why | File |
|---|---|---|
| `terraform_data.destroy_cleanup` | at destroy, waits until the load balancer is gone and deletes what the GKE controllers leave. The Gateway and its namespace depend on it, so Terraform destroys them first | `cleanup.tf` |
| `kubernetes_namespace_v1.gateway`, `kubernetes_manifest.gateway` | the entry point: one listener for each host, `allowedRoutes` from the namespaces of Platforma. TLS: with `tls.mode = existing` the listener option `networking.gke.io/pre-shared-certs`; with `tls.mode = managed` the Gateway annotation `networking.gke.io/certmap` (class `gke-l7-global-external-managed`) or the listener option `networking.gke.io/cert-manager-certs` (class `gke-l7-rilb`). The names come from the hand-off `gateway.tls.certificates` and `gateway.tls.certificate_map`. A precondition refuses no hosts, except with `tls.mode = none` | `gateway.tf` |
| `kubernetes_storage_class_v1.pd` | the block volume classes `database` (Retain), `logs` (`disks.logs.reclaim_policy` of `platforma-tf-cloud-base`, default Delete) and `scratch` (Delete, only when enabled; no volume expansion: the backend sets the size of a scratch volume at creation). All use WaitForFirstConsumer. Each disk gets the labels of `platforma_infrastructure.labels` (with `platforma-installation`) and `platforma-component` = the name of its class (`database`, `logs` or `scratch`). See "Labels and Billing" in [`platforma-tf-cloud-base`](../platforma-tf-cloud-base/README.md#labels-and-billing) | `storage.tf` |
| `kubernetes_storage_class_v1.workspace`, `kubernetes_persistent_volume_v1.workspace` | the workspace: NFS, ReadWriteMany, Retain, `lookupcache=positive`, no `noexec` | `storage.tf` |
| `kubernetes_job_v1.workspace_init` | makes the workspace directory of each namespace, owned by the `run_as` user and group, mode 770 (no access for other users) | `storage.tf` |
| `kubernetes_persistent_volume_v1.database_kept` | the static PersistentVolume of a kept database disk: `storage.database_volume` of `platforma_infrastructure` (from `existing_storages.database_volume` of `platforma-tf-cloud-base`). CSI volume handle, capacity = the size of the disk, node affinity to the zone of the disk (`topology.kubernetes.io/zone`), `Retain`. Its name (`<database StorageClass>-kept`) goes to `cloud_values.volumes.database.volume_name` | `storage.tf` |

The output `cluster_config` also carries:

- `cloud_values.backend.allocatable`: the allocatable of the backend node from
  `platforma-tf-cloud-base`;
- `cloud_values.backend.service_account` with the Workload Identity annotation, and
  `cloud_values.jobs.service_account` without annotations;
- `cloud_values.registries`: the input `registries` of `platforma-tf-cloud-base`. An empty
  `default_docker_registry` there gets the path of its software cache.

## Rights of the Administrator

The administrator applies and destroys the root `cluster`:

- In Kubernetes: cluster admin. That is `roles/container.admin` on the project, or
  `roles/container.clusterViewer` and a Kubernetes binding to the ClusterRole `cluster-admin`.
  The address and the CA certificate of the cluster come from the hand-off file.
- At destroy only (`scripts/destroy-cleanup.sh`): `roles/compute.loadBalancerAdmin` (it lists the
  forwarding rules, and lists and deletes the network endpoint groups:
  `compute.forwardingRules.list`, `compute.networkEndpointGroups.list`,
  `compute.networkEndpointGroups.delete`) and `roles/compute.securityAdmin` (it lists and deletes
  the firewall rules: `compute.firewalls.list`, `compute.firewalls.delete`). The script uses the
  credentials of `gcloud auth login`.

## Private Entry Point

With `gateway.scheme = internal` in `platforma-tf-cloud-base`, the hand-off has
`class_name = gke-l7-rilb` and a regional internal address. This module makes the same Gateway
with that class and the same listeners. The TLS options are listener options:
`networking.gke.io/pre-shared-certs` names regional SSL certificates (`tls.mode = existing`), and
`networking.gke.io/cert-manager-certs` names a regional Certificate Manager certificate
(`tls.mode = managed`).

The external class takes a Certificate Manager certificate through a certificate map instead. A
precondition accepts only these two classes. The objects of the backend service are the same for
both classes.

## Known Limits (Found in the Test)

- gRPC streams: by default, the GKE Gateway gives each backend service a timeout of 30 s. Then
  the load balancer cuts a gRPC stream after 30 s (measured: RST_STREAM at 30 s). Platforma needs
  gRPC streams of 300 s to 12 h. A `GCPBackendPolicy` with `timeoutSec` on the backend Service
  fixes it (measured: a 330 s stream held). It is a namespace object that targets the Service of
  the release, so the chart of the backend creates it, not this module.
  Status: the chart `platforma-backend` (`helm/charts/platforma-backend`, version 0.1.0, the chart
  that `platforma-tf-services` installs) creates a `GCPBackendPolicy` with `timeoutSec: 86400` and
  a `HealthCheckPolicy` for the backend Service when an entry point has
  `implementation = gke-gateway`. This module writes that value into `cluster_config`. Thus an
  installation with these modules has the long timeout. Check it after the install:
  `kubectl -n <namespace> get gcpbackendpolicy`. A new policy needs some minutes to reach the load
  balancer. An older chart without this policy cuts the streams after 30 s.
- The GKE Gateway controller leaves its firewall rule `gkegw1-<id>-l7-<network>-global` after the
  Gateway is deleted. `scripts/destroy-cleanup.sh` deletes it.
- NFS caches attributes and positive names (the attribute cache, up to 60 s). After a rename or a
  chmod on one node, `ls` or `stat` on another node can show the old state for some seconds. An
  `open` checks the file again (close-to-open), so file contents are always current.

## Destroy

1. Destroy the root `services` first: the routes and their NEGs go.
2. `terraform destroy` of the root `cluster`: the Gateway goes. Its finalizer holds the delete until
   the load balancer is gone. Then `scripts/destroy-cleanup.sh` waits until no forwarding rule
   (global or regional) uses the static address. It deletes the NEGs and the Gateway firewall
   rules left in the network.
3. The workspace PersistentVolumes and the database StorageClass have reclaim `Retain`: the files
   of the Filestore share and the database disk stay.
