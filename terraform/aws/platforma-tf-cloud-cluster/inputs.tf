# =============================================================================
# Type conversion and check of the object inputs
# =============================================================================
# The submodule inputs/ gives each object input its type, its default values
# and its checks. The other files read the object inputs only through
# module.inputs, never through var.<input>.
#
# The module gives each object input two times:
#   - in `raw`, as the caller gave it (type `any`, no conversion);
#   - as a typed variable. The type conversion adds the default values and
#     drops each key that the type does not know.
# inputs/unknown-keys.tf compares the two values. A key that is in `raw` but
# not in the typed value is an unknown key, usually a typo. It stops the plan.
# =============================================================================

module "inputs" {
  source = "./inputs"

  raw = {
    names           = var.names
    components      = var.components
    destroy_cleanup = var.destroy_cleanup
  }

  names           = var.names
  components      = var.components
  destroy_cleanup = var.destroy_cleanup
}
