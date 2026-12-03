# platforma-tf-cloud-cluster (AWS)

This module configures the cluster-wide objects of an EKS cluster that depend on AWS: the Gateway
API CRDs, the CSI drivers and the StorageClasses, the cloud controllers (AWS Load Balancer
Controller, cluster autoscaler, external-dns), the GPU device plugin and the Gateway.

Start with [`../../GUIDE.md`](../../GUIDE.md) for the whole installation.

- It reads the output `platforma_infrastructure` of `platforma-tf-cloud-base` for AWS and refuses an
  object of another cloud (`cloud != "aws"`) or of an unknown `cloud_infra_version`.
- It creates Kubernetes objects only. The controllers create the cloud resources (the load balancer,
  the volumes, the DNS records).
- It has no `provider` blocks. The root `cluster` gives the Kubernetes and Helm providers with
  cluster admin rights.
- Its output `cluster_config` is the input of `platforma-tf-services-cluster`, contract version 1.

## Terms

The words that more than one module uses (root, module pair, hand-off file, contract version,
`cluster_config`, cloud values, pinned version, CRD, CSI driver, StorageClass, PersistentVolume,
Gateway, GatewayClass, listener, route, ALB, IRSA, cluster autoscaler, entry point, scratch volume,
workspace and ProvisioningRequest) are in the [Terms of the installation](../../GUIDE.md#terms).
This list has the words of this module only.

- **Gateway API on AWS**: the AWS Load Balancer Controller implements the Gateway API. The
  GatewayClass of this module (default name `platforma-alb`) names its controller
  `gateway.k8s.aws/alb`, and each Gateway of this class gets one ALB.
- **external-dns**: a controller that writes the DNS records of the hosts of the routes.
- **IMDS** (instance metadata service): the EC2 service that gives a node its metadata and the
  credentials of its role. The nodes have the hop limit 1, so the pods cannot read it.

## Usage

```hcl
locals { infra = jsondecode(file("../handoff/platforma-infrastructure.json")) }

module "cluster" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/aws/platforma-tf-cloud-cluster?ref=<release tag>"

  platforma_infrastructure = local.infra
}

output "cluster_config" { value = module.cluster.cluster_config }
```

A full example root with the provider blocks: [`../examples/cluster`](../examples/cluster/).

## What It Creates

| File | Content |
|---|---|
| `locals.tf` | The contract version, the hand-off values, the switches, the pinned versions, the ServiceAccount values, the labels, the cloud tags of each component. |
| `gateway.tf` | The Gateway API CRDs, the AWS Load Balancer Controller, the namespace and the chart of the Gateway. |
| `dns.tf` | external-dns. |
| `autoscaler.tf` | The ProvisioningRequest CRD and the cluster autoscaler. |
| `storage.tf` | The EBS and EFS CSI drivers and the StorageClasses. |
| `gpu.tf` | The NVIDIA device plugin and `gpu-node-ready`. |
| `cleanup.tf`, `scripts/destroy-cleanup.sh` | The destroy-time cleanup. |
| `outputs.tf` | The output `cluster_config`. |
| `inputs.tf`, `inputs/` | The types, the default values and the checks of the object inputs; refuses unknown keys. |
| `charts/` | The local charts (see "Local charts"). |

## Inputs

Each object input is strict: an unknown key (a typo) at any depth stops the plan. `variables.tf`
declares the object inputs with the type `any`. Their types, default values and checks are in
`inputs/variables.tf`. If an input contains a value that is known only after apply, the check of
this input occurs at apply, before the module changes resources.

| Input | Purpose |
|---|---|
| `platforma_infrastructure` | The JSON hand-off of `platforma-tf-cloud-base`. |
| `names` | Names of the StorageClasses, the Gateway, its namespace, its listener and the GatewayClass. Defaults: `platforma-*`. See "Gateway listeners". |
| `components` | `install` and the chart repository of each component. The versions are pinned in `locals.tf`. `cluster_autoscaler.install = false` also turns off the ProvisioningRequest classes. |
| `destroy_cleanup` | Destroy-time cleanup: on/off, AWS CLI profile, timeout. |

The settings of the installation are inputs of `platforma-tf-cloud-base`. This module reads them
from `platforma_infrastructure`:

| Setting in `platforma-tf-cloud-base` | Read from | Used for |
|---|---|---|
| `disks` | `storage.disks` | The EBS StorageClasses; `volumes.scratch.min_size` and `max_size`. |
| `workspace.base_path` | `storage.workspace.base_path` | The directory of the EFS access points. |
| `existing_storages.database_volume` | `storage.database_volume` | The static PersistentVolume of a kept database volume, and `cloud_values.volumes.database.volume_name`. |
| `provisioning_request` | `autoscaling.provisioning_request` | `cluster_config.autoscaling.provisioning_request`, the CRD and the autoscaler flag. |
| `registries` | `registries` | `cluster_config.cloud_values.registries`, unchanged. |
| `hosts`, `gateway`, `tls`, `dns` | `gateway` | The Gateway listeners, the ALB (scheme, security group, idle timeout, certificates) and external-dns. `gateway.scheme` is `external` (the ALB scheme `internet-facing`) or `internal`. |

### Gateway Listeners

- Each host has its own listener.
- The name of the listener is `<section_name>-<first 8 hex characters of sha1(host)>`. It does not
  change when you add or remove other hosts.
- With no host (tests only), the one listener has no hostname and the name
  `names.gateway.section_name`.

## Pinned Versions

| Component | Version |
|---|---|
| Gateway API CRDs (standard) | v1.6.0 (local chart `charts/gateway-api-crds`) |
| AWS Load Balancer Controller | chart 3.6.2 (the IAM policy file of `platforma-tf-cloud-base` is for this version) |
| cluster autoscaler | chart 9.59.0, image v1.35.0; ProvisioningRequest CRD of 1.35.0 (local chart) |
| AWS EBS CSI driver | chart 2.67.2 |
| AWS EFS CSI driver | chart 4.5.4 |
| external-dns | chart 1.23.0 |
| NVIDIA device plugin | chart 0.20.1 |

## Outputs

### `cluster_config`

- `contract_version`: 1.
- `namespaces`: the namespaces of the Platforma instances.
- `node_pools`: `backend`, `ui`, `batch` and optional `gpu`. Each pool has `node_selector` and
  `tolerations`. A job pool also has `node_groups` (`name`, `max_size`, `allocatable`; a GPU node
  group also `gpu_memory_gib` and `gpus_per_node`) and `quota`.
- `autoscaling`: `enabled` is always `true` (this module installs the cluster autoscaler, or the
  cluster has one). `provisioning_request` gives the class of CPU jobs and of GPU jobs.
- `cloud_values`: `run_as`, `jobs`, `registries`, `backend`, `network`, `ca_bundle`, `volumes`,
  `primary_storage`. `backend.allocatable` is the allocatable of the backend node from
  `platforma-tf-cloud-base`. `ca_bundle` is `null`, and `primary_storage.s3` has only `bucket`, `region`,
  `prefix` and the empty Secret names (the backend uses its cloud identity): for the other values,
  `platforma-tf-services` uses its defaults.

`cloud_values.network` is `{ hosts, entry_points }`: one entry point for each host,
`{ host, gateway = { name, namespace, section_name, implementation = "aws-load-balancer-controller" } }`,
where `section_name` is the name of the Gateway listener of that host. With no host there is no
entry point.

`run_as` has one source: the input `run_as` of `platforma-tf-cloud-base`. This module reads it from
`platforma_infrastructure.run_as`.

## Resources

| Resource | What it does and why | File |
|---|---|---|
| `helm_release.gateway_api_crds` | The Gateway API CRDs. EKS has none. | `gateway.tf` |
| `helm_release.load_balancer_controller` | The Gateway implementation: it creates the ALB. | `gateway.tf` |
| `kubernetes_namespace_v1.gateway`, `helm_release.gateway` | The GatewayClass, the LoadBalancerConfiguration and the Gateway: one listener for each host, HTTPS with the ACM certificates (selected by SNI), routes only from the namespaces of the instances. The ALB negotiates HTTP/2, as gRPC needs. The ALB idle timeout is `gateway.idle_timeout_seconds` of `platforma-tf-cloud-base` (default 3600; the chart refuses less than 300). The Gateway uses the security group of `platforma-tf-cloud-base`, so the controller makes none. | `gateway.tf` |
| `helm_release.external_dns` | The records of the HTTPRoutes and the GRPCRoutes in the zone. | `dns.tf` |
| `helm_release.provisioning_request_crd`, `helm_release.cluster_autoscaler` | The autoscaler (`expander = least-waste`: the node group that leaves the least free CPU and memory). With a ProvisioningRequest class, the CRD and `--enable-provisioning-requests`. The autoscaler does not remove a node with a job pod: the job pods have `cluster-autoscaler.kubernetes.io/safe-to-evict: "false"`. | `autoscaler.tf` |
| `helm_release.ebs_csi`, `helm_release.efs_csi` | The CSI drivers. They get the region from their values or from the node labels, not from IMDS. | `storage.tf` |
| `kubernetes_storage_class_v1.ebs["database"]` | gp3, `WaitForFirstConsumer`, `Retain`. | `storage.tf` |
| `kubernetes_persistent_volume_v1.database_kept` | Optional. The static PersistentVolume of a kept database volume: `storage.database_volume` of `platforma_infrastructure` (from `existing_storages.database_volume` of `platforma-tf-cloud-base`). CSI volume handle, capacity = the size of the volume, node affinity to the zone of the volume (`topology.kubernetes.io/zone`), `Retain`. Its name (`<database StorageClass>-kept`) goes to `cloud_values.volumes.database.volume_name`. | `storage.tf` |
| `kubernetes_storage_class_v1.ebs["logs"]` | gp3, `WaitForFirstConsumer`, reclaim policy from `disks.logs` of `platforma-tf-cloud-base`. | `storage.tf` |
| `kubernetes_storage_class_v1.ebs["scratch"]` | Default gp3, 16000 IOPS, 1000 MiB/s, encrypted; `WaitForFirstConsumer`, `Delete`, no volume expansion (the backend sets the size of a scratch volume when it creates the volume, and the size does not change later). The settings come from `disks.scratch` of `platforma-tf-cloud-base`. `volumes.scratch.min_size` = IOPS / (IOPS per GiB of the type); `max_size` at least 16Ti. | `storage.tf` |
| `kubernetes_storage_class_v1.workspace` | EFS access points owned by `platforma_infrastructure.run_as` (user and group), directory mode 770 (fixed by the contract: the run_as user and the run_as group have access, other users have none), `Retain`, `lookupcache=positive`. | `storage.tf` |
| `helm_release.nvidia_device_plugin`, `helm_release.gpu_node_ready` | The device plugin, and the removal of the startup taint `nvidia.com/gpu-not-ready` when the node reports `nvidia.com/gpu`. | `gpu.tf` |
| `terraform_data.destroy_cleanup` | The destroy-time cleanup (see "Destroy"). | `cleanup.tf` |

The Kubernetes objects that the module creates (the gateway namespace, the StorageClasses, and the
GatewayClass, the LoadBalancerConfiguration and the Gateway of the local chart) have the labels
`app.kubernetes.io/part-of = platforma` and `app.kubernetes.io/managed-by = terraform`.

The cloud resources that the controllers create get the tags of `platforma_infrastructure.tags`
(with `platforma-installation`) and the tag `platforma-component`: `database`, `logs` or `scratch`
on the EBS volumes of the StorageClass of that name, `workspace` on the EFS access points,
`entry-point` on the load balancer and its target groups. See "Tags and Billing" in
[`platforma-tf-cloud-base`](../platforma-tf-cloud-base/README.md#tags-and-billing).

## Rights of the Administrator

The administrator applies and destroys the root `cluster`:

- In Kubernetes: cluster admin. This is an EKS access entry with the policy
  `AmazonEKSClusterAdminPolicy`. The creator of the cluster has it. Another IAM principal must be
  in `kubernetes.admin_principal_arns` of `platforma-tf-cloud-base` (the root `cloud`).
- `aws eks get-token` needs no IAM action. The address and the CA certificate of the cluster come
  from the hand-off file.
- At destroy only (the cleanup script): `tag:GetResources`,
  `elasticloadbalancing:DeleteTargetGroup`, `ec2:DescribeSecurityGroups`,
  `ec2:DeleteSecurityGroup`; with DNS also `route53:ListResourceRecordSets`.

## Destroy

The destroy order in the module: the Gateway, then the cleanup, then the controllers. The cleanup
waits until the AWS Load Balancer Controller deletes the load balancer of the cluster (tag
`elbv2.k8s.aws/cluster`), deletes target groups and security groups with that tag that are left,
and waits until external-dns deletes its records. It runs the AWS CLI on the machine of the
destroy: the machine needs AWS credentials with these rights (environment or
`destroy_cleanup.aws_profile`). With `destroy_cleanup.enabled = false`, the destroy does not run
the script.

Destroy the root `services` before this module: its routes, PVCs and AppWrappers create cloud
resources through the controllers of this module.

## Local Charts

`charts/` holds four local charts: the Gateway API CRDs, the ProvisioningRequest CRD, the Gateway
objects and `gpu-node-ready`. They are Helm charts so that Terraform can plan objects of CRDs that
the same apply installs (`kubernetes_manifest` needs the CRD at plan time). The Helm provider
updates a release of a local chart only when the chart version changes: increase `version` in
`Chart.yaml` with each change of a template. A change of template comments (`{{/* */}}`) only
does not change the rendered objects and needs no new version.
