# The repository of the backend image. The test runs offline: a mock provider
# replaces Helm. Run it with `tofu test` in the module directory.
# The order: the value of the administrator, then the cache of the backend
# image that the infrastructure gives, then the image of the Platforma release.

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

run "default_image" {
  command = plan

  assert {
    condition     = yamldecode(output.chart_values).backend.image.repository == "quay.io/milaboratories/platforma"
    error_message = "Without a cache and without a value of the administrator, the backend uses the image of the release."
  }
}

run "cache_of_the_infrastructure" {
  command = plan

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
      registries = { backend_image_repository = "123456789012.dkr.ecr.eu-central-1.amazonaws.com/quay/milaboratories/platforma" }
    }
  }

  assert {
    condition     = yamldecode(output.chart_values).backend.image.repository == "123456789012.dkr.ecr.eu-central-1.amazonaws.com/quay/milaboratories/platforma"
    error_message = "With a cache of the backend image, the backend uses the cache."
  }
}

run "value_of_the_administrator" {
  command = plan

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
      registries = { backend_image_repository = "123456789012.dkr.ecr.eu-central-1.amazonaws.com/quay/milaboratories/platforma" }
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
      backend = { image = { repository = "registry.example.com/platforma" } }
    }
  }

  assert {
    condition     = yamldecode(output.chart_values).backend.image.repository == "registry.example.com/platforma"
    error_message = "A value of the administrator has priority over the cache."
  }
}
