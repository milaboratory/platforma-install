# =============================================================================
# Registry mirrors: ECR pull-through caches
# =============================================================================
# The module creates up to two pull-through caches in ECR (Elastic Container
# Registry) of the account:
# - software: the software images of the jobs (milaboratories/pl-containers).
#   registries.default_docker_registry of the output gets the path of this
#   cache when the input does not set it.
# - backend: the image of the backend (milaboratories/platforma). The output
#   registries.backend_image_repository gives its path. platforma-tf-services
#   uses it when the administrator sets no backend image.
# At the first pull of an image, ECR copies it from the upstream registry into
# a cached repository. Later pulls read the cache.
# ECR pull-through caches without credentials support only some upstream
# registries: quay.io, public.ecr.aws and registry.k8s.io. Thus the default
# upstream of both caches is quay.io, which has both images. ECR does not
# support containers.pl-open.science as an upstream.
# =============================================================================

locals {
  # The caches that are on:
  # - prefix: the cached repositories have names "<prefix>/<path in the upstream>";
  # - upstream: the host of the upstream registry;
  # - image: the path of the image repository in the upstream registry.
  mirrors = merge(
    module.inputs.registry_mirrors.software.enabled ? {
      software = {
        prefix   = "${var.name}-software"
        upstream = trimprefix(module.inputs.registry_mirrors.software.upstream, "https://")
        image    = "milaboratories/pl-containers"
      }
    } : {},
    module.inputs.registry_mirrors.backend.enabled ? {
      backend = {
        prefix   = "${var.name}-backend"
        upstream = trimprefix(module.inputs.registry_mirrors.backend.upstream, "https://")
        image    = "milaboratories/platforma"
      }
    } : {},
  )
  mirror_enabled = length(local.mirrors) > 0

  registry_host = "${local.account_id}.dkr.ecr.${local.region}.amazonaws.com"

  # The ARNs of the cached repositories of all caches.
  mirror_repository_arns = [
    for m in values(local.mirrors) : "arn:${local.partition}:ecr:${local.region}:${local.account_id}:repository/${m.prefix}/*"
  ]

  # The cached image repositories, by cache.
  cached_image_repositories = {
    for k, m in local.mirrors : k => "${local.registry_host}/${m.prefix}/${m.image}"
  }

  # registries.default_docker_registry of the output. An empty input value gets
  # the path of the software cache. A value of the input always wins.
  default_docker_registry = (
    module.inputs.registries.default_docker_registry != "" ? module.inputs.registries.default_docker_registry :
    lookup(local.cached_image_repositories, "software", "")
  )
}

# The rule: a pull of "<registry_host>/<prefix>/<path>" gets "<upstream>/<path>".
resource "aws_ecr_pull_through_cache_rule" "mirror" {
  for_each = local.mirrors

  ecr_repository_prefix = each.value.prefix
  upstream_registry_url = each.value.upstream
}

# The repositories that the caches create get the tags of the installation. A
# template with resource tags needs its own role: the service-linked role of
# ECR cannot tag.
resource "aws_iam_role" "ecr_template" {
  count = local.mirror_enabled ? 1 : 0
  name  = "${var.name}-ecr-template"
  # The trust policy is in identity.tf, with the trust policies of all roles.
  assume_role_policy   = data.aws_iam_policy_document.service_assume["ecr_template"].json
  permissions_boundary = var.iam_permissions_boundary_arn
  tags                 = local.component_tags["identity"]
}

data "aws_iam_policy_document" "ecr_template" {
  count = local.mirror_enabled ? 1 : 0

  statement {
    actions   = ["ecr:CreateRepository", "ecr:ReplicateImage", "ecr:TagResource"]
    resources = local.mirror_repository_arns
  }
}

resource "aws_iam_role_policy" "ecr_template" {
  count  = local.mirror_enabled ? 1 : 0
  name   = "ecr-repository-creation"
  role   = aws_iam_role.ecr_template[0].id
  policy = data.aws_iam_policy_document.ecr_template[0].json
}

resource "aws_ecr_repository_creation_template" "mirror" {
  for_each = local.mirrors

  custom_role_arn = aws_iam_role.ecr_template[0].arn

  prefix               = each.value.prefix
  description          = "Pull-through cache of ${each.value.upstream} for ${var.name}"
  applied_for          = ["PULL_THROUGH_CACHE"]
  image_tag_mutability = "MUTABLE"
  resource_tags        = local.component_tags["registry-mirrors"]

  encryption_configuration {
    encryption_type = "AES256"
  }

  depends_on = [aws_iam_role_policy.ecr_template]
}

# The nodes create the cached repositories at the first pull.
data "aws_iam_policy_document" "node_mirror" {
  count = local.mirror_enabled ? 1 : 0

  statement {
    actions   = ["ecr:BatchImportUpstreamImage", "ecr:CreateRepository", "ecr:TagResource"]
    resources = local.mirror_repository_arns
  }
}

resource "aws_iam_role_policy" "node_mirror" {
  count  = local.mirror_enabled ? 1 : 0
  name   = "registry-mirrors"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node_mirror[0].json
}
