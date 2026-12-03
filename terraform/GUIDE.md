# Install Platforma With Terraform

Start here. This page tells what Platforma needs from the infrastructure, which Terraform roots
you apply and in which order, and which steps you do outside Terraform. The section
[Terms](#terms) explains the words that more than one module uses.

## What Platforma Needs

The Platforma backend runs in a Kubernetes cluster, in its own namespace. It sends the jobs of
the users through Kueue, a job queue controller, to node pools with a fixed quota. It keeps its
data in a bucket (the primary storage) and its working files on a shared file system (the
workspace). The users connect to it from the Desktop App, over gRPC with TLS, through an entry
point: a DNS name with a load balancer. The modules in this directory make these parts and
connect them.

## Roots and Paths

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
- A destroy goes from right to left: first the root `services`, then `cluster`, then `cloud`.
  The data stays: see [Destroy and Kept Data](#destroy-and-kept-data).

The example roots for each path:

| Path | Root `cloud` | Root `cluster` | Root `services` |
|---|---|---|---|
| AWS | [`aws/examples/cloud`](aws/examples/) | [`aws/examples/cluster`](aws/examples/) | [`cloud-agnostic/examples/services`](cloud-agnostic/examples/services/) |
| GCP | [`gcp/examples/cloud`](gcp/examples/) | [`gcp/examples/cluster`](gcp/examples/) | [`cloud-agnostic/examples/services`](cloud-agnostic/examples/services/) |
| Your own cluster | none: the cluster exists | [`cloud-agnostic/examples/services-cluster`](cloud-agnostic/examples/services-cluster/) | [`cloud-agnostic/examples/services`](cloud-agnostic/examples/services/) |

The modules:

| Module | Root | What it does |
|---|---|---|
| `aws/platforma-tf-cloud-base`, `gcp/platforma-tf-cloud-base` | `cloud` | The network, the Kubernetes cluster, the node pools, the storage, the cloud identities and the entry point |
| `aws/platforma-tf-cloud-cluster`, `gcp/platforma-tf-cloud-cluster` | `cluster` | The cloud parts in the cluster: storage drivers, StorageClasses, the Gateway and the cloud controllers. It writes `cluster_config` |
| `cloud-agnostic/platforma-tf-services-cluster` | `cluster` | The namespaces, Kueue, AppWrapper, the queues and their quotas. It writes `infrastructure` |
| `cloud-agnostic/platforma-tf-services` | `services` | The Platforma backend: one Helm release in one namespace |

## Steps

All paths use these 8 steps. The example READMEs of AWS and GCP use the same step titles, as
headings without a number, and they can add their own cloud-specific steps between them, so their
step numbers can differ. Each step below links to the section with the same title. A step that a
path does not need says "skip". The steps 1, 2, 4, 6 and 8 are outside Terraform.

### 1. Tools, Logins and Rights

Prepare the machine that runs Terraform, and log in to your cloud.

- All paths: Terraform 1.12 or later (or OpenTofu 1.12 or later) for the roots `cloud` and
  `cluster`, and Terraform 1.5 or later for the root `services`; `kubectl`, `openssl` and `htpasswd`
  (the package `apache2-utils` or `httpd-tools`); a checkout of the whole repository (see
  [Charts](#charts)).
- `kubectl`: use a version that is at most one minor version from the version of the cluster.
  Kubernetes supports this difference only. For example, `kubectl` 1.33 warns with a 1.35 or 1.37
  cluster.
- AWS: the `aws` CLI with credentials that have the rights of the administrator
  ([root `cloud`](aws/platforma-tf-cloud-base/README.md#rights-of-the-administrator),
  [root `cluster`](aws/platforma-tf-cloud-cluster/README.md#rights-of-the-administrator)).
  [Details](aws/examples/README.md#tools-logins-and-rights).
- GCP: `gcloud` with `gke-gcloud-auth-plugin`, the logins, and the rights of the administrator
  ([root `cloud`](gcp/platforma-tf-cloud-base/README.md#rights-of-the-administrator),
  [root `cluster`](gcp/platforma-tf-cloud-cluster/README.md#rights-of-the-administrator)).
  The roots call `gke-gcloud-auth-plugin` by its name, so it must be on `PATH`. Check it with
  `gke-gcloud-auth-plugin --version`: some `gcloud` installations install the plugin but do not
  put it on `PATH`.
  [Details](gcp/examples/README.md#tools-logins-and-rights).
- Own cluster: a kubeconfig with cluster admin rights, and the credential plugin of your cluster.

### 2. Certificate and DNS Zone

The Desktop App needs TLS, with a certificate that is valid for the host and that the computer of
the user trusts. Some certificates need a DNS zone before the root `cloud`.

- AWS: the module can make the DNS zone and an ACM certificate. ACM validates the certificate
  through DNS, so delegate a new zone from its parent zone before the full apply. After the
  delegation, the validation took about 30 seconds in a test. With an existing zone, skip.
  [Details](aws/examples/README.md#certificate-and-dns-zone).
- GCP: Certificate Manager can make the certificate in a public Cloud DNS zone
  (`tls.mode = managed`), or you give a pre-shared certificate (`tls.mode = existing`). With
  Certificate Manager, delegate the new zone from its parent zone before the apply of the root
  `cloud`. The reason: the apply makes the certificate, and Google
  checks the DNS authorization at once. If the zone is not delegated yet, this first check fails,
  and Google repeats it only later. In tests, the wait was 15 to 45 minutes. The apply does not
  wait for the certificate, and TLS on the entry point fails until the certificate is `ACTIVE`.
  [Details](gcp/examples/README.md#certificate-and-dns-zone).
- Own cluster: skip. Step 4 has your certificate.

### 3. Apply the Root cloud

The root `cloud` makes the network, the Kubernetes cluster, the storage and the entry point. It
writes `platforma-infrastructure.json` and `cluster-connection.json`.

- AWS: about 15 minutes (the EKS cluster takes about 8 minutes).
  [Details](aws/examples/README.md#apply-the-root-cloud).
- GCP: about 20 minutes (Filestore and the GKE node pools take the most time).
  [Details](gcp/examples/README.md#apply-the-root-cloud).
- Own cluster: skip.

### 4. Kubeconfig and DNS Records

Get access to the cluster for `kubectl` (step 6 and step 8 need it), and make the DNS records
that Terraform does not make. The root `cloud` prints the kubeconfig command. The command adds
the cluster to the kubeconfig file and makes it the current context of `kubectl`. To keep your
current context, give a separate kubeconfig file first, and use the same `KUBECONFIG` for the
later `kubectl` commands:

```sh
export KUBECONFIG="$HOME/.kube/platforma"   # optional: a separate file
eval "$(terraform output -raw kubeconfig_command)"
kubectl get nodes
```


- AWS: external-dns (in the root `cluster`) writes the records, so only the kubeconfig is
  necessary.
  [Details](aws/examples/README.md#kubeconfig-and-dns-records).
- GCP: the example makes no DNS records. Make an A record from the host to the address of the
  Gateway (the output `gateway_address`).
  [Details](gcp/examples/README.md#kubeconfig-and-dns-records).
- Own cluster: make the DNS records to your load balancer or Ingress controller, and the TLS
  Secret for the Ingress (`ingress.tls_secret`) or TLS on your Gateway.

### 5. Apply the Root cluster

The root `cluster` prepares the cluster for Platforma: `platforma-tf-cloud-cluster` (not for your
own cluster), then `platforma-tf-services-cluster`. It creates the namespace `platforma` and
writes `infrastructure.json`. Do not write `cluster-connection.json` again: the file of step 3
stays correct, because the output `cluster_connection` of the root `cluster` is the same object.
The apply took about 2 minutes in a test on AWS and on GCP.

- AWS: [Details](aws/examples/README.md#apply-the-root-cluster).
- GCP: [Details](gcp/examples/README.md#apply-the-root-cluster).
- Own cluster: the root
  [`cloud-agnostic/examples/services-cluster`](cloud-agnostic/examples/services-cluster/main.tf)
  reads your `cluster_config` and connection files, and writes `infrastructure.json` and
  `cluster-connection.json`.

### 6. Secrets

The backend reads three Secrets in its namespace: the Platforma license key, the master secret
(see [Terms](#terms)) and the users of the sign-in provider. The modules create no Secrets. The
commands for all paths, and where to get the license key, are in one place:
[`cloud-agnostic/examples/services/README.md`](cloud-agnostic/examples/services/README.md#secrets).

### 7. Apply the Root services

The root `services` installs the Platforma backend. It reads `infrastructure.json` and
`cluster-connection.json`. The apply took about 2 to 3 minutes in a test: the autoscaler adds the
backend node first. [Details](cloud-agnostic/examples/services/README.md).

### 8. Check

Check that the backend runs and that the Desktop App connects.

1. The backend pod is Running and Ready: `kubectl -n platforma get pods`.
2. Read the output `entry_points` of the root `services`: the host.
3. Download the Desktop App from https://platforma.bio/downloads. Connect to `<host>` (port 443),
   and sign in with a user of your sign-in provider.
4. When the Desktop App shows the projects of the user, the installation works.

Some warnings are normal for a few minutes after the apply of the root `services`. Wait before
you change anything. Examples from tests:

- AWS: the Gateway shows `Accepted=False` and the event `FailedBuildModel`. After about 2 minutes,
  the AWS Load Balancer Controller tries again, and the Gateway becomes `Programmed=True`.
- GCP: `FailedScheduling` and `SyncNetworkEndpointGroupFailed` events while the backend node
  starts.

The README of the root `services` also has checks without the Desktop App.

The example READMEs add the checks of their cloud: [AWS](aws/examples/README.md#check),
[GCP](gcp/examples/README.md#check).

## Changes After the First Install

A root can change a value of a hand-off file. Then the later roots can need an apply too. After a
change in one root:

1. Write its hand-off files again.
2. Run `terraform plan` in each later root, in the order of the roots.
3. Apply each root whose plan shows changes.

Example from a test on AWS: a new certificate in the root `cloud` changed
`gateway.tls.certificates` in `platforma-infrastructure.json`. The plan of the root `cluster` showed
one change (the Gateway gets the new certificate). The plan of the root `services` showed no
changes.

## Destroy and Kept Data

The guide of each cloud gives the commands of the destroy.

- Give `terraform destroy` the same `-var-file` and `-var` arguments as the apply. The destroy
  checks the input values too, and the default values do not pass the checks.
- The destroy of the root `cluster` can take up to approximately 30 minutes. After the destroy
  of the root `services`, the load balancer controller of the cloud deletes its cloud objects
  some minutes later. Until then, the namespace of Platforma stays in the state `Terminating`,
  and the destroy waits for it. If the destroy stops with
  `timeout while waiting for resource to be gone`, run the same destroy again.

The destroy does not delete the data of the installation. These things stay after the destroy,
and the cloud bills them while they exist:

| What stays | Why it stays | What it holds |
|---|---|---|
| Primary storage bucket | `platforma-tf-cloud-base` creates it with `prevent_destroy`. It also refuses a destroy while it has objects. | The data of the users and the backups of the database |
| Workspace file system | `platforma-tf-cloud-base` creates it with `prevent_destroy` (GCP: also deletion protection). | The working directories of the jobs |
| Database volume | The CSI driver creates it from the database StorageClass (reclaim policy `Retain`). The chart keeps its PersistentVolumeClaim when the release is removed. The cloud keeps the disk when the cluster is deleted. | The database of the backend |

The logs volume does not stay by default: its StorageClass has the reclaim policy `Delete`
(`disks.logs.reclaim_policy` of `platforma-tf-cloud-base`). With `Retain`, it stays like the
database volume.

> **Keep the bucket** when the owner of the installation wants to keep the data and to start the
> installation again later. A new installation uses the kept bucket again. A deleted bucket and
> its data cannot be restored.

### Remove the Kept Data From the State

`prevent_destroy` stops `terraform destroy` of the root `cloud` while the bucket and the workspace
file system are in its state. The tools of the installation remove them from the state
automatically before the destroy. The manual step is `terraform state rm` of these resources. The
README of `platforma-tf-cloud-base` gives the addresses:
[AWS](aws/platforma-tf-cloud-base/README.md#destroy-and-kept-data),
[GCP](gcp/platforma-tf-cloud-base/README.md#destroy-and-kept-data).

Write down the bucket name, the workspace file system (AWS: its ID; GCP: the address, the share and
the capacity of the Filestore instance) and the database volume (AWS: its ID; GCP: the disk name)
first.

### Use the Kept Data Again

Give the kept data to `platforma-tf-cloud-base` in the optional input `existing_storages`. The keys
are the same in all clouds: `bucket`, `workspace`, `database_volume`. A key that is set: the module
uses that resource and does not create it. A key that is not set: the module creates it (the
bucket, the file system), or the CSI driver creates it (the database volume).

For `database_volume`:

- The volume must be in the zone of the backend node pool.
- `namespaces` has one namespace: a volume binds to the claim of one instance.
- The claim size (`backend_service.volumes.database.size` of `platforma-tf-services`) must not be
  more than the size of the volume.

`platforma-tf-cloud-cluster` then makes a static PersistentVolume for the volume, with the zone of
the volume in its node affinity, and the backend claim binds to it.

### Delete All Data

When the data is not needed, delete these things by hand:

1. Destroy the root `services`.
2. Before the destroy of the root `cluster`, delete the volume claims. The cluster then still runs
   the storage drivers, and they delete the disks that they created:

   ```sh
   NS=<namespace of Platforma>
   SEL=app.kubernetes.io/name=platforma-backend,app.kubernetes.io/instance=platforma
   # A volume with the reclaim policy Retain keeps its disk. Change it to Delete first.
   for pv in $(kubectl get pvc -n "$NS" -l "$SEL" -o jsonpath='{.items[*].spec.volumeName}'); do
     kubectl patch pv "$pv" -p '{"spec":{"persistentVolumeReclaimPolicy":"Delete"}}'
   done
   kubectl delete pvc -n "$NS" -l "$SEL"
   ```

3. Destroy the root `cluster`.
4. Destroy the root `cloud` with the `terraform state rm` step.
5. Delete the bucket (with its objects), the workspace file system and a kept database volume by
   hand. The guide of each cloud gives the commands.

## Charts

The root `cluster` and the root `services` install two charts of this repository: `appwrapper`
and `platforma-backend`. Kueue comes from its own published repository
(`oci://registry.k8s.io/kueue/charts`).

Customers get the modules and the charts of a release from these sources:

| What | Source |
|---|---|
| The modules and the example roots | The public git repository [platforma-install](https://github.com/milaboratory/platforma-install), at the release tag |
| The charts | The OCI repository `oci://ghcr.io/milaboratory/platforma-install`, at the version that the module pins. Also in `helm/charts` of platforma-install, at the release tag |

A root uses a module of a release as a `git::` source:

```hcl
module "platforma" {
  source = "git::https://github.com/milaboratory/platforma-install.git//terraform/cloud-agnostic/platforma-tf-services?ref=<release tag>"
  # ...
}
```

In platforma-install, the modules are in `terraform/<cloud>/<module>` and the charts are in
`helm/charts/<chart>`.

The chart source of a module is `backend_service.chart_repository` (platforma-tf-services) or
`components.appwrapper.chart_repository` (platforma-tf-services-cluster):

- not set or `null`: the OCI repository `oci://ghcr.io/milaboratory/platforma-install`;
- an OCI or HTTP(S) repository: a mirror. It must hold the chart version that the module pins;
- a local directory that holds the chart directory, for example `helm/charts` of a checkout of
  platforma-install at the release tag. Use it for an install machine with no internet access.
  The `Chart.yaml` of the chart must have the pinned version, else the plan stops.

The example roots use the OCI repository.

## Terms

The words that more than one module uses. The README of each module explains its own words.

- **Administrator**: the person who installs Platforma and sets its values. (These READMEs do not
  use the word "operator" for this person, because in Kubernetes an operator is a controller.)
- **Module pair**: the two modules of one cloud, `platforma-tf-cloud-base` and
  `platforma-tf-cloud-cluster`, of the same release. The first one writes a hand-off, and the
  second one reads it. They agree on its shape through `cloud` and `cloud_infra_version`.
- **Root**: a Terraform configuration that you apply on its own, with its own state. An
  installation of Platforma has three roots. The root `cloud` makes the cloud resources and the
  Kubernetes cluster (`platforma-tf-cloud-base`). The root `cluster` runs
  `platforma-tf-cloud-cluster` and `platforma-tf-services-cluster`. The root `services` installs the
  Platforma backend. Each root writes JSON hand-off files, and the next root reads them.
- **Hand-off file**: a JSON file that one root writes with `terraform output -json <name>`. The
  next root reads it with `jsondecode(file(...))`. Thus no root reads the state of another root.
  The hand-off files hold no credentials. The hand-off objects are the outputs
  `platforma_infrastructure` and `cluster_connection` of the root `cloud`, and `infrastructure` of
  the root `cluster`.
- **Contract version**: a number in `cluster_config` and in `infrastructure`. Each version is one
  set of agreements between the infrastructure and the backend. The number tells which set the
  values follow. A release of a module accepts a fixed list of contract versions.
- **`cluster_config`**: the description of the cluster for `platforma-tf-services-cluster`: the
  namespaces, the node pools, the autoscaling settings and the cloud values.
  `platforma-tf-cloud-cluster` writes it, or you write it by hand for your own cluster.
- **`infrastructure`**: the output of `platforma-tf-services-cluster` and the input of
  `platforma-tf-services`: everything that the backend needs to know about the infrastructure.
- **Cloud values**: the part of `cluster_config` that depends on the cloud (storage, network,
  service accounts). `platforma-tf-services-cluster` does not read them. It gives them unchanged to
  `platforma-tf-services`.
- **Pinned version**: a fixed version that a module sets. An input cannot change it. A new version
  comes with a new release of the module.
- **Instance**: one installation of the Platforma backend. One instance is one Helm release in one
  namespace. A cluster can have more than one instance, each in its own namespace.
- **Chart, Helm release**: a Helm chart is a package of Kubernetes objects. A Helm release is one
  install of a chart in a namespace.
- **kubeconfig**: the file with the address of a Kubernetes cluster and the way to get a token.
  `kubectl` reads it (by default `~/.kube/config`).
- **CRD** (CustomResourceDefinition): adds a new kind of object to the Kubernetes API. Kueue,
  AppWrapper and the Gateway API add their kinds with CRDs.
- **Desktop App**: the program of Platforma that the users run on their computers. It connects to
  the backend.
- **Entry point**: a host name that the Desktop App connects to. Each entry point uses a Gateway or
  an Ingress.
- **Gateway, Gateway implementation**: a Gateway (Kubernetes Gateway API) receives traffic from
  outside the cluster. The chart adds routes to an existing Gateway. The Gateway implementation is
  the controller that runs the Gateway, for example the AWS Load Balancer Controller or the GKE
  Gateway controller.
- **GatewayClass, listener, route**: a GatewayClass selects the controller and the type of load
  balancer of a Gateway. A listener is one host and port of a Gateway. A route (HTTPRoute,
  GRPCRoute) sends the traffic of a listener to a Service.
- **IngressClass**: the name of the Ingress controller that serves an Ingress, for example `nginx`.
- **Primary storage**: the bucket (S3 or GCS) that holds the data of Platforma.
- **Workspace**: the shared file system (EFS, Filestore or NFS) that holds the working files of the
  backend and of the jobs.
- **Scratch volume**: a temporary block volume of a job pod. It goes away with the pod.
- **PersistentVolume, PersistentVolumeClaim**: a PersistentVolumeClaim is the request of a pod for
  a volume. A PersistentVolume is the volume. A static PersistentVolume points to storage that
  exists already, for example an NFS share or a kept disk.
- **StorageClass**: a Kubernetes object that tells a CSI driver what kind of volume to make for a
  PersistentVolumeClaim (for example the disk type, the IOPS and the reclaim policy).
- **CSI driver** (Container Storage Interface): the plugin that makes the volumes and attaches
  them to the nodes. Examples: the EBS and EFS drivers on AWS, the PD CSI driver on GCP.
- **Data library**: a read-only source of input data for the users of Platforma: a bucket (`s3` or
  `gcs`) or a PersistentVolumeClaim (`pvc`).
- **Cloud identity**: a cloud account (for example an AWS IAM role or a GCP service account) that
  a Kubernetes ServiceAccount can use. The infrastructure binds it to a ServiceAccount name. With a
  cloud identity, the backend needs no storage keys in a Secret.
- **Master secret**: a random key in a Secret of the namespace. The backend uses it to encrypt the
  secrets in its database and to sign the sessions of the users. A change of it makes all sessions
  and all encrypted data invalid. Make it one time, for example with `openssl rand -base64 32`.
- **Single-user mode**: a sign-in mode with one user. The user signs in with a token from a Secret.
  The other mode uses sign-in providers (for example htpasswd or LDAP).
- **Node pool**: the nodes of one purpose: `backend` (the backend pod), `ui` (UI tasks), `batch`
  (batch jobs) and `gpu` (GPU jobs). The cloud modules also have a `system` pool for the cluster
  controllers.
- **Job pool**: a node pool for jobs: `ui`, `batch` and `gpu`. Each job pool has its own quota.
- **Node group**: a group of nodes of the same size in one pool. An autoscaler adds and removes the
  nodes of a node group, up to `max_size`.
- **Taint, toleration**: a taint on a node keeps away all pods without the matching toleration.
  The cloud modules put a taint on the nodes of each pool, so only the pods of the pool run on
  them.
- **Cluster autoscaler**: a controller that adds nodes when pods cannot start, and removes empty
  nodes.
- **allocatable**: the CPU and the memory of a node that pods can use. It is the size of the node
  minus what the system of the node keeps for itself.
- **Quota**: the amount of CPU, memory and GPUs that Kueue lets the jobs of one job pool use at the
  same time. The quota of a queue for one resource is its nominal quota (`nominalQuota`).
- **Kueue**: a job queue controller for Kubernetes. It starts a job only when its queue has enough
  free quota for the job.
- **Admit, admission**: Kueue admits a job when it allows the job to start. Before the admission,
  the pods of the job wait. After the admission, Kubernetes starts them.
- **Workload**: the Kueue object for one job. Kueue makes one workload for each job or AppWrapper,
  and admits the workload as one unit.
- **ClusterQueue**: a Kueue queue for the whole cluster. It has a quota for each ResourceFlavor and
  each resource (CPU, memory, GPU).
- **LocalQueue**: a Kueue queue in a namespace. It sends its jobs to a ClusterQueue. The chart of
  the backend creates the LocalQueues.
- **ResourceFlavor**: a set of nodes, given by node labels and tolerations. Kueue puts the pods of
  a job on the nodes of the flavor that admitted the job.
- **WorkloadPriorityClass**: a priority of the jobs in a queue. Kueue admits a job with a higher
  priority first.
- **Cohort, borrow, lend**: a cohort is a group of ClusterQueues. When the quota of a queue is
  full, the queue can borrow the free quota of another queue in the same cohort. That other queue
  lends its quota.
- **AppWrapper**: a group of the Kubernetes objects of one job. Kueue admits the group as one
  workload.
- **ProvisioningRequest**: a request to the cluster autoscaler for all nodes of one job, before the
  job starts.
- **Provisioning class**: the way the autoscaler adds the nodes of a ProvisioningRequest. For
  example, `best-effort-atomic-scale-up.autoscaling.x-k8s.io` adds all nodes of a job at the same
  time, or none.
- **IRSA** (AWS, IAM Roles for Service Accounts): a pod gets an IAM role through its Kubernetes
  ServiceAccount. The annotation `eks.amazonaws.com/role-arn` on the ServiceAccount names the
  role, and the role trusts the OIDC provider of the cluster.
- **ALB** (AWS, Application Load Balancer): the load balancer of the Gateway on AWS. The AWS Load
  Balancer Controller creates it.
- **NEG** (GCP, network endpoint group): a list of pod addresses. The load balancer sends traffic
  to the pods directly through a NEG.
- **Finalizer**: a mark on a Kubernetes object. Kubernetes deletes the object only after the
  controller that set the mark has done its cleanup. For example, the Gateway on GKE is deleted
  only after the GKE Gateway controller has deleted its load balancer.
- **Certificate map** (GCP): a Certificate Manager object that tells the global external load
  balancer which certificate to use for each host. The Gateway names it in an annotation.
- **Pre-shared certificate** (GCP): a Compute Engine SSL certificate that you make before the
  apply. The module gives its name to the Gateway and does not read its key.
- **Proxy-only subnet** (GCP): a subnet for the proxies of a regional internal load balancer. A
  network can have only one active proxy-only subnet in each region.
- **Hyperdisk** (GCP): a type of block volume (`hyperdisk-balanced`). Its IOPS and throughput do
  not depend on its size. Only some machine series support it.
# test
