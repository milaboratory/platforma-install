# Example Root `services`

This root installs the Platforma backend with `platforma-tf-services`. It runs after one of these:

- the example roots `cloud` and `cluster` of AWS (`../../../aws/examples`) or GCP
  (`../../../gcp/examples`);
- the example root `../services-cluster`, for a cluster that you already have.

Each of them writes its hand-off files into its own `handoff/` directory. This root reads two of
them:

- `infrastructure.json`: the output `infrastructure` of the root `cluster`;
- `cluster-connection.json`: the connection data of the cluster, for the provider `helm`.

The paths of the two files have no default. Give them with `-var`.

## Tools and Logins

Necessary on the machine: Terraform 1.5 or later, `kubectl`, and the tool that gives the
Kubernetes token. The provider `helm` of this root and `kubectl` get the token at run time. The
connection file selects the tool:

- The file has `exec { api_version, command, args }` (a cluster that you already have): the
  command in `exec`, for example `kubectl oidc-login`. Log in as this tool requires.
- The file has `cluster_name` and `region` (AWS): the `aws` CLI. `aws eks get-token` uses the AWS
  credentials of the environment, or the profile in `-var aws_profile=<profile>`.
- Else (GCP): `gcloud` and `gke-gcloud-auth-plugin` on `PATH`. The plugin uses the credentials of
  the gcloud CLI, so log in first with `gcloud auth login`. This root does not use the
  application default credentials.

Get a kubeconfig for the cluster, so that `kubectl` can create the Secrets: run the
`kubeconfig_command` output of the root `cloud` (AWS and GCP examples), or use your own kubeconfig
(a cluster that you already have).

## Secrets

The backend needs these Secrets in its namespace before the apply. The module and the chart never
create a Secret. At install, the chart checks that each Secret exists and has its key. The
namespace `platforma` exists already: the root `cluster` creates it. For another namespace,
change `-n platforma`.

The commands keep each secret value in a file, in a directory outside the checkout. Keep this
directory in a safe place: you need the master secret again for a new installation with the same
data, and the admin password for the sign-in.

```sh
SECRETS_DIR=~/platforma-secrets
mkdir -p "$SECRETS_DIR" && chmod 700 "$SECRETS_DIR"

# The Platforma license key. Get it at https://platforma.bio/getlicense or from
# licensing@milaboratories.com. The backend checks it at
# https://licensing-api.milaboratories.com, so the cluster must reach this address.
# The file must have no final newline: kubectl puts the whole file into the value.
# printf '%s' writes the key without a newline.
printf '%s' '<license key>' > "$SECRETS_DIR/license.txt"
kubectl -n platforma create secret generic platforma-license \
  --from-file=MI_LICENSE="$SECRETS_DIR/license.txt"

# The master secret: the root key that encrypts the secrets in the database and signs the
# sessions. A new value makes all sessions and all encrypted data invalid, so keep the file.
openssl rand -base64 32 | tr -d '\n' > "$SECRETS_DIR/master-secret.txt"
kubectl -n platforma create secret generic platforma-master-secret \
  --from-file=master-secret="$SECRETS_DIR/master-secret.txt"

# The users of the sign-in provider "local": an htpasswd file with bcrypt hashes.
# The values file makes the user admin an administrator of Platforma. The password of admin is
# in admin-password.txt. htpasswd -i reads the password from the input, so it does not ask.
openssl rand -base64 18 | tr -d '\n' > "$SECRETS_DIR/admin-password.txt"
htpasswd -niB admin < "$SECRETS_DIR/admin-password.txt" > "$SECRETS_DIR/htpasswd"
kubectl -n platforma create secret generic platforma-users \
  --from-file=htpasswd="$SECRETS_DIR/htpasswd"

# Only for the single-user mode (auth.single_user.enabled = true), instead of the users above:
# the token of the one user.
openssl rand -base64 32 | tr -d '\n' > "$SECRETS_DIR/single-user-token.txt"
kubectl -n platforma create secret generic platforma-single-user-token \
  --from-file=token="$SECRETS_DIR/single-user-token.txt"
```

`htpasswd` is part of the Apache HTTP Server tools (for example the package `apache2-utils` or
`httpd-tools`).

## Values

`example.tfvars` is a template in git. Do not change it. Copy it, and set your values in the copy.
`../../.gitignore` (the `.gitignore` of `cloud-agnostic`) keeps `experiment.tfvars` out of git.

```sh
cp example.tfvars experiment.tfvars
```

Values to check in `experiment.tfvars`:

