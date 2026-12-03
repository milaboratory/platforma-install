# Platforma Install

This repository holds the code that installs [Platforma](https://platforma.bio) in a Kubernetes
cluster: Terraform modules with example roots, and the Helm charts that the modules install.

## Content and Versions

- `terraform/` and `helm/` come from the Platforma release process. Each release tag `vX.Y.Z`
  holds them for the Platforma release `X.Y.Z`. Do not change them here: a pull request that
  changes them fails.
- `main` reflects the latest published release tag. Use a release tag, not `main`, in an
  installation.
- The Helm charts are also published to the OCI repository
  `oci://ghcr.io/milaboratory/platforma-install`. A published chart version never changes.

## Documentation

- [Install in cloud with Terraform](https://docs.platforma.bio/install-cloud-terraform/)
- [Install in custom infrastructure](https://docs.platforma.bio/install-custom-infrastructure/)
- [Kubernetes contract](https://docs.platforma.bio/infrastructure-contract/)
- [How the modules split the work](https://docs.platforma.bio/infrastructure-contract-modules/)
- [Terraform modules](https://docs.platforma.bio/reference-terraform-modules/)
- [Chart values](https://docs.platforma.bio/reference-chart-values/)
- [Mirror the Helm charts](https://docs.platforma.bio/registries-mirroring-helm-charts/)
- [Upgrade Platforma](https://docs.platforma.bio/maintain-upgrading/)
- [Versions](https://docs.platforma.bio/reference-versions/)
