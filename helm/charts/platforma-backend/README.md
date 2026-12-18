# platforma-backend

The Platforma backend service: one instance in one namespace.

The chart creates objects in the namespace of the release only. Write rights in that namespace
are enough to install it (the Kubernetes role `admin` of the namespace; the role `edit` cannot
create Roles). The cluster-wide objects come from the infrastructure.

The chart has the version of the Platforma release, and its appVersion selects the backend image of that release.

## Before you install

The infrastructure gives these objects. The defaults of the chart use the names below.

| Object | Default name | Values |
|---|---|---|
| Namespace | the namespace of the release | |
| Kueue ClusterQueues | `platforma-ui`, `platforma-batch` | `jobs.clusterQueues.*.name` |
| Kueue WorkloadPriorityClasses | `platforma-ui`, `platforma-low`, `platforma-normal`, `platforma-high` | `jobs.clusterQueues.*.priorityClass(es)` |
| AppWrapper controller and CRD | | |
| StorageClasses | `platforma-database`, `platforma-logs`, `platforma-workspace`, `platforma-scratch` | `volumes.*.storageClass` |
| Gateway and its listener (for each gateway entry point) | `platforma-gateway` in `platforma-gateway`, listener `platforma` | `network.entryPoints[].gateway.*` |
| Node pools | label and taint `platforma.bio/pool=backend` (and `ui`, `batch`, `gpu` in the Kueue ResourceFlavors) | `backend.nodeSelector`, `backend.tolerations` |
| Cloud identity | bound to the ServiceAccounts that you name | `backend.serviceAccount`, `jobs.serviceAccount` |
| Read rights on the two ClusterQueues (optional) | a ClusterRole and a ClusterRoleBinding for the backend ServiceAccount | `jobs.queueStatistics`, `jobs.clusterQueues.*.name`, `backend.serviceAccount.name` |

Queue statistics (optional, `jobs.queueStatistics: true` by default): the backend reads its two
ClusterQueues (`jobs.clusterQueues.ui.name` and `jobs.clusterQueues.batch.name`), and the Desktop
App shows their load: the quota, the usage and the number of jobs that wait. The backend
ServiceAccount needs `get`, `list` and `watch` on `clusterqueues` (`kueue.x-k8s.io`) for these two
names. ClusterQueues are cluster-scoped, so the chart does not give these rights. Without the
rights, set `jobs.queueStatistics: false`: the Desktop App then shows no queue statistics.

The namespace has these Secrets. The chart never creates a Secret:

```bash
kubectl -n platforma create secret generic platforma-license \
  --from-literal=MI_LICENSE="<license>"
kubectl -n platforma create secret generic platforma-master-secret \
  --from-literal=master-secret="$(openssl rand -base64 32)"
# Single-user mode only:
kubectl -n platforma create secret generic platforma-single-user-token \
  --from-literal=token="<token>"
# Only when jobs.secrets.name is not the license Secret: the values that jobs
# can ask for. A job gets only the keys that its run asks for.
kubectl -n platforma create secret generic platforma-job-secrets \
  --from-literal=MI_LICENSE="<license>"
# The Secrets of the sign-in providers, for example an htpasswd file:
htpasswd -nB admin > htpasswd
kubectl -n platforma create secret generic platforma-users --from-file=htpasswd=./htpasswd
```

## Install

```bash
helm install platforma oci://ghcr.io/milaboratory/platforma-install/platforma-backend \
  --version <chart version> -n platforma -f values.yaml
```

