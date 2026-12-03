# Test Roots of the GCP Module Pair

The two cloud roots of this directory (`cloud` and `cluster`), and the root `services` of
`../../cloud-agnostic/examples/services`. Each root has a local backend. The roots connect through
JSON hand-off files in `handoff/`. The state files, plans, kubeconfigs, hand-off files and your
value files stay out of git (`../.gitignore`).

The module pair is `platforma-tf-cloud-base` and `platforma-tf-cloud-cluster` of the same cloud
and the same release. The overall steps and the shared terms of all modules are in
[`../../GUIDE.md`](../../GUIDE.md).

The steps, in this order:

1. [Tools, Logins and Rights](#tools-logins-and-rights)
2. [Certificate and DNS Zone](#certificate-and-dns-zone)
3. [Apply the Root cloud](#apply-the-root-cloud)
4. [Kubeconfig and DNS Records](#kubeconfig-and-dns-records)
5. [Apply the Root cluster](#apply-the-root-cluster)
6. [Secrets](#secrets)
7. [Apply the Root services](#apply-the-root-services)
8. [Check](#check)

To change an installation after the first install (which roots to apply again, and in which
order), see [Changes After the First Install](../../GUIDE.md#changes-after-the-first-install).

## Steps

### Tools, Logins and Rights

Tools on the machine that runs Terraform:

- a checkout of the repository. The example roots install the charts from the OCI repository
  `oci://ghcr.io/milaboratory/platforma-install`; `helm/charts` of the checkout holds the same
  charts for an install without access to it;
- Terraform 1.12 or later (or OpenTofu 1.12 or later) for the roots `cloud` and
  `cluster`, and Terraform 1.5 or later for the root `services`;
- `gcloud`, `gke-gcloud-auth-plugin` and `kubectl`:
  `gcloud components install gke-gcloud-auth-plugin kubectl`. Use a `kubectl` within one minor
  version of the cluster (for a 1.37 cluster: 1.36 to 1.38). A new cluster gets the latest
  version of its release channel: see the output `kubernetes_version` of the root `cloud`, or
  run `kubectl version` after step 4;
- `openssl` and `htpasswd` (package `apache2-utils` on Debian and Ubuntu, `httpd-tools` on RHEL),
  for step 6.

The roots `cluster` and `services` and `kubectl` run `gke-gcloud-auth-plugin` by its name, so it
must be on `PATH`. Check it:

```sh
gke-gcloud-auth-plugin --version
# When the command is not found: add the bin directory of the gcloud installation to PATH.
export PATH="$(gcloud info --format='value(installation.sdk_root)')/bin:$PATH"
# With gcloud from Homebrew, this directory is "$(brew --prefix)/share/google-cloud-sdk/bin".
```

Add the `export` line to your shell profile, so that each new shell has it.

Two logins are necessary. They use the same Google account, but they keep two different sets of
credentials:

```sh
gcloud auth login                         # 1. the gcloud CLI
gcloud auth application-default login     # 2. Terraform (the google provider)
gcloud config set project <project>
```

1. `gcloud auth login` gives the credentials of the gcloud CLI. The gcloud commands of the steps
   use them (`gcloud compute ssl-certificates`, `gcloud container clusters get-credentials`,
   `gcloud dns`), and the destroy-time cleanup script of `platforma-tf-cloud-cluster` too.
   `gke-gcloud-auth-plugin` also uses them: it gives the Kubernetes token to `kubectl` and to the
   kubernetes, helm and kubectl providers of the roots `cluster` and `services`.
2. `gcloud auth application-default login` gives the application default credentials. The google
   provider of the root `cloud` uses them.

The project needs a billing account and some APIs, and the Google account needs some roles. The
lists are in "Rights of the Administrator" of the two module READMEs:
[`../platforma-tf-cloud-base/README.md`](../platforma-tf-cloud-base/README.md#rights-of-the-administrator)
(root `cloud`: billing, APIs, roles) and
[`../platforma-tf-cloud-cluster/README.md`](../platforma-tf-cloud-cluster/README.md#rights-of-the-administrator)
(root `cluster`). The root `services` needs `roles/container.clusterViewer` to reach the cluster,
and a Kubernetes RoleBinding to the ClusterRole `admin` in the namespace of the instance.

### Certificate and DNS Zone

The Desktop App needs TLS with a certificate that the computer of the user trusts. Select one of
two ways.

**a. Existing (pre-shared) certificate** (the way of `example.tfvars`: `tls.mode = "existing"`).
You make a global Compute Engine SSL certificate before the apply. You need a certificate and its
private key as PEM files, from a certificate authority (CA). With Let's Encrypt (a free CA) and `certbot`, the
DNS challenge works before the load balancer exists:

```sh
sudo certbot certonly --manual --preferred-challenges dns -d platforma.example.com
# certbot shows a TXT record. Make it in the DNS zone of the host, then press Enter.
sudo cp /etc/letsencrypt/live/platforma.example.com/fullchain.pem cert.pem
sudo cp /etc/letsencrypt/live/platforma.example.com/privkey.pem key.pem
sudo chown "$USER" cert.pem key.pem

gcloud compute ssl-certificates create platforma-example-cert --global \
  --certificate=cert.pem --private-key=key.pem
rm key.pem
```

Set the name of the certificate in `tls.certificates`. A Let's Encrypt certificate is
valid for 90 days. Before it ends, get a new one, create it with a new name, set the new name in
`tls.certificates`, and apply the roots `cloud` and `cluster` again.

**b. Google-managed certificate** (`tls.mode = "managed"`, the default of the module). The module makes the
certificate, and Google renews it. It needs a public Cloud DNS zone for the host. The module then
also makes the A records of step 4. Make the zone and delegate it from the parent zone (here
`example.com`). With an existing public Cloud DNS zone of the host, skip the commands:

```sh
gcloud dns managed-zones create platforma-zone --dns-name="platforma.example.com." \
  --visibility=public --description="Platforma"
gcloud dns managed-zones describe platforma-zone --format="value(nameServers)"
# In the parent zone example.com: an NS record for platforma.example.com with these name
# servers. When the parent zone is in Cloud DNS too:
gcloud dns record-sets create platforma.example.com. --zone=<parent zone> --type=NS \
  --ttl=300 --rrdatas="<name server 1>,<name server 2>,<name server 3>,<name server 4>"
```

Make the delegation before the apply of step 3. The apply makes the certificate, and Google
starts to check its DNS record at once. Without the delegation, the first check fails, and Google
tries again only after some time. Check that public DNS shows the delegation:

```sh
dig +short NS platforma.example.com @8.8.8.8   # the 4 name servers of the zone
```

Then set in your value file (the host `platforma.example.com` is in the zone):

```hcl
tls = { mode = "managed" }
dns = { managed_zone = "platforma-zone" }
```

The apply of step 3 does not wait for the certificate. Google issues it some minutes after the
apply: in a test, 15 to 45 minutes. Until the certificate is `ACTIVE`, the entry point fails with
a TLS error. Check the state after step 3, in `cloud`:

```sh
eval "$(terraform output -raw certificate_state_command)"
# ACTIVE: the certificate is ready. PROVISIONING: wait.
```

Read the full state with `--format=yaml` in place of the `--format` of the command. When the
delegation came after the apply, the state can show `PROVISIONING` with an authorization state
`FAILED`, the issue `CNAME_MISMATCH` or `AUTHORIZATION_ISSUE`, and an `attemptTime` from the time
of the apply. This is normal: it is the old check. Google checks again on its own. In a test, the
certificate was `ACTIVE` about 17 minutes after the delegation was in public DNS.

While you wait:

- do check public DNS with `dig` (the NS record of the zone, and the CNAME record
  `_acme-challenge.<host>` that the module made);
- do not apply the root `cloud` again, do not delete the certificate, and do not change the DNS
  records that the module made: Google then starts again;
- you can continue with the steps 4 to 7. Only the check through the entry point (step 8) needs
  the certificate.

### Apply the Root cloud

The root `cloud` needs the rights of the cloud admin (step 1). The apply takes about 20 minutes:
the Filestore instance and the GKE node pools are the slow parts. `example.tfvars` is a template:
copy it, and set `project_id`, `name`, `hosts` and the certificate name. See
[The Example Values](#the-example-values).

```sh
cd cloud
cp example.tfvars experiment.tfvars
terraform init
terraform apply -var-file=experiment.tfvars
terraform output -json platforma_infrastructure > ../handoff/platforma-infrastructure.json
terraform output -json cluster_connection > ../handoff/cluster-connection.json
```

### Kubeconfig and DNS Records

The kubeconfig gives `kubectl` access to the cluster. The roots do not need it; the steps 6 and 8
do. The command (`gcloud container clusters get-credentials`) writes an entry into the kubeconfig
file (`~/.kube/config`, or the file in `KUBECONFIG`), and makes it the current context. Thus
later `kubectl` commands go to this cluster. To keep your other kubeconfig unchanged, use a
separate file in this shell. Run it in `cloud`:

```sh
export KUBECONFIG="$HOME/.kube/platforma"   # optional: a separate kubeconfig file
eval "$(terraform output -raw kubeconfig_command)"
kubectl get nodes
```

The A record: `example.tfvars` makes no DNS records. Point an A record of the host to the static
address of the Gateway, in your DNS service. With the way b of step 2, the module makes the A
records: skip this part.

```sh
terraform output -raw gateway_address
# With Cloud DNS, for example:
gcloud dns record-sets create platforma.example.com. --zone=<zone> --type=A --ttl=300 \
  --rrdatas="$(terraform output -raw gateway_address)"
```

### Apply the Root cluster

The root `cluster` applies `platforma-tf-cloud-cluster`, then
`../../cloud-agnostic/platforma-tf-services-cluster`. It makes the namespace `platforma`. It
needs the rights of the cluster admin (step 1). The apply takes about 2 minutes. It writes only
`infrastructure.json`: the file
`cluster-connection.json` of step 3 stays correct, because the root `cluster` gives the same
object unchanged.

```sh
cd ../cluster
terraform init
terraform apply
terraform output -json infrastructure > ../handoff/infrastructure.json
```

### Secrets

The backend reads three Secrets in the namespace `platforma`. The commands, and where to get the
license key, are in
[`../../cloud-agnostic/examples/services/README.md`](../../cloud-agnostic/examples/services/README.md#secrets).

### Apply the Root services

The root `services` is `../../cloud-agnostic/examples/services`. Its `example.tfvars` has a data
library in an S3 bucket. On GCP, remove it, or change it to a GCS bucket that is in
`data_libraries` of the root `cloud`.

The apply takes about 3 minutes: the backend node pool scales from zero to one node. While the
node starts, the events `FailedScheduling` and `SyncNetworkEndpointGroupFailed` of the backend
pod are normal.

```sh
cd ../../../cloud-agnostic/examples/services
terraform init
terraform apply -var-file=example.tfvars \
  -var infrastructure_file=../../../gcp/examples/handoff/infrastructure.json \
  -var cluster_connection_file=../../../gcp/examples/handoff/cluster-connection.json
```

### Check

```sh
kubectl -n platforma get pods                  # the backend pod is Running and Ready
kubectl -n platforma-gateway get gateway       # PROGRAMMED is True
kubectl -n platforma get gcpbackendpolicy      # the long gRPC timeout of the load balancer
terraform output entry_points                  # in the root services: the host
```

The GCPBackendPolicy keeps the gRPC streams of the Desktop App open for more than 30 s. Why it
is necessary: `../platforma-tf-cloud-cluster/README.md`,
[Known Limits](../platforma-tf-cloud-cluster/README.md#known-limits-found-in-the-test).

Open the Desktop App, connect to `https://<host>` (port 443), and sign in as `admin` with the
password of the htpasswd file of step 6. A TLS error here: check the certificate state (step 2,
way b).

## How the Roots Connect

The roots connect through hand-off files in `handoff/`:

- The root `cloud` writes `platforma-infrastructure.json` and `cluster-connection.json`.
- The root `cluster` reads both files. It configures its providers from `cluster-connection.json`
  (`endpoint`, `ca_certificate`). It applies `platforma-tf-cloud-cluster`, then
  `../../cloud-agnostic/platforma-tf-services-cluster` (Kueue, AppWrapper, the ClusterQueues and
  the priority classes). It writes only `infrastructure.json`: the output `infrastructure` of
  `platforma-tf-services-cluster`.
- The root `services` reads `infrastructure.json` and `cluster-connection.json`.

The chart `appwrapper` comes from the OCI repository `oci://ghcr.io/milaboratory/platforma-install`.

## The Example Values

`cloud/example.tfvars` is a small test installation:

- a zonal cluster in the REGULAR channel, with no automatic node upgrades;
- pools that scale from zero;
- Filestore BASIC_HDD, 1 TiB;
- one host with an existing (pre-shared) certificate, and no DNS records;
- the Kubernetes API open to the whole internet (`kubernetes.api_allowed_cidrs = ["0.0.0.0/0"]`). The input has no default; for a real installation, give your own networks;
- the caches of the software images and of the Platforma image on.

In comments, it also has GPU node groups with a quota, a quota for the batch queue, an address
allow-list of the entry point (`gateway.allowed_cidrs`, a Cloud Armor policy), a private
entry point (`gateway = { scheme = "internal" }`; see `../platforma-tf-cloud-base/README.md`), the
kept data of an earlier installation (`existing_storages`) and the registries of the backend. Copy it to `experiment.tfvars` and set your values. The template stays unchanged.
`../.gitignore` ignores `experiment.tfvars`, `terraform.tfvars` and `*.auto.tfvars`.

## Destroy

Destroy in the opposite order. Start in this directory (`examples` of the Google Cloud modules):

```sh
cd ../../cloud-agnostic/examples/services
terraform destroy -var-file=example.tfvars \
  -var infrastructure_file=../../../gcp/examples/handoff/infrastructure.json \
  -var cluster_connection_file=../../../gcp/examples/handoff/cluster-connection.json

cd ../../../gcp/examples/cluster
terraform destroy

cd ../cloud
# Kept data: the bucket and the Filestore instance have prevent_destroy, so the destroy stops
# while they are in the state. Remove them from the state first.
terraform state rm 'module.cloud_base.google_storage_bucket.primary[0]' \
                   'module.cloud_base.google_filestore_instance.workspace[0]'
terraform destroy -var-file=experiment.tfvars
```

Give each `terraform destroy` the same `-var-file` and `-var` arguments as its apply: the destroy
checks the input values too. The destroy of the root `cluster` can take up to approximately 30
minutes, while the load balancer controller deletes its cloud objects. If it stops with
`timeout while waiting for resource to be gone`, run the same destroy again.

To delete all data, the kept data too (keep the bucket when the data must stay; see
[Destroy and Kept Data](../../GUIDE.md#destroy-and-kept-data)):

1. Turn off the deletion protection, and apply. `example.tfvars` needs nothing here: it sets
   `kubernetes.deletion_protection = false`, and its Filestore tier BASIC_HDD has no deletion
   protection. With other values: the cluster has `kubernetes.deletion_protection = true` by
   default, and a ZONAL or REGIONAL Filestore instance has `workspace.deletion_protection = true`
   by default. Add `deletion_protection = false` to the objects `kubernetes` and `workspace` of
   your value file. Keep the other keys of the objects: a change of the tier or the capacity
   replaces or changes the instance. Then:

   ```sh
   terraform apply -var-file=experiment.tfvars
   ```

2. Delete the objects of the bucket. A new bucket keeps deleted objects for 7 days (soft delete),
   and Google bills them. To delete the data at once, turn soft delete off first:

   ```sh
   gcloud storage buckets update "gs://<bucket>" --clear-soft-delete
   gcloud storage rm --recursive "gs://<bucket>/**"
   ```

3. `terraform destroy -var-file=experiment.tfvars` with the `terraform state rm` step. Then delete
   the bucket and the Filestore instance by hand:

   ```sh
   gcloud storage buckets delete "gs://<bucket>"
   gcloud filestore instances delete <name>-workspace --location <zone>
   ```
4. A disk that stays (its claim was not deleted before the cluster): find it by its label and
   delete it. This needs `roles/compute.storageAdmin` (`compute.disks.list`,
   `compute.disks.delete`):

   ```sh
   gcloud compute disks list --filter="labels.platforma-installation=<name>"
   gcloud compute disks delete <disk> --zone <zone>
   ```

About the kept data:

- The Filestore instance is tied to its VPC: the network of an instance cannot change. The destroy
  of the network does not fail while the kept instance exists. But a new installation in a new
  network cannot reach the instance. Thus the kept workspace is usable again only when the network
  is kept too. The modules do not support a kept network yet.
- The database disk stays after the cluster is deleted: the chart keeps its claim, and the
  StorageClass has reclaim `Retain`. The logs disk stays only with
  `disks.logs.reclaim_policy = "Retain"`.
