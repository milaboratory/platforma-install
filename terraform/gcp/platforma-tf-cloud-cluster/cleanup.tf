# =============================================================================
# Destroy-time cleanup
# =============================================================================
# The Gateway and its namespace depend on this resource, so Terraform destroys
# them first. The Gateway has a finalizer of the GKE Gateway controller: its
# delete ends when the controller has deleted the load balancer. Then this
# provisioner waits until no forwarding rule uses the static address. It
# deletes what the controllers leave in the network of the installation:
# network endpoint groups and the firewall rules of the Gateway controller.
# They would block the destroy of the network in the root "cloud".
#
# The resource always exists, and destroy_cleanup.enabled is in its input.
# Thus a change of enabled does not destroy the resource and does not run the
# script.
# =============================================================================

resource "terraform_data" "destroy_cleanup" {
  input = {
    enabled         = module.inputs.destroy_cleanup.enabled
    timeout_seconds = module.inputs.destroy_cleanup.timeout_seconds
    project_id      = local.infra.project_id
    zone            = local.infra.zone
    network         = local.infra.network.name
    address         = local.gateway_infra.address
    script          = "${path.module}/scripts/destroy-cleanup.sh"
  }

  provisioner "local-exec" {
    when    = destroy
    command = self.output.enabled ? "bash '${self.output.script}'" : "echo 'destroy cleanup is off'"
    environment = {
      PROJECT_ID      = self.output.project_id
      ZONE            = self.output.zone
      NETWORK         = self.output.network
      ADDRESS         = self.output.address
      TIMEOUT_SECONDS = tostring(self.output.timeout_seconds)
    }
  }
}
