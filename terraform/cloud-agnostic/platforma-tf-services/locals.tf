# =============================================================================
# Fixed values of this release of the module
# =============================================================================
# The contract version, the pinned chart version and the chart name.
# backend.tf and outputs.tf read these values.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Contract
  # ---------------------------------------------------------------------------
  # The contract is the agreement between the infrastructure and the backend
  # service. The contract version is a number. platforma-tf-services-cluster
  # writes it into its output `infrastructure`. The validation of
  # infrastructure.contract_version (inputs/variables.tf) lists the versions
  # that this module accepts. Another version stops the plan.
  contract_version = 1

  # ---------------------------------------------------------------------------
  # Pinned versions
  # ---------------------------------------------------------------------------
  # One release of this module installs one version of each chart. To update
  # Platforma, use a new release of the module. A mirror or a local chart
  # directory must hold the same version.
  versions = {
    platforma_backend_chart = "0.1.0-exp.5"
  }

  # ---------------------------------------------------------------------------
  # The chart
  # ---------------------------------------------------------------------------
  chart_name = "platforma-backend"
}
