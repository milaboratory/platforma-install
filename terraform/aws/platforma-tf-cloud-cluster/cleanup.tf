# =============================================================================
# Destroy-time cleanup
# =============================================================================
# Destroy order:
#   helm_release.gateway -> terraform_data.destroy_cleanup -> the controllers.
# While the cleanup runs, the AWS Load Balancer Controller and external-dns
# still run and delete the load balancer and the records. Then the script
# removes what they leave. Without the cleanup, the left resources can block
# the destroy of the VPC and of the DNS zone in the root `cloud`.
#
# The resource always exists, and destroy_cleanup.enabled is in its input. The
# command reads the value from the state at destroy. Thus a change of enabled
# changes only the input: it does not destroy the resource, and it does not
# run the script while the Gateway still exists.
# =============================================================================

resource "terraform_data" "destroy_cleanup" {
  input = {
    enabled         = module.inputs.destroy_cleanup.enabled
    script          = "${path.module}/scripts/destroy-cleanup.sh"
    cluster         = local.cluster.name
    region          = local.region
    vpc_id          = local.infra.network.vpc_id
    zone_id         = local.dns_enabled ? local.infra.gateway.dns.zone_id : ""
    timeout_seconds = tostring(module.inputs.destroy_cleanup.timeout_seconds)
    aws_profile     = module.inputs.destroy_cleanup.aws_profile == null ? "" : module.inputs.destroy_cleanup.aws_profile
  }

  provisioner "local-exec" {
    when    = destroy
    command = self.output.enabled ? "bash '${self.output.script}'" : "echo 'destroy cleanup is off'"
    environment = {
      CLUSTER             = self.output.cluster
      REGION              = self.output.region
      VPC_ID              = self.output.vpc_id
      ZONE_ID             = self.output.zone_id
      TIMEOUT_SECONDS     = self.output.timeout_seconds
      CLEANUP_AWS_PROFILE = self.output.aws_profile
    }
  }

  depends_on = [
    helm_release.load_balancer_controller,
    helm_release.external_dns,
  ]
}
