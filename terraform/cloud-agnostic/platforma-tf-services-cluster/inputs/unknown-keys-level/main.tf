# =============================================================================
# One level of the search for unknown keys
# =============================================================================
# ../unknown-keys.tf calls this submodule one time for each depth level.
# Terraform has no recursion and no user functions. Thus a submodule is the
# only way to write the step of one level one time. The submodule is small,
# so one file holds its input, its steps and its outputs.
#
# Input `items`: for each object input, the list of its values at depth N.
# Each item has these attributes:
#   path:  the path of the value, for example "cluster_config.node_pools";
#   raw:   the value as the caller gave it;
#   typed: the value after the type conversion (null for an unknown key);
#   known: false when the type does not know the key of this value.
# Outputs: the same list for depth N + 1, and the paths of the unknown keys
# at depth N + 1.
# =============================================================================

terraform {
  required_version = ">= 1.12.0"
}

variable "items" {
  description = "For each object input: the list of its values at one depth level, each with path, raw, typed and known."
  type        = any
}

locals {
  # Step 1: one entry for each key (or list index) of each value.
  # The search goes into a value only when two conditions are true:
  #   - its key is known. The search reports an unknown key, but it does not
  #     go into its children;
  #   - the raw value has keys or elements (an object, a map, a list or a
  #     tuple). The for expression in can() fails for other values.
  # A key is known when the typed value has the same key. A typed value
  # without keys (a list) keeps all its elements, so each index is known.
  # concat([], ...) gives an empty list when no value has children: concat()
  # with no arguments is an error.
  children = {
    for name, items in var.items : name => concat([], [
      for v in items : [
        for k, c in v.raw : {
          path         = "${v.path}.${k}"
          raw          = c
          parent_typed = v.typed
          key          = k
          known        = can(keys(v.typed)) ? contains(keys(v.typed), k) : true
        }
      ] if v.known && can([for k, c in v.raw : k])
    ]...)
  }

  # Step 2: the typed value of each known key. An unknown key has no typed
  # value.
  next_items = {
    for name, children in local.children : name => [
      for c in children : {
        path  = c.path
        raw   = c.raw
        typed = c.known ? c.parent_typed[c.key] : null
        known = c.known
      }
    ]
  }

  # The paths of the unknown keys at this level.
  unknown_paths = {
    for name, children in local.children : name => [for c in children : c.path if !c.known]
  }
}

output "items" {
  description = "For each object input: the list of its values at the next depth level."
  value       = local.next_items
}

output "unknown_paths" {
  description = "For each object input: the paths of the unknown keys at the next depth level."
  value       = local.unknown_paths
}
