# Example Root `services`

This root installs the Platforma backend with `platforma-tf-services`. It is the last root. It runs
after one of these:

- the roots `cloud` and `cluster` of AWS ([`../../../aws/examples`](../../../aws/examples)) or
  Google Cloud ([`../../../gcp/examples`](../../../gcp/examples));
- the root [`../services-cluster`](../services-cluster), for a cluster that you already have.

It reads two hand-off files of the earlier roots. Give their paths with `-var`:

- `infrastructure_file`: the output `infrastructure` of the root `cluster` (or `services-cluster`);
- `cluster_connection_file`: the connection to the cluster, for the provider `helm`.

`example.tfvars` holds the values of a test installation.

The full installation steps are in the documentation:
[Install in cloud with Terraform](https://docs.platforma.bio/install-cloud-terraform/) and
[Install in custom infrastructure](https://docs.platforma.bio/install-custom-infrastructure/).
