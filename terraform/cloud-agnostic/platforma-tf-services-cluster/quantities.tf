# =============================================================================
# Helpers: parse Kubernetes quantities
# =============================================================================
# Kubernetes writes an amount of CPU or memory as a quantity: a number with an
# optional suffix, for example "3920m" (3.92 CPU), "15896704Ki" or "16Gi".
# The module computes with plain numbers: CPU in cores and memory in GiB.
# capacity-nodes.tf reads the quantities of the nodes with quantity_regex and
# quantity_factor. Example: "15896704Ki" -> number 15896704, suffix "Ki"
# -> 15896704 x 1024 bytes -> 15.16 GiB.
# This file reads no other value of the module.
# =============================================================================

locals {
  # Group 1 of the expression is the number, group 2 is the suffix.
  quantity_regex = "^([0-9]+(?:\\.[0-9]+)?)([a-zA-Z]*)$"

  # The value of each suffix. "m" is one thousandth (millicores). The decimal
  # suffixes (k, M, G, T) are powers of 1000. The binary suffixes (Ki, Mi, Gi,
  # Ti) are powers of 1024.
  quantity_factor = {
    ""   = 1
    "m"  = 0.001
    "k"  = 1000
    "M"  = 1000000
    "G"  = 1000000000
    "T"  = 1000000000000
    "Ki" = 1024
    "Mi" = 1048576
    "Gi" = 1073741824
    "Ti" = 1099511627776
  }
}
