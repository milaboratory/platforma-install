# The Cloud Armor policy of the entry point (gateway.allowed_cidrs). The test
# runs offline: a mock provider replaces Google Cloud. Run it with
# `tofu test` in the module directory. The plans target only the two policy
# resources: the mock provider cannot give the computed blocks that the other
# outputs read (for example master_auth of the cluster).

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      name  = "projects/platforma-test/serviceAccounts/mock@platforma-test.iam.gserviceaccount.com"
      email = "mock@platforma-test.iam.gserviceaccount.com"
    }
  }

  override_data {
    target = data.google_compute_zones.region
    values = {
      names = ["europe-west3-a", "europe-west3-b", "europe-west3-c"]
    }
  }

  override_data {
    target = data.google_container_engine_versions.this
    values = {
      latest_master_version          = "1.36.1-gke.100"
      release_channel_latest_version = { REGULAR = "1.36.1-gke.100" }
    }
  }

  override_data {
    target = data.google_compute_machine_types.group
    values = {
      machine_types = [{
        name                             = "n4-standard-8"
        guest_cpus                       = 8
        memory_mb                        = 32768
        accelerators                     = []
        architecture                     = "X86_64"
        deprecated                       = []
        description                      = "8 vCPUs, 32 GB RAM"
        is_shared_cpus                   = false
        maximum_persistent_disks         = 128
        maximum_persistent_disks_size_gb = 263168
        self_link                        = "mock"
      }]
    }
  }

  override_resource {
    target = google_filestore_instance.workspace
    values = {
      networks = {
        ip_addresses = ["10.30.0.2"]
      }
    }
  }

  override_data {
    target = data.google_project.this
    values = {
      number = "123456789012"
    }
  }
}

variables {
  project_id = "platforma-test"
  region     = "europe-west3"
  zone       = "europe-west3-a"
  name       = "pl-test"
  hosts      = ["platforma.example.com"]
  tls        = { mode = "none" }
  kubernetes = { api_allowed_cidrs = ["203.0.113.0/24"] }
}

run "default_has_no_policy" {
  command = plan

  plan_options {
    target = [google_compute_security_policy.gateway, google_compute_region_security_policy.gateway]
  }

  assert {
    condition     = length(google_compute_security_policy.gateway) == 0 && length(google_compute_region_security_policy.gateway) == 0
    error_message = "The default allowed_cidrs [\"0.0.0.0/0\"] must create no Cloud Armor policy."
  }

}

run "external_restricted_has_global_policy" {
  command = plan

  plan_options {
    target = [google_compute_security_policy.gateway, google_compute_region_security_policy.gateway]
  }

  variables {
    gateway = { allowed_cidrs = [for i in range(12) : "198.51.100.${i}/32"] }
  }

  assert {
    condition     = length(google_compute_security_policy.gateway) == 1 && length(google_compute_region_security_policy.gateway) == 0
    error_message = "A restricted list with scheme external must create one global policy only."
  }

  assert {
    condition = (
      length(google_compute_security_policy.gateway[0].rule) == 3 &&
      length([for r in google_compute_security_policy.gateway[0].rule : r if r.action == "deny(403)" && r.priority == 2147483647]) == 1
    )
    error_message = "12 networks must give 2 allow rules (at most 10 ranges each) and one default deny rule."
  }

}

run "internal_restricted_has_regional_policy" {
  command = plan

  plan_options {
    target = [google_compute_security_policy.gateway, google_compute_region_security_policy.gateway]
  }

  variables {
    gateway = { scheme = "internal", allowed_cidrs = ["10.0.0.0/8"] }
  }

  assert {
    condition     = length(google_compute_region_security_policy.gateway) == 1 && length(google_compute_security_policy.gateway) == 0
    error_message = "A restricted list with scheme internal must create one regional policy only."
  }

  assert {
    condition     = google_compute_region_security_policy.gateway[0].region == "europe-west3" && length(google_compute_region_security_policy.gateway[0].rules) == 2
    error_message = "The regional policy must be in var.region, with one allow rule and one default deny rule."
  }

}

# The zone must be in the region: a validation of var.zone.
run "zone_outside_region_is_refused" {
  command = plan

  variables {
    zone = "europe-west1-b"
  }

  expect_failures = [var.zone]
}
