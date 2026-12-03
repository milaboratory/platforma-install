# Test Roots of the AWS Module Pair

The two cloud roots of this directory (`cloud` and `cluster`), and the root `services` of
`../../cloud-agnostic/examples/services`. Each root has a local backend. The roots connect through
JSON hand-off files in `handoff/`. The state files, plans, kubeconfigs, hand-off files and your
value files stay out of git (`../.gitignore`).

The overall steps and the shared terms of all modules are in [`../../GUIDE.md`](../../GUIDE.md).

The steps, in this order:

1. [Tools, Logins and Rights](#tools-logins-and-rights)
2. [Values of the Root cloud](#values-of-the-root-cloud) (AWS)
3. [Certificate and DNS Zone](#certificate-and-dns-zone)
4. [Delegate the Created DNS Zone](#delegate-the-created-dns-zone) (AWS)
5. [Apply the Root cloud](#apply-the-root-cloud)
6. [Kubeconfig and DNS Records](#kubeconfig-and-dns-records)
7. [Apply the Root cluster](#apply-the-root-cluster)
8. [Secrets](#secrets)
9. [Apply the Root services](#apply-the-root-services)
10. [Check](#check)
11. [Switch to the Certificate of the Module](#switch-to-the-certificate-of-the-module) (AWS, only
    after a test without a delegation)

Time of a first install, without the waits for people (for example the delegation): the zone
about 30 seconds, the root `cloud` about 15 minutes (the EKS cluster alone about 8 minutes), the
root `cluster` about 2 minutes, the root `services` about 2 minutes (the autoscaler starts the
backend node), then the Gateway about 2 more minutes (see "Check").

`aws_profile`: the roots get it as a variable. Set it in `experiment.tfvars` of the root `cloud`,
and give `-var aws_profile=<profile>` to the roots `cluster` and `services`, when your AWS
credentials are a named AWS CLI profile. Leave it out when the credentials come from the
environment (the default profile, `AWS_PROFILE`, or the `AWS_ACCESS_KEY_ID` variables). Without it,
`aws eks get-token` uses the credentials of the environment, and the providers fail when these are
not the right ones.

## Steps

### Tools, Logins and Rights

- A checkout of the repository. The example roots install the charts from the OCI repository
  `oci://ghcr.io/milaboratory/platforma-install`; `helm/charts` of the checkout holds the same
  charts for an install without access to it.
- Terraform 1.12 or later (or OpenTofu 1.12 or later) for the roots `cloud` and `cluster`, and
  Terraform 1.5 or later for the root `services`; the AWS CLI, `kubectl`, `openssl` and `htpasswd`
  (package `apache2-utils` on Debian and Ubuntu, `httpd-tools` on RHEL).
- AWS credentials for the AWS CLI and Terraform: `aws configure`, or `aws sso login --profile
  <profile>` for a named profile. The AWS CLI also gives the token of the Kubernetes, Helm and
  kubectl providers (`aws eks get-token`) and runs the destroy-time cleanup of
  `platforma-tf-cloud-cluster`.
- The IAM rights of these credentials:
  [root `cloud`](../platforma-tf-cloud-base/README.md#rights-of-the-administrator) and
  [root `cluster`](../platforma-tf-cloud-cluster/README.md#rights-of-the-administrator).

### Values of the Root cloud

```sh
cd cloud
cp example.tfvars experiment.tfvars   # set your values
terraform init
```

`cloud/example.tfvars` is a small test installation:

- small job nodes, and job pools that scale from zero;
- a backend node that is large enough for the backend pod (at least 7 CPU and 24 GiB allocatable);
- no GPU nodes;
- one host `platforma.example.com`, a created DNS zone `platforma.example.com` and a created
  certificate (`tls.mode = "managed"`);
- one data library bucket (`example-demo-library`, the same bucket as in
  `../../cloud-agnostic/examples/services/example.tfvars`);
- commented examples of a GPU node group, a queue quota, an internal Gateway and kept data
  (`existing_storages`);
- the defaults of `platforma-tf-cloud-base` for all other inputs, for example the
  ProvisioningRequest classes, the EBS volumes, the registries of the backend and the registry
  mirrors (both on).

The root gives each input to `platforma-tf-cloud-base` with the same name and no change. A value
that is not set (`null`) gets the default of the module. See `cloud/variables.tf`.

The template stays unchanged. `../.gitignore` ignores `experiment.tfvars`, `terraform.tfvars` and
`*.auto.tfvars`.

### Certificate and DNS Zone

No work outside Terraform: the module makes them, with the values of `experiment.tfvars`.

- `dns = { create_zone_name = ... }`: the module creates a Route 53 zone. Delegate it in the next
  step. `dns = { zone_id = ... }`: an existing Route 53 zone; each host must be in it.
- `tls = { mode = "managed" }` (the default): the module requests one ACM certificate for all
  hosts and validates it in the zone. `tls = { mode = "existing", certificates = [...] }`: existing
  ACM certificates that cover all hosts. The first one is the default certificate.

When you cannot delegate the created zone yet (for example, a person of another team owns the
parent zone), `tls.mode = "managed"` does not work: the apply waits for the validation. For a
test, import a certificate into ACM and give its ARN:

```sh
# A self-signed certificate for the host, valid for 30 days (test only).
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout key.pem -out cert.pem \
  -subj "/CN=platforma.example.com" -addext "subjectAltName=DNS:platforma.example.com"
aws acm import-certificate --certificate fileb://cert.pem --private-key fileb://key.pem \
  --region <region> --query CertificateArn --output text   # add --profile <profile> if necessary
```

Then set `tls = { mode = "existing", certificates = ["<the ARN that the command printed>"] }` in
`experiment.tfvars`. Keep `key.pem` out of git. A self-signed certificate works for the checks
with `grpc-health-probe` (see "Check"), but the Desktop App does not trust it. After the
delegation, change to the certificate of the module: see "Switch to the Certificate of the
Module".

### Delegate the Created DNS Zone

Only with `dns = { create_zone_name = ... }`. With an existing zone, skip.

The certificate validation waits until the internet can resolve the zone, so delegate the zone
before the full apply. First create only the zone (about 30 seconds), then read its name servers
from the state:

```sh
terraform apply -var-file=experiment.tfvars -target=module.cloud_base.aws_route53_zone.this
terraform state show 'module.cloud_base.aws_route53_zone.this[0]'   # the list name_servers
```

An apply with `-target` does not write the outputs, so `terraform output dns_name_servers` is
empty here. After the full apply, the output has the same list.

In the parent zone `example.com`, add an NS record with the name `platforma.example.com` and these
name servers. The parent zone can be in Route 53 or at another DNS provider. Check the delegation:
`dig NS platforma.example.com` gives the same name servers. A resolver can keep an empty answer
for some minutes: ask again, or ask another resolver (`dig @8.8.8.8 NS platforma.example.com`).
With your own names: the parent zone is the zone name of `create_zone_name` without its first
label.

When you cannot delegate the zone yet, see "Certificate and DNS Zone" (an imported certificate),
and continue with the next step.

### Apply the Root cloud

Cloud admin rights. About 15 minutes.

```sh
terraform apply -var-file=experiment.tfvars
terraform output -json platforma_infrastructure > ../handoff/platforma-infrastructure.json
terraform output -json cluster_connection > ../handoff/cluster-connection.json
```

### Kubeconfig and DNS Records

Write a kubeconfig entry for `kubectl` (still in `cloud`). The output `kubeconfig_command` has the
command, with `--profile` when you set `aws_profile`. The command adds the cluster to
the kubeconfig file (`~/.kube/config`, or the file of `KUBECONFIG`) and makes it the current
context of `kubectl`. With the optional `KUBECONFIG` line, your other contexts stay unchanged:

```sh
export KUBECONFIG="$HOME/.kube/platforma"   # optional: a separate kubeconfig file
eval "$(terraform output -raw kubeconfig_command)"
kubectl get nodes
```

DNS records: no work. external-dns (root `cluster`) writes the records of the hosts in the zone.

### Apply the Root cluster

Cluster admin rights. About 2 minutes.

```sh
cd ../cluster
terraform init
terraform apply -var aws_profile=<profile>   # see aws_profile at the top of this README
terraform output -json infrastructure > ../handoff/infrastructure.json
```

The root `cluster` writes only `infrastructure.json`. The file `../handoff/cluster-connection.json`
of the root `cloud` stays correct: the root `services` reads it too.

The root `cluster` applies `platforma-tf-cloud-cluster` and then
`../../cloud-agnostic/platforma-tf-services-cluster` (Kueue, AppWrapper, the ClusterQueues and the
priority classes). It also creates the namespace `platforma`. The chart `appwrapper` comes from
the OCI repository `oci://ghcr.io/milaboratory/platforma-install`.

### Secrets

Create the Secrets of the backend in the namespace `platforma`, with the commands of
[`../../cloud-agnostic/examples/services/README.md`](../../cloud-agnostic/examples/services/README.md#secrets).

### Apply the Root services

The example values of this root (`example.tfvars`) name the data library bucket
`example-demo-library`. Use the same bucket as in `data_libraries` of the root `cloud`: there the
backend gets its read rights. To use no library, remove `data_libraries` from a copy of
`example.tfvars`, and set `data_libraries = []` in the root `cloud`.

About 2 minutes: the autoscaler starts the backend node, then the backend pod starts.

```sh
cd ../../../cloud-agnostic/examples/services
terraform init
terraform apply -var-file=example.tfvars \
  -var infrastructure_file=../../../aws/examples/handoff/infrastructure.json \
  -var cluster_connection_file=../../../aws/examples/handoff/cluster-connection.json \
  -var aws_profile=<profile>   # see aws_profile at the top of this README
```

### Check

```sh
kubectl -n platforma get pods          # the backend pod is Running and Ready
terraform output entry_points          # the hosts of Platforma
dig +short platforma.example.com       # the host resolves to the load balancer
```

For about 2 minutes after the apply, the Gateway can show `Accepted=False`, `Programmed=Unknown`
and the event `FailedBuildModel ... TargetGroup port is empty`. The AWS Load Balancer Controller
reads the route of the backend before its target group settings, and it tries again after
2 minutes. Then the Gateway is `Accepted=True` and `Programmed=True` with no action. Do not change
anything during these 2 minutes. Look at the status:

```sh
kubectl -n platforma-gateway get gateway platforma-gateway
kubectl -n platforma-gateway describe gateway platforma-gateway   # conditions and events
```

Then open the Desktop App, connect to `platforma.example.com` (port 443), and sign in as `admin`
with the password of the htpasswd file of the Secrets step.

With an imported self-signed certificate and no delegation, the host does not resolve and the
Desktop App does not trust the certificate. Check the backend through the load balancer:

```sh
alb=$(kubectl -n platforma-gateway get gateway platforma-gateway -o jsonpath='{.status.addresses[0].value}')
grpc-health-probe -addr="$alb:443" -tls -connect-timeout 10s -tls-ca-cert cert.pem -tls-server-name=platforma.example.com
```

### Switch to the Certificate of the Module

Only after a test with an imported certificate (see "Certificate and DNS Zone"), when the zone is
delegated. The HTTPS listener of the load balancer keeps working during the switch: the root
`cluster` changes only the certificate of the listener.

1. In `cloud/experiment.tfvars`, set `tls = { mode = "managed" }` (no `certificates`).
2. Apply the root `cloud` again: it adds the certificate, its validation record and the
   validation (about 30 seconds after the delegation). Write
   `../handoff/platforma-infrastructure.json` again (only `gateway.tls.certificates` changes).
3. Apply the root `cluster` again: it changes the certificate of the Gateway
   (`helm_release.gateway`, about 15 seconds).
4. Plan the root `services`: it shows no change.
5. Check: `grpc-health-probe -addr=platforma.example.com:443 -tls -connect-timeout 10s`. Then delete the imported
   certificate: `aws acm delete-certificate --certificate-arn <the ARN of the imported
   certificate>`.

For other changes after the first install, see
[`../../GUIDE.md`](../../GUIDE.md#changes-after-the-first-install).

## Destroy

Destroy in the opposite order. Start in this directory (`examples` of the AWS modules):

```sh
cd ../../cloud-agnostic/examples/services
terraform destroy -var-file=example.tfvars \
  -var infrastructure_file=../../../aws/examples/handoff/infrastructure.json \
  -var cluster_connection_file=../../../aws/examples/handoff/cluster-connection.json \
  -var aws_profile=<profile>

cd ../../../aws/examples/cluster
terraform destroy -var aws_profile=<profile>

cd ../cloud
# Kept data: the bucket and the file system have prevent_destroy, so the destroy stops while they
# are in the state. Remove them from the state with the command of
# ../platforma-tf-cloud-base/README.md, section "Destroy and Kept Data".
terraform destroy -var-file=experiment.tfvars
```

Give each `terraform destroy` the same `-var-file` and `-var` arguments as its apply: the destroy
checks the input values too. The destroy of the root `cluster` can take up to approximately 30
minutes, while the load balancer controller deletes its cloud objects. If it stops with
`timeout while waiting for resource to be gone`, run the same destroy again.

Leave out `-var aws_profile=<profile>` when your AWS credentials come from the environment (see
the top of this README).

The bucket, the workspace file system and the database volume stay after the destroy. The logs
volume stays only with `disks.logs.reclaim_policy = "Retain"`.
Keep the bucket when the data must stay. To delete all data, follow
[Destroy and Kept Data](../../GUIDE.md#destroy-and-kept-data). The commands for AWS:

```sh
# Before the destroy of the root cloud: delete the objects of the bucket.
aws s3 rm "s3://<bucket>" --recursive
# Destroy the root cloud with the "terraform state rm" step. Then delete the kept data by hand:
aws s3api delete-bucket --bucket <bucket>
aws efs delete-file-system --file-system-id <file system id>

# A volume that stays (its claim was not deleted before the cluster): find it by its tag.
aws ec2 describe-volumes --filters Name=tag:platforma-installation,Values=<name> \
  --query 'Volumes[].[VolumeId,Tags[?Key==`platforma-component`].Value|[0]]' --output text
aws ec2 delete-volume --volume-id <volume id>
```

Remove the NS record of a created zone from the parent zone.
