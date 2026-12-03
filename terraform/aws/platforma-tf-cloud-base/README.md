# platforma-tf-cloud-base (AWS)

This module creates the cloud resources of one Platforma installation on AWS: the network, the EKS
cluster and its node pools, the cloud identities, the primary storage bucket, the workspace file
system, TLS, DNS and the registry mirrors.

Start with [`../../GUIDE.md`](../../GUIDE.md) for the whole installation.

- It creates the cluster, but it configures nothing inside it. It uses no Kubernetes provider.
- It has no `provider` blocks. The root `cloud` gives the AWS provider with cloud admin rights.
- It gives three outputs. The root writes the first two to JSON files with
  `terraform output -json <name>`:
  - `platforma_infrastructure`: the root `cluster` reads the file and gives it to
    `platforma-tf-cloud-cluster` of AWS;
  - `cluster_connection`: the roots `cluster` and `services` configure their providers from it.
    No module reads it.
  - `dns_name_servers`: the name servers of the DNS zone, for the delegation of a created zone.

## Terms

The words that more than one module uses (root, module pair, hand-off file, node pool, job pool,
node group, allocatable, taint and toleration, Gateway, IRSA, ALB, primary storage, workspace, data
library, cloud identity, Desktop App, entry point) are in the [Terms of the
installation](../../GUIDE.md#terms). This list has the words of this module only.

- **EKS managed node group**: a group of EC2 instances of one instance type that EKS starts and
  joins to the cluster. EKS manages it with an Auto Scaling group.
- **Access entry**: the EKS list entry of one IAM principal that can use the cluster.
- **ACM** (AWS Certificate Manager): the AWS service that gives TLS certificates.
- **ECR pull-through cache**: a cache of an external image registry in ECR (Elastic Container
  Registry). At the first pull of an image, ECR copies it into the account.

## Usage

```hcl
provider "aws" { region = "eu-central-1" }

module "cloud_base" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/aws/platforma-tf-cloud-base?ref=<release tag>"

  name  = "platforma-prod"
  hosts = ["platforma.example.com"]
  dns   = { zone_id = "Z0123456789" }
  tls   = { mode = "managed" }
}

output "platforma_infrastructure" { value = module.cloud_base.platforma_infrastructure }
output "cluster_connection"       { value = module.cloud_base.cluster_connection }
```

A full example root: [`../examples/cloud`](../examples/cloud/).

## What It Creates

| File | Content |
|---|---|
| `locals.tf` | The version of the module pair, the AWS account, the tags of each component. |
| `network.tf` | The VPC, the subnets, the NAT gateways, the routes and the S3 gateway endpoint; or the lookup of an existing VPC. |
| `cluster.tf` | The EKS cluster, its IAM role and log group, the OIDC provider, the admin access entries. |
| `node-pools.tf` | The node label keys, the taints, the selectors and tolerations of the hand-off, the node IAM role, the launch templates, the managed node groups, the node-template tags of the cluster autoscaler. |
| `allocatable.tf` | Helper: the allocatable of one job on one node of each instance type. |
| `identity.tf` | The IRSA roles of the backend, the jobs and the controllers, their policies, the trust policies of the service roles. |
| `storage.tf` | The primary storage bucket and the workspace file system (EFS), or the kept ones of `existing_storages`; the read of a kept database volume. |
| `entry-point.tf` | The DNS zone, the TLS certificate, the security group of the Gateway load balancer. |
| `registry-mirrors.tf` | The ECR pull-through cache of quay.io. |
| `checks.tf` | Plan-time checks that need more than one input or a value of the cloud. |
| `outputs.tf` | The outputs `platforma_infrastructure` and `cluster_connection`. |
| `inputs.tf`, `inputs/` | The types, the default values and the checks of the object inputs; refuses unknown keys. |

## Inputs

Each object input is strict: an unknown key (a typo) at any depth stops the plan. `variables.tf`
declares the object inputs with the type `any`. Their types, default values and checks are in
`inputs/variables.tf`. If an input contains a value that is known only after apply, the check of
this input occurs at apply, before the module changes resources.

| Input | Purpose |
|---|---|
| `name` | Name of the EKS cluster and prefix of all resource names. |
| `tags` | Tags of all resources; also given to the controllers through the output. Do not use the keys `platforma-installation` and `platforma-component`: the module sets them. See "Tags and Billing". |
| `run_as` | User and group of the backend pod and of all job pods (default 1010:1010, not root). This input is the one source of the numbers: the workspace access points belong to them. |
| `iam_permissions_boundary_arn` | Permissions boundary of all IAM roles that the module creates. Default `null` (no boundary). |
| `namespaces` | Namespaces of the Platforma instances. The identities trust their ServiceAccounts. |
| `service_account_names` | ServiceAccount names of the backend and the jobs (`platforma-backend`, `platforma-jobs`). |
| `network` | A created VPC, or an existing VPC. See "Network". |
| `kubernetes` | `version` (default `1.35`, refused below 1.35), `api_allowed_cidrs` (required, no default: the networks that can reach the API endpoint; give your own networks, or `["0.0.0.0/0"]` to open the API to the whole internet), `admin_principal_arns` (more cluster admins), `log_types` and `log_retention_days` (control plane logs). |
| `node_pools` | `system`, `backend`, `ui`, `batch`, `gpu`. See "Node pools". |
| `allocatable_reserve` | CPU and memory that the module keeps back on each node for the DaemonSets (subtracted from the allocatable of a job). Default 0.7 CPU and 1 GiB. |
| `provisioning_request` | The ProvisioningRequest class of the CPU jobs (`cpu`) and of the GPU jobs (`gpu`). See "ProvisioningRequest Classes". |
| `job_nofile_limit` | Open files limit of all containers. Default 1048576. |
| `existing_storages` | Optional. Kept data of an earlier installation: `bucket` (name), `workspace.file_system_id` (EFS ID), `database_volume` (EBS volume ID). A key that is set: the module uses that resource and does not create it. See "Destroy and Kept Data". |
| `primary_storage` | `prefix`, `abort_incomplete_multipart_days` (default 7). |
| `workspace` | `throughput_mode`, `base_path` (the directory of the access points, default `/platforma`). |
| `disks` | The EBS volumes of the StorageClasses: IOPS and throughput (`throughput_mibps`) of `database` and `logs`, reclaim policy of `logs` (`Delete` or `Retain`, default `Delete`), and of `scratch` the volume type (gp3, io1, io2), IOPS, throughput, maximum size and encryption (on by default). |
| `data_libraries` | Buckets that the backend can read: `[{ bucket, prefix }]`. See "Data Libraries". |
| `jobs_policy_arns` | IAM policies of the jobs identity. Default none. |
| `hosts` | The hosts of Platforma. `*` matches exactly one label. The Gateway gets one listener for each host. With `dns`, each host must be in the zone. |
| `dns` | `zone_id` (existing zone) or `create_zone_name`. Optional. external-dns writes the records of all hosts in this zone. |
| `tls` | `mode` (`managed`, `existing` or `none`, default `managed`) and `certificates`. See "TLS". |
| `gateway` | `allowed_cidrs` (networks of the users), `scheme` (`external` or `internal`, default `external`), `idle_timeout_seconds` (ALB idle timeout, default 3600, 300 to 4000). |
| `registries` | The registries of the backend: `default_docker_registry`, `trusted_docker_registries`, `assets_registry_url`. See "Registries and Registry Mirrors". |
| `registry_mirrors` | `software` and `backend`, each `{ enabled, upstream }`: ECR pull-through caches of the job images and of the backend image. Both on by default. See "Registries and Registry Mirrors". |

### Network

- `network.existing_vpc = null` (default): the module creates the VPC. You set the VPC CIDR, the
  number of zones and one NAT gateway or one in each zone.
- `network.existing_vpc`: the module uses your VPC. It creates no VPC, subnets, routes, NAT
  gateways or S3 endpoint.
  - Give one private subnet in each zone, in 2 or more zones.
  - For an external Gateway (`gateway.scheme = external`), give one public subnet in each of these
    zones.
  - With `gateway.scheme = internal`, public subnets are optional. The load balancer is then in the
    private subnets. The users reach it through a VPN or another private connection.

### Node Pools

- Each pool has instance types, sizes, and for the job pools `allocatable` and `quota`.
- Each job pool needs node groups of 2 or more instance types. Then a small job does not start a
  large node.
- Each job node group uses all private subnets (all zones of the VPC).
- Each GPU node group has `gpu = { type, gpus_per_node, gpu_memory_gib }`. `type` is not used on
  AWS (the instance type sets the GPU): it is there for the same shape as GCP, and can be `null`.
- The backend node group is in one zone: the zone of the database volume
  (`node_pools.backend.zone`, default the first zone).
- The backend node must give the backend pod at least 7 CPU and 24 GiB allocatable. The plan stops
  for a smaller instance type. The default `m7i.2xlarge` (8 vCPU, 32 GiB) gives 7.2 CPU and 27 GiB.
- The allocatable of the backend node goes on to `cluster_config.cloud_values.backend.allocatable`.
  `platforma-tf-services` gives the backend pod this value when the administrator sets no
  resources. Thus a larger backend instance type gives the backend more resources.
- `allocatable = null`: the module calculates it from the instance type (`allocatable.tf`).

### ProvisioningRequest Classes

A ProvisioningRequest asks the cluster autoscaler for all nodes of one job before the job starts.

- Not set: `cpu` and `gpu` both use `best-effort-atomic-scale-up.autoscaling.x-k8s.io`.
- When the object is set, a key that is not set is off (`null`). Kueue then admits these jobs by
  quota only.
- The other allowed class is `check-capacity.autoscaling.x-k8s.io`.
- Without a GPU node group, the output gives `gpu = null`.
- `platforma-tf-cloud-cluster` installs the ProvisioningRequest CRD and turns on the
  ProvisioningRequests in the autoscaler. With `components.cluster_autoscaler.install = false`
  there, both classes are off.

### Registries and Registry Mirrors

- `platforma-tf-cloud-cluster` copies `registries` to `cluster_config.cloud_values.registries`.
- Both caches are on by default: `software` (the job images, `milaboratories/pl-containers`) and
  `backend` (the backend image, `milaboratories/platforma`). The default upstream of both is
  `https://quay.io`. ECR supports only `https://quay.io`, `https://public.ecr.aws` and
  `https://registry.k8s.io` as upstreams without credentials. `enabled = false` turns a cache off:
  the module then makes no cache. The jobs pull their software images from
  `registries.default_docker_registry`, or from `containers.pl-open.science` when it is empty. The
  backend image comes from `backend_service.backend.image.repository` of the root services.
- With the software cache on and an empty `registries.default_docker_registry`, the module sets it
  to the path of the cache. The jobs then pull their software images through the cache. A value
  that you set always wins.
- The output `registries.backend_image_repository` is the path of the backend cache. Set
  `backend_service.backend.image.repository` of the root services to it.
- The nodes pull from the cache with the rights of the node role.

### TLS

- `mode = "managed"` (default): one ACM certificate for all hosts. The first host is the domain
  name, the others are subject alternative names. The module validates it in the DNS zone, so it
  needs `hosts` and `dns`.
- `mode = "existing"`: `certificates` are ARNs of existing ACM certificates. The first one is the
  default certificate. The ALB selects one of the others by the host (SNI). Give at least one. You
  make sure that they cover all hosts.
- `mode = "none"`: the Gateway listeners are plain HTTP. Use this for tests only.

### Data Libraries

Each library is a bucket, and optionally a prefix in it. With a prefix, the backend can list and
read only the keys that start with the prefix: the list rule has the condition `s3:prefix`, and
the read rule covers only `<bucket>/<prefix>*`. Without a prefix, it can read the whole bucket.
The same input shape works for the GCP module.

```hcl
data_libraries = [
  { bucket = "my-library-bucket", prefix = "projects/demo/" },
]
```

A bucket in another AWS account must also allow the access in its bucket policy.

## Outputs

### `platforma_infrastructure`

| Key | Content |
|---|---|
| `cloud`, `cloud_infra_version` | `"aws"`, `1`. `platforma-tf-cloud-cluster` refuses other values. |
| `region`, `account_id`, `name`, `tags`, `namespaces` | The installation. |
| `run_as` | User and group of the pods. `platforma-tf-cloud-cluster` gives them in `cluster_config.cloud_values.run_as`. |
| `cluster` | Name, endpoint, certificate authority (public data), version, OIDC provider ARN. |
| `network` | VPC, subnets, the security group of the cluster. |
| `gateway` | The entry point: `scheme` (`external` or `internal`, from the input), `hosts`, `security_group_id` and `idle_timeout_seconds` of the Gateway load balancer, `tls = { mode, certificates }` (the ACM certificate ARNs: the first one is the default certificate, the ALB selects one of the others by SNI; empty with `tls.mode = none`), `dns = { zone_id, zone_name }` (`zone_id = null` without DNS). |
| `node_pools` | For each pool: `node_selector`, `tolerations`, `node_groups` (with `allocatable`, also for the backend; a job node group also has `gpu = { type, gpus_per_node, gpu_memory_gib }`, `null` outside the GPU pool), `quota`. |
| `identity` | `backend`, `jobs` and `controllers` (AWS only): each `{ service_account, annotations }`. `annotations` has the IRSA annotation `eks.amazonaws.com/role-arn`. A controller also has `namespace`. |
| `autoscaling.provisioning_request` | The ProvisioningRequest class of the CPU jobs and of the GPU jobs (`gpu = null` without a GPU pool). |
| `storage` | All storage. `disks`: the input `disks`; `scratch` also has `min_size`: IOPS / (IOPS per GiB of the type). `workspace`: EFS file system ID, `base_path` of the access points. `database_volume`: a kept database volume, or `null`. `primary.s3`: bucket, region, prefix. |
| `registries` | The registries of the backend. See "Registries and Registry Mirrors". |

### `dns_name_servers`

The name servers of the DNS zone of the hosts (`null` without DNS). A created zone
(`dns.create_zone_name`) works only after its parent zone delegates it to these name servers. The
certificate validation (`tls.mode = managed`) waits for the delegation. See
[Delegate the Created DNS Zone](../examples/README.md#delegate-the-created-dns-zone). The output
gets a value only from a full apply: after an apply with `-target`, read the name servers from the
state (`terraform state show 'module.cloud_base.aws_route53_zone.this[0]'`).

### `cluster_connection`

`{ endpoint, ca_certificate, cluster_name, region }`: the address of the Kubernetes API (with
`https://`), the CA certificate (PEM, base64), and the name and the region of the cluster for
`aws eks get-token`. No token. The root `cluster` gives it unchanged to the root `services`.

## Resources

| Resource | What it does and why | File |
|---|---|---|
| `aws_vpc.this`, `aws_subnet.*`, `aws_nat_gateway.this`, `aws_route*`, `aws_vpc_endpoint.s3` | The created VPC. The NAT gateways give outbound access (registries, license server). The S3 endpoint keeps the S3 traffic out of NAT. | `network.tf` |
| `aws_eks_cluster.this` | The cluster. `kubernetes.version` is 1.35 or later. | `cluster.tf` |
| `aws_iam_openid_connect_provider.this` | The OIDC provider of IRSA. | `cluster.tf` |
| `aws_eks_access_entry.admin`, `aws_eks_access_policy_association.admin` | More cluster admins (`kubernetes.admin_principal_arns`). | `cluster.tf` |
| `aws_eks_node_group.this` | The node pools. Labels and taints `platforma.bio/pool=<pool>:NoSchedule`; on job pools also the label `platforma.bio/node-group=<node group name>`. AL2023 x86_64 images, on-demand capacity only (no spot reclaim stops a job), one node at a time in an update. No `version`: EKS does not upgrade the nodes on its own. | `node-pools.tf` |
| `aws_launch_template.node` | The boot disk, the open files limit of the containers (nodeadm), the IMDS hop limit 1 (a pod cannot get the node role). | `node-pools.tf` |
| `aws_autoscaling_group_tag.node_template` | The node-template tags: the cluster autoscaler knows the labels, the taints and the GPUs of a node group with no nodes, so it can scale the group from zero. | `node-pools.tf` |
| GPU node groups | `AL2023_x86_64_NVIDIA` image, label `platforma.bio/gpu-memory-gib`, the startup taint `nvidia.com/gpu-not-ready`. | `node-pools.tf` |
| `data.aws_ec2_instance_type.node` | The vCPUs, the memory and the network limits of each instance type of the backend and job node groups, for the allocatable of one pod. | `allocatable.tf` |
| `aws_iam_role.irsa` | The roles of the backend, the jobs and the controllers. The jobs get no storage rights. | `identity.tf` |
| `aws_iam_role_policy.backend` | Read and write on the primary storage bucket, read on the data libraries. | `identity.tf` |
| `aws_iam_policy.load_balancer_controller`, `aws_iam_role_policy.cluster_autoscaler`, `aws_iam_role_policy*.e*s_csi*`, `aws_iam_role_policy.external_dns` | The rights of the controllers. | `identity.tf` |
| `aws_s3_bucket.primary` (+ ownership, public access block, encryption, TLS-only policy, lifecycle rule) | The primary storage, when `existing_storages.bucket` is not set. `prevent_destroy`, `force_destroy = false`. The bucket policy has no network condition: signed links of the Desktop App work from any network. | `storage.tf` |
| `aws_efs_file_system.workspace`, `aws_efs_mount_target.workspace`, `aws_security_group.efs` | The workspace file system (`prevent_destroy`; only when `existing_storages.workspace` is not set), and the mount targets of the created or kept file system. | `storage.tf` |
| `data.aws_ebs_volume.database` | Reads a kept database volume (`existing_storages.database_volume`): its zone must be the zone of the backend node group. The output gives its ID, zone and size to `platforma-tf-cloud-cluster`. | `storage.tf` |
| `aws_route53_zone.this` | A created DNS zone (`dns.create_zone_name`). | `entry-point.tf` |
| `aws_acm_certificate.this` + validation | A created TLS certificate (`tls.mode = managed`). | `entry-point.tf` |
| `aws_security_group.gateway`, `aws_vpc_security_group_*_rule` | HTTPS (or HTTP without TLS) from the users; the ports 6345 (gRPC) and 9090 (HTTP health) from the load balancer to the nodes. | `entry-point.tf` |
| `aws_ecr_pull_through_cache_rule.mirror`, `aws_ecr_repository_creation_template.mirror` | The image caches: the software images of the jobs and the backend image. | `registry-mirrors.tf` |
| `terraform_data.checks` | Plan-time checks, for example: the backend node gives the backend pod at least 7 CPU and 24 GiB allocatable. | `checks.tf` |

The node clocks need no resource: the AL2023 images run chrony with the Amazon Time Sync Service.

The permissions boundary (`iam_permissions_boundary_arn`) applies to `aws_iam_role.cluster`,
`aws_iam_role.node`, `aws_iam_role.irsa` and `aws_iam_role.ecr_template`.

## Tags and Billing

Each cloud resource of the installation gets two tags. The module sets them on its own resources.
`platforma-tf-cloud-cluster` gives them to the controllers, and the controllers set them on the
resources that they create (volumes, access points, the load balancer).

| Key | Value |
|---|---|
| `platforma-installation` | The input `name`: the installation that owns the resource. |
| `platforma-component` | What the resource is for. See the next table. |
| `platforma-node-pool` | Only on the resources of the nodes, instead of `platforma-component`: the pool (`system`, `backend`, `ui`, `batch`, `gpu`). It is on the node groups and their launch templates, and on the instances, the boot disks and the network interfaces of the nodes. GKE copies the labels of a node pool to the attached disks, so the GCP module uses a separate key; this module uses the same key. |

| `platforma-component` | Resources |
|---|---|
| `network` | The VPC, the subnets, the internet gateway, the Elastic IP addresses and the NAT gateways, the route tables, the S3 gateway endpoint. |
| `cluster` | The EKS cluster, the control plane log group, the OIDC provider, the access entries. |
| `primary-storage` | The primary storage bucket. |
| `workspace` | The EFS file system, its security group and its rules; the EFS access points (`platforma-tf-cloud-cluster`). |
| `database`, `logs`, `scratch` | The EBS volumes of the StorageClass of the same name (`platforma-tf-cloud-cluster`). |
| `entry-point` | The DNS zone, the TLS certificate, the security group of the Gateway load balancer and its rules; the load balancer and its target groups (`platforma-tf-cloud-cluster`). |
| `registry-mirrors` | The ECR repositories that the pull-through cache creates. |
| `identity` | The IAM roles and policies. They cost nothing, but the tag shows them in the resource lists. |

The tags of the input `tags` are also on each resource. The keys of the module always win.
Some resources cannot have tags, for example the EFS mount targets and the routes. Some resources
get their names from AWS, and they have no tags of the module: see "Names That Do Not Start With
`name`".

To find all resources of an installation, search for the tag `platforma-installation=<name>` in
Resource Groups & Tag Editor (or with `aws resourcegroupstaggingapi get-resources`).

To split the bill by installation and by component:

1. Activate the tag keys `platforma-installation` and `platforma-component` as user-defined cost
   allocation tags: Billing and Cost Management console, page "Cost allocation tags". Only the
   management account of an organization (or a standalone account) has this page. A tag key shows
   on the page up to 24 hours after AWS first sees it on a resource. The activation can take 24
   more hours. Cost Explorer and the Cost and Usage Reports then group and filter the costs by
   these keys.
2. Optional: turn on the split cost allocation data for Amazon EKS (Billing and Cost Management
   console, page "Cost Management preferences"; management account or standalone account only).
   It splits the cost of each node between the pods on the node, by their CPU and memory requests,
   and adds the tags `aws:eks:cluster-name`, `aws:eks:namespace` and `aws:eks:workload-name`. These
   data are only in the Cost and Usage Reports (CUR or CUR 2.0) with the option "Split cost
   allocation data", not in Cost Explorer.

## Rights of the Administrator

The administrator applies and destroys the root `cloud`. The credentials need these IAM actions. You
can limit the resource ARNs to the names of the installation: `role/<name>-*`, `policy/<name>-*`
and the bucket `<name>-primary-<account ID>`.

Always:

| Service | Actions |
|---|---|
| EC2 and VPC | Create, describe, change and delete: the VPC, the subnets, the internet gateway, the Elastic IP addresses, the NAT gateways, the route tables and routes, the S3 gateway endpoint, the security groups and their rules, the launch templates. `ec2:RunInstances` and `ec2:CreateTags` (node groups with a launch template). The network interfaces of the EFS mount targets. `ec2:DescribeAvailabilityZones`, `ec2:DescribeInstanceTypes`, `ec2:DescribePrefixLists`. |
| IAM | Create, read, tag and delete roles, role policies and policies. Attach and detach policies. The OIDC provider. `iam:PassRole` on the cluster role, the node role and the ECR template role. `iam:CreateServiceLinkedRole` for EKS, EKS node groups, Auto Scaling and EFS. `iam:GetRole` on the role `AWSServiceRoleForAmazonEKSNodegroup`. |
| EKS | The cluster, the access entries and their policy associations, the node groups, the tags. |
| Auto Scaling | `autoscaling:CreateOrUpdateTags`, `autoscaling:DeleteTags`, `autoscaling:DescribeTags`, `autoscaling:DescribeAutoScalingGroups`. |
| S3 | Create, read, configure and delete the primary bucket: tags, policy, ownership controls, public access block, encryption, lifecycle. |
| EFS | The file system, the mount targets and their security groups, the tags. `elasticfilesystem:DescribeLifecycleConfiguration`. `kms:DescribeKey` and `kms:ListAliases` for the AWS managed key of the encryption. |
| EC2 | `ec2:DescribeVolumes`: read a kept database volume. |

Calls that AWS can refuse:

| Service | Actions |
|---|---|
| EC2 and VPC | `ec2:DescribeNetworkAcls` |
| S3 | `s3:TagResource`, `s3:ListTagsForResource` |

The AWS provider calls these actions, but the apply continues when AWS refuses them. Give them: a
refusal writes an error to CloudTrail on each apply, and a new version of the provider can make a
refusal fatal.

KMS: the module encrypts EFS and EBS with the AWS managed keys. S3 and ECR use AES256, with no KMS
key. The key policy of an AWS managed key lets the service create its grants, so the
administrator needs no `kms:CreateGrant`. With a customer managed key, the administrator also
needs `kms:CreateGrant` on that key, and the key policy must allow the administrator and the
service.

Only with an option:

| Option | Actions |
|---|---|
| Control plane logs (`kubernetes.log_types`) | CloudWatch Logs: the log group, its retention, its tags. |
| Existing VPC (`network.existing_vpc`) | `ec2:DescribeVpcs`, `ec2:DescribeSubnets`. |
| DNS zone (`dns`) | Route 53: the hosted zone, the record sets, the changes, the tags. |
| Existing DNS zone (`dns.zone_id`) | `route53:GetHostedZone`, `route53:ListHostedZones`. |
| Certificate of the module (`tls.mode = managed`) | ACM: request, describe, tag and delete the certificate. |
| Registry mirrors (`registry_mirrors.software` or `registry_mirrors.backend`, on by default) | ECR: the pull-through cache rules and the repository creation templates; `iam:PassRole` on the template role. To delete the cached repositories by hand: `ecr:DescribeRepositories`, `ecr:DeleteRepository`. |

The right to create roles and to attach policies can give more rights than these lists. A
permissions boundary (`iam_permissions_boundary_arn`) on the roles that the module creates limits
it.

## Destroy and Kept Data

The primary storage bucket, the workspace file system and the database volume stay when the
infrastructure is destroyed:

- The bucket and the file system that the module creates have
  `lifecycle { prevent_destroy = true }`: a plan that deletes them stops with an error. The bucket
  also has `force_destroy = false`: a destroy of a bucket with objects fails.
- The database volume is an EBS volume that the CSI driver creates from the StorageClass
  `platforma-database` (reclaim policy `Retain`). It stays after the destroy of the cluster.

Thus `terraform destroy` of the root `cloud` stops until the kept resources are out of the state.
The tools of the installation remove them automatically. The manual step is the same:

```sh
terraform state rm \
  'module.cloud_base.aws_s3_bucket.primary[0]' \
  'module.cloud_base.aws_s3_bucket_ownership_controls.primary[0]' \
  'module.cloud_base.aws_s3_bucket_public_access_block.primary[0]' \
  'module.cloud_base.aws_s3_bucket_server_side_encryption_configuration.primary[0]' \
  'module.cloud_base.aws_s3_bucket_lifecycle_configuration.primary[0]' \
  'module.cloud_base.aws_s3_bucket_policy.primary[0]' \
  'module.cloud_base.aws_efs_file_system.workspace[0]'
terraform destroy -var-file=<the .tfvars file of the apply>
```

This is the one list of these addresses: when you add a resource of the bucket or of the file
system to `storage.tf`, add it here. Write down the bucket name, the file system ID and the ID of
the database volume first.

A new installation uses the kept data again with `existing_storages`:

```hcl
existing_storages = {
  bucket          = "<bucket name>"
  workspace       = { file_system_id = "fs-..." }
  database_volume = "vol-..."
}
```

- `bucket`, `workspace`: the module does not create them. It makes the mount targets of the kept
  file system and gives the backend identity rights on the kept bucket.
- `database_volume`: the volume must be in the zone of the backend node group, and `namespaces`
  must have one namespace (a volume binds to one claim). The output `platforma_infrastructure`
  gives its ID, zone and size in `storage.database_volume`. `platforma-tf-cloud-cluster` makes a
  static PersistentVolume for it, with the zone in its node affinity. The claim size
  (`backend_service.volumes.database.size` of `platforma-tf-services`) must not be more than the
  size of the volume.

## Names That Do Not Start With `name`

AWS gives these names, and the module cannot change them: the Auto Scaling groups of the managed
node groups (`eks-<node group>-<id>`), the cluster security group
(`eks-cluster-sg-<name>-<id>`), and the control plane log group (`/aws/eks/<name>/cluster`, only
when `kubernetes.log_types` is set).
