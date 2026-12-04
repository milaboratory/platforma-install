# platforma-tf-services

This Terraform module installs one instance of the Platforma backend service into one Kubernetes
namespace. An instance is one Helm release of the chart `platforma-backend`. The module builds the
chart values from two object inputs and installs the chart at the version that this release of the
module pins.

The module has no cloud logic. It does not create cloud resources or cluster-wide objects. It
expects a ready infrastructure and its description in the input `infrastructure`.

The module owns the Helm release. The chart owns the objects of the instance in the namespace, for
example the backend Deployment, its volumes, its Kueue LocalQueues and its routes. The chart is in
`helm/charts/platforma-backend` of this repository.

For the installation procedures, see [Install in cloud with
Terraform](https://docs.platforma.bio/install-cloud-terraform/) and [Install on custom
infrastructure](https://docs.platforma.bio/install-custom-infrastructure/). For the list of modules
and their places in an installation, see [Terraform
modules](https://docs.platforma.bio/reference-terraform-modules/).

## Place in the Installation

An installation has three Terraform roots. Each root applies after the root before it:

```
root cloud              root cluster                       root services
(cloud resources,  -->  platforma-tf-cloud-cluster,   -->  platforma-tf-services
 Kubernetes cluster)    platforma-tf-services-cluster      (the backend instance)
```

This module is the last step, in the root `services`. It does not read the Terraform state of
another root. The data goes from root to root only in hand-off files. The destroy order is the
opposite: the root `services` first.

The neighbour module `platforma-tf-services-cluster` (in the root `cluster`) prepares the cluster
for Platforma. Its output `infrastructure`, written to a hand-off file, is the input
`infrastructure` of this module. This split has two reasons:

- **Different rights.** The root `cluster` needs cluster-wide rights. This module needs only write
  rights in the namespace of the instance. It does not create the namespace, and it creates no
  objects outside it. Thus a team with no cluster-wide rights can install and update the backend.
- **Different change rates.** The infrastructure does not change frequently. The settings of the
  backend change more frequently. A change of the backend does not touch the cluster.

The module has no provider blocks. The root configures the provider `helm` and gives it to the
module. Thus the root can use the module with `count` or `for_each`, and can remove it without
errors.

## Hand-off Contract

The module has two object inputs:

- **`infrastructure`: what the infrastructure prepared.** It describes the cluster from the view of
  the backend, for example the job queues, the identities, the network entry points, the volumes and
  the primary storage. The module accepts the output of `platforma-tf-services-cluster` unchanged.
  It also accepts a value that a person writes by hand for infrastructure that other tools made. A
  `null` value gets its default. Thus the `null` values that a Terraform output keeps are not a
  problem.
- **`backend_service`: what the administrator sets.** These are the settings of the instance, for
  example the release, the Secrets, the volume sizes, the sign-in and the logging. A sign-in mode is
  required, so this input is required in practice.

The input `namespace` selects the namespace of the instance. It must be one of the namespaces that
`infrastructure` lists, because the infrastructure prepared only those namespaces.

The `infrastructure` input carries a **contract version**. The contract is the agreement between the
infrastructure and the backend service. This release of the module accepts a fixed list of contract
versions. Another version stops the plan. Thus an old hand-off file cannot install a backend for a
different infrastructure without an error. For the contract itself, see [Infrastructure
contract](https://docs.platforma.bio/infrastructure-contract/) and [Contract
modules](https://docs.platforma.bio/infrastructure-contract-modules/).

The outputs show what the module installed: the release, the entry points that the Desktop App
connects to, the chart values as YAML for a check with Helm, and the versions. The outputs hold
references to Secrets, not secret values.

The inputs are described in `variables.tf`, and the keys of the object inputs in the types and
comments of `inputs/variables.tf`. The outputs are described in `outputs.tf`. The chart values are
in [Chart values](https://docs.platforma.bio/reference-chart-values/).

## Structure

| File | Concern |
|---|---|
| `variables.tf` | The inputs. The two object inputs have the type `any` here (see [Strict Inputs](#strict-inputs)) |
| `inputs.tf`, `inputs/` | The submodule that gives the object inputs their types, defaults and checks, and stops the plan on an unknown key |
| `chart-values.tf` | The conversion of the two inputs to the chart values |
| `backend.tf` | The Helm release, the chart source and the checks before the install |
| `backend-resources.tf` | The resources of the backend pod: the default from the infrastructure, and the conversion of Kubernetes quantities to numbers for the checks |
| `locals.tf` | The fixed values of this release: the contract version, the pinned chart version and the chart name |
| `outputs.tf` | The outputs |
| `versions.tf` | The Terraform and provider version limits |

Inside `inputs/`, `variables.tf` holds the types, the defaults and the validations.
`unknown-keys.tf` and the submodule `unknown-keys-level/` find the unknown keys. `outputs.tf` gives
the checked inputs to the main module.

## Design

### Strict Inputs

Terraform removes an unknown attribute of an object type without an error. Thus a typo in the name
of an optional key is lost, and the default value applies in its place. This module refuses such
input.

The root module declares each object input with the type `any`. It gives each input to the submodule
`inputs/` two times: as it is, and as a typed variable. The type conversion adds the defaults and
drops the keys that the type does not know. The submodule compares the two values. A key that is
only in the raw value is an unknown key, and it stops the plan with its path.

Terraform has no recursion. Thus the submodule `unknown-keys-level/` does the step of one depth
level, and `unknown-keys.tf` calls it one time for each level, down to a fixed depth. A key below
that depth is not checked. Maps, lists and values of the type `any` keep all their keys, so the
check applies only to objects with a fixed type.

The main module reads the object inputs only through the outputs of `inputs/`, never through its own
variables. Each of these outputs has the unknown-key check as a precondition. Thus no value of an
input is used before the check passes. If an input holds a value that is known only after apply, the
check of that input occurs at apply, before the module changes resources.

Some required keys have the type `optional(...)` with no default. Thus a validation, not a general
type error, reports a missing key and tells why it is necessary.

### One Input Key, One Chart Value

Each key of an object input has the same path as its chart value. The input uses snake_case and the
chart uses camelCase. Some chart names are not the plain camelCase of the input name. Kubernetes
objects keep their Kubernetes field names in the input.

Each chart value has one source key, with these exceptions:

- Some keys are for Terraform only, for example the contract version, the release name and the chart
  source.
- The resources of the backend pod come from `backend_service` or from `infrastructure` (see
  [Resources of the Backend Pod](#resources-of-the-backend-pod)).
- The backend image repository comes from `backend_service` when the administrator sets it. Else it
  comes from `infrastructure`, when the cloud has a cache of the backend image. Else the module uses
  the image of the Platforma release.
- A chart object can hold keys from both inputs. For example, a volume gets its StorageClass from
  `infrastructure` and its size from `backend_service`. Each of its keys still has one source.
- The chart check of the Secrets has no input (see [Secrets Are
  References](#secrets-are-references)).

`chart-values.tf` writes each chart value with its source, one line for each value. It does not
convert the names with a generic function. The reason: a reader can find the source of each chart
value, and a change of the chart or of the input shows in one place.

Helm deletes the chart default of a key that has the value `null`. Thus a key with no default in the
input type is left out of the chart values when it is `null`, and the chart default applies. The
header of `chart-values.tf` gives the rule for a new key.

The primary storage and the data libraries use the same S3 and GCS keys, so one step converts all of
them. Only the storage type that is set goes to the chart. Some values have a meaning that depends
on the cloud, for example the storage type and the Gateway implementation. But no value of the
module selects a cloud, and the module has no branch for a cloud.

### Secrets Are References

The module creates no Secrets. Each secret key of the inputs is a reference to a Secret in the
namespace: its name, and its key where necessary. A password in such a key does not match the type,
so the plan stops. Thus these secret values never go into the Terraform state or the outputs. The
plain environment variables and the extra arguments are not references. Do not put secrets into
them: their values go into the state. The module always turns on the chart check that each Secret
that the values name exists and has its key. The input has no key to turn it off. Thus the identity
that installs the release must be able to read the Secrets in the namespace. For the Secrets of an
instance, see [Secrets](https://docs.platforma.bio/security-secrets/).

### Resources of the Backend Pod

The backend pod gets requests equal to limits. When the administrator sets no resources, the pod
gets the allocatable resources of its node from `infrastructure`, so the backend uses all of its
node. When `infrastructure` does not give them, for example in a value written by hand, the module
uses a fixed default that is the same as the chart default.

When an explicit value is larger than the allocatable resources, the pod never starts. The scheduler
finds no node for it. Thus `backend-resources.tf` converts the Kubernetes quantities to numbers and stops the
plan in this case. A quantity in a form that the module cannot read stops the plan too.

### Checks Before the Install

Most checks occur at plan time, in the validations of `inputs/variables.tf` and in the preconditions
of the release in `backend.tf`. The module repeats some checks of `platforma-tf-services-cluster`,
for example the checks of the entry points and the hosts, because it also accepts `infrastructure`
that a person writes by hand.

The output with the chart values holds the values that the module gives to the chart. Thus Helm can
render and check them without an install.

### Pinned Chart Version

One release of the module installs one fixed version of the chart. The input cannot change it. Thus
a module release and its chart are one tested pair, and the same inputs give the same install. The
output `versions` shows the pinned version. See
[Upgrading](https://docs.platforma.bio/maintain-upgrading/) and
[Versions](https://docs.platforma.bio/reference-versions/).

The chart source is a Helm repository (OCI or HTTP(S)), or a local directory for an install machine
with no internet access. A mirror must hold the pinned version; see [Mirroring Helm
charts](https://docs.platforma.bio/registries-mirroring-helm-charts/). Helm cannot select a version
in a directory, so a precondition reads the version in the chart directory and stops the plan when
it is different.

### Release Name and Install

The release name names all objects of the instance. Thus one namespace can hold more than one
instance with different release names. The release name has a length limit. The reason: the chart
adds suffixes to it, and Kubernetes limits the length of object names.

The install waits until the backend is ready. Thus the outputs show a backend that works. If the
backend is not ready in time, Helm rolls back or removes the failed release. Thus the release does
not stay in a failed state.

### Destroy Keeps the Data

A destroy of this module uninstalls the release with its routes or Ingresses. The controllers of the
cluster then remove what they made for them, for example the load balancer of an Ingress or the DNS
records. A Gateway belongs to the infrastructure, so it stays. The module does not create the
primary storage or the data libraries, so a destroy does not touch them. The chart marks its
PersistentVolumeClaims to stay after an uninstall. Thus a destroy keeps the claims and their data,
and a new install with the same release name in the same namespace uses them again. The removal of
this data is a separate, manual step; see
[Uninstalling](https://docs.platforma.bio/maintain-uninstalling/).

## Limits

- One module call installs one instance in one namespace.
- The cluster, the namespace and the Secrets must exist before the apply.
- The module needs write rights in the namespace and read rights on its Secrets. For the full
  rights, see [Permissions](https://docs.platforma.bio/plan-permissions/).
