# =============================================================================
# Access rights (RBAC)
# =============================================================================
# Kubernetes RBAC (role-based access control) gives rights to users and
# ServiceAccounts. A Role or ClusterRole lists the rights. A RoleBinding or
# ClusterRoleBinding gives a role to a user or a ServiceAccount.
# This file gives two sets of rights:
#   1. the backend can read its two ClusterQueues;
#   2. an installer with the role admin in a namespace can install Platforma
#      in that namespace.
# =============================================================================

locals {
  # The verbs of the rules.
  read_verbs = ["get", "list", "watch"]
  all_verbs  = concat(local.read_verbs, ["create", "update", "patch", "delete", "deletecollection"])
}

# -----------------------------------------------------------------------------
# 1. Read rights of the backend on its ClusterQueues
# -----------------------------------------------------------------------------
# The backend shows the load of its queues to the users: the quota, the usage
# and the number of workloads of the two ClusterQueues. When several instances
# share the queues, the numbers include all of them. The backend watches each
# queue by its name, so it needs get, list and watch on these two queues only.
#
# ClusterQueues are cluster-scoped (they are not in a namespace). So the rights
# are a ClusterRole, and one ClusterRoleBinding to the backend ServiceAccount of
# each Platforma namespace. The rights are optional: with
# components.queue_statistics.enabled = false, the module gives no rights, and
# the Desktop App shows no queue statistics.
# -----------------------------------------------------------------------------

resource "kubernetes_cluster_role_v1" "queue_reader" {
  count = module.inputs.components.queue_statistics.enabled ? 1 : 0

  metadata {
    name   = module.inputs.components.rbac.queue_reader_role
    labels = local.labels
  }

  rule {
    api_groups = ["kueue.x-k8s.io"]
    resources  = ["clusterqueues"]
    # The order of this list is part of the ClusterRole. Another order makes
    # Terraform update the ClusterRole, so keep the order ui, batch.
    resource_names = [local.cluster_queue_names.ui, local.cluster_queue_names.batch]
    verbs          = local.read_verbs
  }
}

resource "kubernetes_cluster_role_binding_v1" "queue_reader" {
  for_each = module.inputs.components.queue_statistics.enabled ? toset(module.inputs.cluster_config.namespaces) : toset([])

  metadata {
    name   = "${module.inputs.components.rbac.queue_reader_role}-${each.value}"
    labels = local.labels
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role_v1.queue_reader[0].metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = module.inputs.cluster_config.cloud_values.backend.service_account.name
    namespace = each.value
  }
}

# -----------------------------------------------------------------------------
# 2. Install rights: extend the built-in ClusterRole admin
# -----------------------------------------------------------------------------
# The Helm release of Platforma creates objects of custom resources in its
# namespace: the LocalQueues, the route to the Gateway, and the objects that
# the Gateway implementation attaches to the Service. The Role of the release
# gives the backend rights on AppWrappers and Kueue Workloads.
# Kubernetes does not let a user give a right that the user does not have
# (this rule is the RBAC escalation check). The built-in ClusterRole admin has
# no rights on custom resources. So an installer with only admin in the
# namespace cannot install the release.
#
# This ClusterRole has the label aggregate-to-admin. Kubernetes then adds its
# rules to the ClusterRole admin (this is called aggregation). A RoleBinding to
# admin in one namespace then gives these rights in that namespace only.
# The module adds the rules of a Gateway implementation only when an entry
# point of cluster_config.cloud_values.network.entry_points uses it.
# -----------------------------------------------------------------------------

locals {
  gateway_implementations = toset(compact([
    for ep in try(module.inputs.cluster_config.cloud_values.network.entry_points, []) :
    try(ep.gateway.implementation, null)
  ]))

  # The route of the Gateway API that the chart creates for most implementations.
  http_route_rule = { api_groups = ["gateway.networking.k8s.io"], resources = ["httproutes"] }

  # The kinds that the chart platforma-backend creates for each implementation.
  # The template of the routes in the chart platforma-backend has the same list.
  gateway_admin_rules = {
    "aws-load-balancer-controller" = [
      local.http_route_rule,
      { api_groups = ["gateway.k8s.aws"], resources = ["targetgroupconfigurations"] },
    ]
    "gke-gateway" = [
      local.http_route_rule,
      { api_groups = ["networking.gke.io"], resources = ["healthcheckpolicies", "gcpbackendpolicies"] },
    ]
    "azure-agc" = [
      { api_groups = ["gateway.networking.k8s.io"], resources = ["grpcroutes"] },
      { api_groups = ["alb.networking.azure.io"], resources = ["healthcheckpolicies"] },
    ]
  }

  # generic: any other Gateway implementation. For generic, the chart creates
  # only an HTTPRoute. The checks of the inputs allow no other value.
  gateway_admin_rules_generic = [local.http_route_rule]

  namespace_admin_rules = concat(
    [
      # LocalQueues: the chart creates them.
      { api_groups = ["kueue.x-k8s.io"], resources = ["localqueues"] },
      # AppWrappers: the Role of the backend grants rights on them.
      { api_groups = ["workload.codeflare.dev"], resources = ["appwrappers"] },
    ],
    distinct(flatten([
      for impl in local.gateway_implementations :
      lookup(local.gateway_admin_rules, impl, local.gateway_admin_rules_generic)
    ])),
  )
}

resource "kubernetes_cluster_role_v1" "namespace_admin" {
  metadata {
    name   = module.inputs.components.rbac.namespace_admin_role
    labels = merge(local.labels, { "rbac.authorization.k8s.io/aggregate-to-admin" = "true" })
  }

  dynamic "rule" {
    for_each = local.namespace_admin_rules
    content {
      api_groups = rule.value.api_groups
      resources  = rule.value.resources
      verbs      = local.all_verbs
    }
  }

  # The backend Role reads the Kueue Workloads. The installer must have this
  # right to grant it. Kueue creates and deletes the Workloads, so the installer
  # only reads them.
  rule {
    api_groups = ["kueue.x-k8s.io"]
    resources  = ["workloads"]
    verbs      = local.read_verbs
  }
}