The chart is also in the public git repository
[platforma-install](https://github.com/milaboratory/platforma-install), in
`helm/charts/platforma-backend`, at each release tag. Without access to ghcr.io, install it from a
checkout:

```bash
git clone --branch <release tag> https://github.com/milaboratory/platforma-install.git
cd platforma-install
helm install platforma ./helm/charts/platforma-backend -n platforma -f values.yaml
```

`examples/aws.yaml` and `examples/gcp.yaml` are complete values files. Replace the names in them
with the names of your infrastructure.

The chart needs Kubernetes 1.35 or later. For `helm template` without a cluster, add
`--kube-version 1.35.0`.

## Required values

The render stops when one of these is missing:

| Value | What it is |
|---|---|
| `jobs.maxRequest.cpu`, `jobs.maxRequest.memory` | The allocatable CPU and memory of one batch node. `cpu` is an integer of whole cores (for example `15`), not a string |
| `jobs.serviceAccount.name`, `backend.serviceAccount.name` | The ServiceAccounts that the cloud identity is bound to |
| `primaryStorage.s3.bucket` or `primaryStorage.gcs.bucket` | The bucket of the results. With AWS S3 also `region`; with GCS also `projectID` and `serviceAccount` |
| `auth.singleUser.enabled: true` or `auth.providers` | Exactly one sign-in mode |
| `network.entryPoints[].host` | The host of each entry point. Each host is in the list one time only |
| `network.entryPoints[].gateway` or `.ingress` | Exactly one of them for each entry point |
| `network.entryPoints[].gateway.implementation` | For each gateway entry point |
| `network.entryPoints[].ingress.className` | For each ingress entry point |

## Values and backend flags

| Value | Result |
|---|---|
| `debug` | `--debug-ip=0.0.0.0`, `--log-level=debug`, `--keep-workdirs=24h`, Service `<release>-debug`. Off: `--debug-ip=127.0.0.1` |
| `runAs.user`, `runAs.group` | `runAsUser`, `runAsGroup`, `fsGroup` of the backend pod, of the job pods (job template) and of the cleanup pod |
| `jobs.clusterQueues` | LocalQueues `<release>-ui-tasks`, `<release>-batch-tasks`; queue and priority labels in the job template; `--k8s-kueue-cluster-queue` for `ui.name` and for `batch.name` when `jobs.queueStatistics` is true |
| `jobs.maxRequest.cpu`, `.memory` | `--runner-max-cpu-request`, `--runner-max-memory-request` |
| `jobs.maxRequest.gpu` | `--runner-gpu-available=enabled`, `--runner-gpu-max-vram-request` (vram), `--k8s-gpu-max-cpu-request`, `--k8s-gpu-max-memory-request`; GPU request and VRAM affinity in the job template. Empty: `--runner-gpu-available=disabled` |
| `jobs.imagePullMaxRetries` | `--k8s-image-pull-max-retries` |
| `jobs.scheduling.maxAttempts` | `--runner-max-job-attempts`: the attempts of one job, counting the first run. A whole number, 1 or more (default 3) |
| `jobs.scheduling.warmupTimeout` | `workload.codeflare.dev.appwrapper/warmupGracePeriodDuration` of the AppWrapper (job template): after Kueue admits a job, all its pods must be Ready in this time, else the job fails. A Go duration, more than `0` and not more than `24h` (the maximum grace period of the AppWrapper controller) (default `30m`) |
| `jobs.scheduling.gpuTimeout` | `--k8s-gpu-schedule-timeout`: a GPU job fails as "GPU missed" when its pod is not on a GPU node in this time; the workflow can then run the CPU variant. A Go duration lower than `jobs.scheduling.warmupTimeout`, or `0` for off (default `10m`). Always set; without GPU jobs the backend does not use it |
| `jobs.scheduling.defaultTimeLimit` | `--runner-default-time-limit`: how long a job may run once its software started when its block sets no time limit of its own; past it the job is stopped and the run fails as `TimeIsUp`. A block's own limit always wins. A Go duration, or `0` for off (default `30h`) |
| `jobs.secrets.name` | The Secret in the `secretKeyRef` of the job pods (job template). Empty: `secrets.license.name`. A job pod gets no Secret by default: it gets only the keys that its run asks for, as variables (for example `MI_LICENSE` for MiXCR) |
| `jobs.image.pullSecrets` | `imagePullSecrets` of the job pods (job template), in the shape of Kubernetes: `[{name: regcred}]`. Empty: no field |
| `jobs.podAnnotations` | Annotations of the job pods |
| `jobs.serviceAccount`, `backend.serviceAccount` | ServiceAccounts (with `create: true`); `serviceAccountName` of the pods |
| `registries.defaultDockerRegistry` | `--default-docker-registry` |
| `registries.trustedDockerRegistries` | `--trusted-docker-registry` (one for each item) |
| `registries.assetsRegistryURL` | `--assets-registry-url` |
| `network.entryPoints[]` | One object `<release>-<host>` for each entry point. `[]`: no external access |
| `network.entryPoints[].gateway` | HTTPRoute or GRPCRoute to the Gateway and its listener (`sectionName: ""`: no listener in the route), with the `annotations`; the objects of `implementation` (see below) |
| `network.entryPoints[].ingress` | Ingress of `className`, with the `annotations` and the TLS Secret `tlsSecret.name` |
| `network.backendSecurityPolicy` | A reference to a security object that the Gateway implementation attaches to the backend Service, for example an allow-list of addresses. `gke-gateway`: the name of a Cloud Armor security policy (GCPBackendPolicy `securityPolicy`). The other implementations do not support it: the chart refuses a value. `""` = no policy |
| `network.service` | Annotations and `appProtocol` of the gRPC port of the Service `<release>`, one Service for all entry points |
| `network.tls` | `--listen-tls=<cert>,<key>` from the Secret: all ports serve TLS only; the probes use HTTPS |
| `caBundle` | The bundle file at `filePath` and the CA variables (`SSL_CERT_FILE` and others) in the backend pod and in the job pods |
| `secrets.license` | `--license-file` and `PL_LICENSE` |
| `secrets.masterSecret` | `--master-secret-file` |
| `volumes.database`, `.logs`, `.workspace` | PersistentVolumeClaims `<release>-database`, `-logs`, `-workspace`; `--db-dir`, `--log-dst`, `--work-dir`, `--packages-dir` |
| `volumes.workspace.existingClaim`, `.subPath` | The claim and the directory of the workspace in the backend pod and in the job pods |
| `volumes.logs.enabled: false` | No logs volume, no `--log-dst`: the logs go to stderr |
| `volumes.scratch` | `--has-scratch-space`, `--k8s-max-scratch-request` (maxSize), `--k8s-min-scratch-request` (minSize); ephemeral volume in the job template |
| `primaryStorage.s3` | `--primary-storage-s3`, `-s3-region`, `-s3-external-endpoint`, `-s3-no-data-integrity`; keys in `PL_PRIMARY_STORAGE_S3_KEY`, `PL_PRIMARY_STORAGE_S3_SECRET` |
| `primaryStorage.gcs` | `--primary-storage-gcs`, `-gcs-project-id`, `-gcs-service-account` |
| `dataLibraries[].name` | `--data-library-name=<id>=<name>` |
| `dataLibraries[].s3` | `--data-library-s3=<id>=…`, `-s3-region`, `-s3-external-endpoint`, `-s3-no-data-integrity`; `s3.secret`: the keys as files in `/etc/platforma/secrets/data-libraries/<id>/`; `--data-library-s3-key-file=<id>=…`, `--data-library-s3-secret-file=<id>=…` |
| `dataLibraries[].gcs` | `--data-library-gcs=<id>=…`, `-gcs-project-id`, `-gcs-service-account` |
| `dataLibraries[].pvc` | The claim, read-only, in the backend pod at `/data/libraries/<id>`; `--data-library-fs=<id>=/data/libraries/<id>` |
| `backend.image` | The image and the image pull Secrets of the backend pod |
| `backend.nodeSelector`, `.tolerations` | Placement of the backend pod. `~`: the pool `backend` |
| `backend.affinity` | `affinity` of the backend pod. It applies together with `nodeSelector`. `{}`: no field |
| `backend.podLabels` | More labels of the backend pod, not in the selector of the Deployment. `app.kubernetes.io/name` and `app.kubernetes.io/instance` stop the render |
| `backend.resources`, `.podAnnotations` | Resources and annotations of the backend pod |
| `auth.showUserListTo` | `--show-user-list-to` |
| `auth.singleUser` | `PL_AUTH_TOKEN` (the flag `--auth-token`) from the Secret, and `--hide-startup-token`: the startup report in the pod log shows no token |
| `auth.providers` | `--auth.provider-id`, `--auth.provider-type` and the `--auth.*` flags of each provider. The Secrets are mounted in `/etc/platforma/secrets/auth/<name>/`. The LDAP bind password is a file: `--auth.ldap.bind-password-file=<name>=…` |
| `auth.extensionFields` | `--auth.extension-field` (with the fields of `mapFields`) |
| `extraArgs` | More backend flags. A sign-in flag (`--auth-*`, `--auth.*`, `--sso-*`, `--admin-user`) stops the render. `--runner-max-job-attempts`, `--k8s-gpu-schedule-timeout` and `--runner-default-time-limit` stop the render: set `jobs.scheduling.maxAttempts`, `jobs.scheduling.gpuTimeout` and `jobs.scheduling.defaultTimeLimit`. `--no-monitoring`, `--monitoring-port` and `--monitoring-ip` stop the render: the probes use the metrics listener. `--show-user-list-to` and `--no-show-user-list` stop the render: set `auth.showUserListTo`. `--license` and `--license-file` stop the render: set `secrets.license`. `--use-http`, `--listen-http-port`, `--primary-storage-fs` and `--primary-storage-fs-url` stop the render: they open the public HTTP listener (port 6347), which is for single-server installations |
| `env` | More variables of the backend pod. A sign-in variable (`PL_AUTH_*`, `PL_SSO_*`, `PL_ADMIN_USERS`) in `variables`, `secretVariables` or `configMapVariables` stops the render. `PL_NO_MONITORING`, `PL_MONITORING_PORT` and `PL_MONITORING_IP` in these lists stop the render: the probes use the metrics listener. `PL_SHOW_USER_LIST_TO` and `PL_NO_SHOW_USER_LIST` in these lists stop the render: set `auth.showUserListTo`. `PL_LICENSE`, `MI_LICENSE`, `PL_LICENSE_FILE` and `MI_LICENSE_FILE` in these lists stop the render: set `secrets.license`. `PL_USE_HTTP`, `PL_LISTEN_HTTP_PORT`, `PL_PRIMARY_STORAGE_FS` and `PL_PRIMARY_STORAGE_FS_URL` in these lists stop the render |
| `logging.rotation` | `--log-rotation-size`, `--log-rotation-backups` |
| `logging.treeChangelog` | `--log-tree-changelog-path`, `-max-size`, `-max-backups`. Off: `--no-log-tree-changelog` |
| `cleanup.appWrappers` | CronJob `<release>-cleanup-appwrappers` |
| `cleanup.appWrappers.image` | The image of the cleanup pod. `registries.defaultDockerRegistry` does not change it. `pullSecrets`: `imagePullSecrets` of the cleanup pod; empty: no field |
| `validation.checkSecrets` | The secret checks (see below) |

The chart always sets `--listen-address=0.0.0.0`, `--monitoring-ip=0.0.0.0`,
`--main-root=/data/main`, `--k8s-namespace=<namespace>`, `--k8s-job-template`,
`--k8s-watch-config`, `--k8s-kueue-cluster-queue` for the two ClusterQueues,
`--queue-runner=<queue>:k8s` for the four queues, `--runner-enable-docker`,
`--use-symlinks=never`, `--no-host-data-library`, `--debug-enabled` and `--debug-port=9091`.

## Objects of the Gateway implementations

| `network.entryPoints[].gateway.implementation` | Objects |
|---|---|
| `aws-load-balancer-controller` | HTTPRoute; TargetGroupConfiguration (target type `ip`, protocol version `GRPC`, health check `/grpc.health.v1.Health/Check` with code `0`) |
| `gke-gateway` | HTTPRoute; HealthCheckPolicy (`GRPC`, port 6345); GCPBackendPolicy (`timeoutSec: 86400`, and `securityPolicy` from `network.backendSecurityPolicy` when it is not empty) |
| `azure-agc` | GRPCRoute; HealthCheckPolicy (gRPC) |
| `generic` | HTTPRoute only. The infrastructure sets the gRPC health check and the stream timeouts |

The chart makes one route for each gateway entry point. The objects on the Service (all but the
route) are made one time for each implementation in use, not one time for each entry point.

With a gateway entry point and no TLS, the gRPC port of the Service has
`appProtocol: kubernetes.io/h2c`.

## Names of the routes and the Ingresses

The name is `<release>-<host>`: `.` becomes `-` and `*` becomes `wildcard`. A change of the order
of `network.entryPoints` does not change the names. A name longer than 63 characters is cut, and
the first 8 characters of the SHA-256 of the host are added. The chart does not check the hosts
against DNS and TLS.

## Secrets

A value that holds a secret is a reference `{name, key}` to a Secret in the namespace. The
exceptions are `network.tls.secret` and `network.entryPoints[].ingress.tlsSecret`: `{name}` of a Secret of type
`kubernetes.io/tls`.

A secret gets to the backend in one of two ways, never in the arguments of the backend process:

- a file from the Secret, mounted read-only: the license, the master secret, the htpasswd file,
  the OAuth client secret, the LDAP bind password, the S3 keys of the data libraries, the TLS and
  LDAP certificates and keys;
- an environment variable with `valueFrom.secretKeyRef`: the license (`PL_LICENSE`), the
  single-user token (`PL_AUTH_TOKEN`), the S3 keys of the primary storage
  (`PL_PRIMARY_STORAGE_S3_KEY`, `PL_PRIMARY_STORAGE_S3_SECRET`).

The S3 keys of a data library and the LDAP bind password of a provider go to a backend option
that takes one `<id>=<path>` entry for each library or provider:
`--data-library-s3-key-file`, `--data-library-s3-secret-file` and
`--auth.ldap.bind-password-file`. The chart mounts the keys of a library in
`/etc/platforma/secrets/data-libraries/<id>/` (`access-key`, `secret-key`; the two keys can be in
two Secrets) and the bind password in `/etc/platforma/secrets/auth/<name>/ldap-bind/bind-password`.
The mode of these files is 0440: the backend runs as a non-root user, and the group of the files
is the `fsGroup` of the pod, which is the group of the backend. Each data library can have
`s3.secret`, and each LDAP provider can have `ldap.bindPassword`.

`values.schema.json` checks the shape of the values at each render: an unknown key (a typo) or a
value of the wrong type stops the render. An inline value where the chart takes a Secret reference
is a value of the wrong type. The schema does not check the fields of a Kubernetes object inside
the values (`affinity`, `resources`, `tolerations`, node selectors, annotations, labels): Kubernetes
checks them.

With `validation.checkSecrets: true` (the default):

- a known secret flag of the backend in `extraArgs`, or a known secret variable in
  `env.variables` or `env.configMapVariables`, stops the render;
- at install and upgrade, each referenced Secret must exist and have its key. This includes the
  image pull Secrets of `backend.image.pullSecrets`, `jobs.image.pullSecrets` and
  `cleanup.appWrappers.image.pullSecrets`, and `jobs.secrets.name` when it is not the license
  Secret. For `jobs.secrets.name` only the Secret is checked: each run asks for its own keys.

Set `validation.checkSecrets: false` only when the installing user cannot read Secrets.

## Known limits

- One instance in one namespace.
- With TLS, only `aws-load-balancer-controller` gets TLS settings for its target group. For the
  other implementations and for an Ingress, set TLS to the backend in the infrastructure, or with
  `network.service` and `network.entryPoints[].ingress.annotations`.
- One Service and one `network.tls` for all entry points.
- The Service and the backend pod have no HTTP port (`--listen-http-port`, 6347). The backend
  opens it only for a primary storage on the local file system. The chart uses S3 or GCS.
- `azure-agc`: the chart sets no stream timeouts.
- The chart does not create cluster-wide objects: no ClusterQueues, StorageClasses, GPU device
  plugin or ClusterRoles.
