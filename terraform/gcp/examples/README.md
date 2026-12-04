# Example Roots for Google Cloud

Three Terraform roots install Platforma in Google Cloud. Apply them in this order:

| Order | Root | Modules | Rights |
|---|---|---|---|
| 1 | `cloud` | `platforma-tf-cloud-base` | cloud administrator |
| 2 | `cluster` | `platforma-tf-cloud-cluster`, then `platforma-tf-services-cluster` | cluster administrator |
| 3 | `services` ([`../../cloud-agnostic/examples/services`](../../cloud-agnostic/examples/services)) | `platforma-tf-services` | namespace of Platforma |

Each root has its own state. A root does not read the state of another root: it reads JSON hand-off
files in `handoff/`.

| After the apply of | Write | Read by |
|---|---|---|
| `cloud` | `terraform output -json platforma_infrastructure > ../handoff/platforma-infrastructure.json` | `cluster` |
| `cloud` | `terraform output -json cluster_connection > ../handoff/cluster-connection.json` | `cluster`, `services` |
| `cluster` | `terraform output -json infrastructure > ../handoff/infrastructure.json` | `services` |

`cloud/example.tfvars` holds the values of a small test installation. Copy it to
`experiment.tfvars` and set your values. `../.gitignore` keeps the value files, the states and
the hand-off files out of git.

The full installation steps are in the documentation:
[Install in cloud with Terraform](https://docs.platforma.bio/install-cloud-terraform/).
