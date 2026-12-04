# =============================================================================
# Fixed values of this release of the module
# =============================================================================
# The accepted contract versions (from inputs/), the pinned chart version and
# the chart name.
# backend.tf and outputs.tf read these values.
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Contract
  # ---------------------------------------------------------------------------
  # The contract versions that this module accepts (inputs/outputs.tf).
  # Another version stops the plan.
  supported_contract_versions = module.inputs.supported_contract_versions

  # ---------------------------------------------------------------------------
  # Pinned versions
  # ---------------------------------------------------------------------------
  # One release of this module installs one version of each chart. To update
  # Platforma, use a new release of the module. A mirror or a local chart
  # directory must hold the same version.
  versions = {
    platforma_backend_chart = "5.1.2"
  }

  # ---------------------------------------------------------------------------
  # The chart
  # ---------------------------------------------------------------------------
  chart_name = "platforma-backend"
}