- `data_libraries`: the example library is an S3 bucket with no Secret. The backend reads it with
  its cloud identity. On AWS, give the same bucket to the input `data_libraries` of the root
  `cloud`, so that the backend gets read rights. On GCP, use a `gcs` bucket, and give it to the
  input `data_libraries` of the root `cloud`. With no library, set `data_libraries = []`.
- `cleanup.app_wrappers.image`: the image of the CronJob that deletes the finished AppWrappers.
  The image must have `kubectl` and `jq`. The default is
  `containers.pl-open.science/milaboratories/pl-containers:alpine.k8s.1.35.10` (the image
  `quay.io/milaboratories/pl-containers`). To use a mirror, set it, for example:
  `cleanup = { app_wrappers = { image = { repository = "<mirror>/pl-containers", tag = "alpine.k8s.1.35.10" } } }`.

## Apply

```sh
terraform init

# After the AWS example roots
terraform apply -var-file=experiment.tfvars \
  -var infrastructure_file=../../../aws/examples/handoff/infrastructure.json \
  -var cluster_connection_file=../../../aws/examples/handoff/cluster-connection.json

# After the GCP example roots
terraform apply -var-file=experiment.tfvars \
  -var infrastructure_file=../../../gcp/examples/handoff/infrastructure.json \
  -var cluster_connection_file=../../../gcp/examples/handoff/cluster-connection.json

# After the example root services-cluster (a cluster that you already have)
terraform apply -var-file=experiment.tfvars \
  -var infrastructure_file=../handoff/infrastructure.json \
  -var cluster_connection_file=../handoff/cluster-connection.json
```

The apply waits until the backend pod is ready (at most 15 minutes). On a cluster that scales
from zero, the cluster first starts a backend node. While the node starts, the pod events show
`FailedScheduling`, and on GKE also `SyncNetworkEndpointGroupFailed`. These events are normal.

## Check the Installation

1. Check the pod and the address:

   ```sh
   kubectl -n platforma get pods
   terraform output entry_points
   ```

   `entry_points` gives the host of each entry point, for example `platforma.example.com`. The
   address of the backend is `https://<host>`.

2. With a Gateway entry point, check the Gateway:

   ```sh
   kubectl -n platforma-gateway get gateway
   kubectl -n platforma-gateway describe gateway platforma-gateway
   ```

   The load balancer controller can need some minutes after the apply. On AWS, the Gateway can
   show `Accepted=False` with the event `FailedBuildModel` for about 2 minutes. Then the
   controller tries again, and the Gateway becomes `Accepted=True` and `Programmed=True` with no
   action from you. Wait 10 minutes before you change something. DNS records can need some more
   minutes.

3. Optional: check the gRPC health of the backend with
   [`grpc-health-probe`](https://github.com/grpc-ecosystem/grpc-health-probe):

   ```sh
   grpc-health-probe -addr=<host>:443 -tls -connect-timeout 10s   # through the entry point
   kubectl -n platforma port-forward svc/platforma 6345:6345 &
   grpc-health-probe -addr=localhost:6345         # in the cluster, with network.tls off
   ```

   Both give `status: SERVING`. Through the entry point, the host must resolve in DNS, and the
   certificate must be valid. The default connect timeout of `grpc-health-probe` is 1 second. This
   is too short for the first connection through a cloud load balancer, so set
   `-connect-timeout 10s`. If the load balancer is new, the check can fail for some minutes, as
   step 2 says.

4. Optional: check the sign-in without the Desktop App, with
   [`grpcurl`](https://github.com/fullstorydev/grpcurl), through the port-forward of step 3:

   ```sh
   grpcurl -plaintext \
     -H "authorization: Basic $(printf 'admin:%s' "$(cat "$SECRETS_DIR/admin-password.txt")" | base64)" \
     localhost:6345 list
   ```

   The server has no gRPC reflection. Thus a correct password gives
   `server does not support the reflection API`: the sign-in passed. A wrong password gives
   `Unauthenticated`.

5. In the Desktop App, add a new connection to a remote server, and enter `https://<host>`. Sign
   in as `admin` with the password in `$SECRETS_DIR/admin-password.txt`.

The chart comes from the OCI repository `oci://ghcr.io/milaboratory/platforma-install`. Set
`backend_service.chart_repository` in the tfvars file to use a mirror, or the `helm/charts`
directory of a checkout.

Destroy this root first, before the roots that it reads from: `terraform destroy` with the same
`-var-file` and `-var` lines.
