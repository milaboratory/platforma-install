# The default time limit of a job. The test runs offline: a mock provider
# replaces Helm. Run it with `tofu test` in the module directory.

mock_provider "helm" {}

variables {
  infrastructure = {
    contract_version = 1
    jobs = {
      max_request     = { cpu = 15, memory = "60Gi" }
      service_account = { name = "platforma-jobs" }
    }
    backend = {
      service_account = { name = "platforma-backend" }
    }
    primary_storage = {
      s3 = { bucket = "platforma-test", region = "eu-central-1" }
    }
  }
  backend_service = {
    secrets = {
      license       = { name = "platforma-license", key = "MI_LICENSE" }
      master_secret = { name = "platforma-master-secret", key = "master-secret" }
    }
    auth = {
      providers = [{
        name        = "local"
        title       = "Local password"
        htpasswd    = { secret = { name = "platforma-users", key = "htpasswd" } }
        admin_users = ["admin"]
      }]
    }
  }
}

run "default_time_limit_default" {
  command = plan

  assert {
    condition     = yamldecode(output.chart_values).jobs.scheduling.defaultTimeLimit == "30h"
    error_message = "Without a value of the administrator, a job of a block without its own time limit stops after 30h."
  }
}

run "default_time_limit_off" {
  command = plan

  variables {
    backend_service = {
      secrets = {
        license       = { name = "platforma-license", key = "MI_LICENSE" }
        master_secret = { name = "platforma-master-secret", key = "master-secret" }
      }
      auth = {
        providers = [{
          name        = "local"
          title       = "Local password"
          htpasswd    = { secret = { name = "platforma-users", key = "htpasswd" } }
          admin_users = ["admin"]
        }]
      }
      jobs = { scheduling = { default_time_limit = "0" } }
    }
  }

  assert {
    condition     = yamldecode(output.chart_values).jobs.scheduling.defaultTimeLimit == "0"
    error_message = "default_time_limit = \"0\" turns the default time limit off."
  }
}
