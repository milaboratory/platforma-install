# appwrapper

Helm chart of the [AppWrapper](https://github.com/project-codeflare/appwrapper) controller and
CRD, release v1.2.3, with the MiLaboratories build of the controller
([milaboratory/appwrapper](https://github.com/milaboratory/appwrapper), release `v1.2.3-milab.1`).

Platforma wraps all Kubernetes objects of one job in one AppWrapper, and Kueue schedules the
AppWrappers (contract facts 400, 411). Upstream AppWrapper publishes only `install.yaml`. This
chart renders the same objects from values, so a change of the image, the resources or the
configuration does not need text replacement in the upstream manifest.

## Install

Install Kueue first, with the integration `workload.codeflare.dev/appwrapper` on. Then:

```bash
helm install appwrapper oci://ghcr.io/milaboratory/platforma-install/appwrapper \
  --version <chart version> --namespace appwrapper-system --create-namespace
```

The chart is also in the public git repository
[platforma-install](https://github.com/milaboratory/platforma-install), in `helm/charts/appwrapper`,
at each release tag. Without access to ghcr.io, install it from a checkout:

```bash
git clone --branch <release tag> https://github.com/milaboratory/platforma-install.git
cd platforma-install
helm install appwrapper ./helm/charts/appwrapper --namespace appwrapper-system --create-namespace
```

The Terraform module `platforma-tf-services-cluster` installs this chart when
`components.appwrapper.install = true`.

Install the chart one time in each cluster. The CRD, the ClusterRoles, the ClusterRoleBindings
and the webhook configurations (`webhooks.enabled`) are cluster-wide objects with the upstream
names, so a second release fails. The chart needs cluster admin rights.

## What the chart renders

| Object | Name | Note |
|---|---|---|
| CustomResourceDefinition | `appwrappers.workload.codeflare.dev` | The upstream document in `files/`. The chart checks its SHA-256. `crd.keep` keeps it at uninstall |
| ServiceAccount | `appwrapper-controller-manager` | |
| Role, RoleBinding | `appwrapper-leader-election-role(binding)` | Leader election and the configuration ConfigMap |
| ClusterRole, ClusterRoleBinding | `appwrapper-manager-role(binding)`, `appwrapper-metrics-auth-role(binding)` | The rights of the controller |
| ClusterRole | `appwrapper-editor-role`, `appwrapper-viewer-role`, `appwrapper-user-role`, `appwrapper-metrics-reader` | The editor and viewer roles aggregate to `admin`, `edit` and `view` |
| ConfigMap | `appwrapper-operator-config` | `config.yaml` from `config`, plus `webhooksEnabled`, and `certManagement` with the webhooks on |
| Service | `appwrapper-controller-manager-metrics-service` | |
| Deployment | `appwrapper-controller-manager` | |
| Secret | `appwrapper-webhook-server-cert` | Only with `webhooks.enabled`. Created empty. The controller writes the certificate |
| Service | `appwrapper-webhook-service` | Only with `webhooks.enabled` |
| Mutating and ValidatingWebhookConfiguration | `appwrapper-*-webhook-configuration` | Only with `webhooks.enabled` |

The objects go to the namespace of the release. The upstream manifest uses `appwrapper-system`.

## Admission webhooks

The webhooks are off by default (`webhooks.enabled: false`). Platforma does not need them: only
the backend creates AppWrappers.

- The mutating webhook adds the labels with the name and the UID of the user to a new AppWrapper,
  and the default queue (`config.appwrapper.defaultQueueName`).
- The validating webhook checks each AppWrapper: its objects are in its own namespace, it holds no
  other AppWrapper, it has 1 to 8 well-formed PodSets, and an update does not change its
  components. With `config.appwrapper.userRBACAdmissionCheck`, it also checks that the user who
  creates an AppWrapper can create each object in it.

Without the validating webhook, a user who can create AppWrappers can make the controller create
objects that the user cannot create directly. Set `webhooks.enabled: true` in a cluster where other
users or tools also create AppWrappers.

With the webhooks on, the controller makes its webhook certificate itself (no cert-manager). It
writes the Secret and puts the CA into the webhook configurations. The chart does not set these
fields, so `helm upgrade` keeps them.

With the webhooks off, the controller starts no webhook server and no certificate rotator
(`cmd/main.go` of the MiLaboratories build). The chart then renders no webhook port, no
certificate volume, and no rights on Secrets, on the webhook configurations and on
SubjectAccessReviews. The readiness probe uses `/healthz`, not `/readyz`: the check of `/readyz`
starts the webhook server at the first request, and without a certificate the controller stops.
Do not send requests to `/readyz` when the webhooks are off.

## Values

| Value | Default | Description |
|---|---|---|
| `image.repository` | `containers.pl-open.science/milaboratories/pl-containers` | The controller image, or its mirror |
| `image.tag` | `""` | Empty: `appwrapper-<appVersion>`, the MiLaboratories build of v1.2.3 (`appwrapper-v1.2.3-milab.1`) |
| `image.digest` | `sha256:17bd6b48...52dd35` | Pins the image (multi-arch index: amd64, arm64). Empty = the tag only |
| `image.pullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | Pull Secrets for a mirror that needs credentials |
| `resources` | requests `100m`/`256Mi`, limits `2`/`1Gi` | Upstream has `64Mi`/`128Mi`: too small for a busy cluster |
| `replicas` | `1` | Leader election selects one active pod |
| `logLevel` | `2` | zap log level |
| `nodeSelector`, `tolerations`, `affinity`, `priorityClassName` | upstream placement | Placement of the controller pod |
| `podAnnotations`, `podLabels` | `{}` | |
| `webhooks.enabled` | `false` | The mutating and the validating webhook. Set `true` when other users or tools create AppWrappers. See "Admission webhooks" |
| `crd.enabled` | `true` | Render the CRD |
| `crd.keep` | `true` | `helm.sh/resource-policy: keep` on the CRD |
| `config.appwrapper` | `userRBACAdmissionCheck: true` | The `appwrapper` section of the controller configuration. `userRBACAdmissionCheck` has an effect only with `webhooks.enabled` |
| `config.appwrapper.maxConcurrentReconciles` | `8` | The number of reconcile workers. `0` = 1 (upstream) |
| `config.appwrapper.faultTolerance.admissionGracePeriod` | `300000000000` (5m) | Must not be longer than `warmupGracePeriod` (default 5m). The chart checks this |
| `config.controllerManager` | health `:8081`, metrics `:8443`, leader election on | |

The controller keeps its built-in defaults for the keys that `config` does not set. It reads each
duration of `config.appwrapper.faultTolerance` as an integer of nanoseconds (Go `time.Duration`
in JSON). The chart stops with an error when a duration is a string such as `5m`.

The controller reads its configuration only at start. The pod annotation `checksum/config` is the
SHA-256 of `config.yaml`, so a change of the configuration restarts the controller.

## Why the MiLaboratories build

The build `v1.2.3-milab.1` is upstream v1.2.3 plus these changes (`MILAB.md` in
milaboratory/appwrapper):

- Before the controller fails a workload with `MissingComponent`, it reads the components again
  from the API server. Upstream can read back a Job that the controller has just created from a
  cache that is not current. Then it fails the workload at once, and users see random job
  failures (exit code -1).
- `config.appwrapper.maxConcurrentReconciles`: more than one reconcile worker. With one worker,
  the controller can fall behind in a burst of jobs and create the Jobs late.
- A status patch carries the `resourceVersion` of the AppWrapper (optimistic lock). A reconcile
  that read an old AppWrapper from the cache cannot write over a newer status. The API server
  rejects such a patch with a conflict, and the controller tries again.
- The admission and warmup grace periods start when the controller creates the components.
  Upstream starts them before, so a busy controller used a part of the grace period itself and
  failed healthy workloads with `InsufficientPodsReady`.

## Update to a new release

1. Download `install.yaml` of the MiLaboratories release (`vX.Y.Z-milab.N`) and compare it with
   the templates: RBAC, the Deployment, the webhooks, the configuration (`pkg/config/config.go`).
   Check that `cmd/main.go` and `SetupProbeEndpoints` (`pkg/controller/setup.go`) still work
   without the webhooks, and test the chart with `webhooks.enabled` false and true.
2. Put the new CRD document into `files/`, and change `appwrapper.crdFile` and
   `appwrapper.crdSha256` in `templates/_helpers.tpl`.
3. Set `appVersion` to the new build (`vX.Y.Z-milab.N`): the image tag follows it. Set
   `image.digest` to the digest of that tag, and the chart `version` to
   `<upstream release>-milab.1`. Get the digest of the multi-arch index from quay.io and from
   `containers.pl-open.science`. They must be equal.

The chart `version` is `<upstream release>-milab.<N>`, for example `1.2.3-milab.1` for upstream
v1.2.3. A change of the chart on the same upstream release adds 1 to N. `appVersion` is the
build of the controller, and the image tag is `appwrapper-<appVersion>`.
4. `helm lint` and `helm template` must be clean.
