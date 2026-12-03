# An example of the values of the root "cloud". Copy it, and change the values.
# No secret values here.
project_id = "my-project"
region     = "europe-west1"
zone       = "europe-west1-b"
name       = "platforma"

labels = {
  owner   = "my-team"
  purpose = "platforma"
}

# The REGULAR channel with no automatic node upgrades (a maintenance exclusion), and the latest
# version of the channel. deletion_protection = false: a test that deletes all at the end.
# api_allowed_cidrs: required, no default. The networks that can reach the Kubernetes API.
# ["0.0.0.0/0"] = the API is open to the whole internet. We recommend only your own networks: the
# machines that run Terraform and kubectl, for example ["203.0.113.0/24"].
kubernetes = {
  release_channel     = "REGULAR"
  min_version         = "1.36"
  deletion_protection = false
  api_allowed_cidrs   = ["0.0.0.0/0"]
}

# Small pools. The job node groups and the backend pool scale from zero; no GPU nodes.
# Each job pool has node groups of 2 or more machine types. The job node groups use all zones of the
# region (job_zones = []).
# n4: Hyperdisk Balanced (database, logs and scratch volumes).
node_pools = {
  system  = { machine_type = "e2-standard-4", min_size = 1, max_size = 2 }
  backend = { machine_type = "n4-standard-8", min_size = 0, max_size = 1 }
  ui = {
    node_groups = [
      { name = "ui-2c-8g", machine_type = "n4-standard-2", max_size = 2 },
      { name = "ui-4c-16g", machine_type = "n4-standard-4", max_size = 1 },
    ]
  }
  batch = {
    node_groups = [
      { name = "batch-2c-8g", machine_type = "n4-standard-2", max_size = 2 },
      { name = "batch-4c-16g", machine_type = "n4-standard-4", max_size = 1 },
    ]
    # The quota of the batch queue. null = max_size x allocatable of the node groups.
    # quota = { cpu = 6, memory_gib = 24 }
  }
  # GPU node groups of 2 machine types, in the zones where the L4 GPU is. quota: the quota of the
  # gpu queue (null = max_size x allocatable).
  # gpu = {
  #   node_groups = [
  #     { name = "gpu-l4-8c", machine_type = "g2-standard-8", max_size = 1, gpu = { type = "nvidia-l4", gpus_per_node = 1, gpu_memory_gib = 24 } },
  #     { name = "gpu-l4-16c", machine_type = "g2-standard-16", max_size = 1, gpu = { type = "nvidia-l4", gpus_per_node = 1, gpu_memory_gib = 24 } },
  #   ]
  #   quota = { cpu = 20, memory_gib = 80, gpus = 2 }
  # }
}
job_zones = []

# The smallest Filestore tier: BASIC_HDD, 1 TiB. Deletion protection is for ZONAL and REGIONAL only.
workspace = {
  tier         = "BASIC_HDD"
  capacity_gib = 1024
}

# The host of Platforma. The Gateway gets one listener for it.
hosts = ["platforma.example.com"]

# An existing global Compute Engine SSL certificate for the host (made outside Terraform: no key in
# the state). Or tls = { mode = "managed" } (the default) with dns = { managed_zone = "..." }.
tls = {
  mode         = "existing"
  certificates = ["platforma-example-cert"]
}

# The networks of the users that can reach the entry point. The default ["0.0.0.0/0"] = all
# addresses, and no Cloud Armor policy. A list without 0.0.0.0/0 adds a Cloud Armor policy that
# refuses all other addresses with HTTP 403 (for external and internal). A policy has a cost.
# gateway = { allowed_cidrs = ["203.0.113.0/24"] }

# A private entry point: a regional internal load balancer with a private address only. The users
# reach it through a VPN or another private connection to the VPC, in the region. The module adds a
# proxy-only subnet (network.proxy_only_cidr, default 10.24.0.0/23) and a firewall rule from it to
# the backend. TLS: a regional self-managed SSL certificate in the region (existing), or managed
# with a public DNS zone. The A record of the host points to the private address.
# gateway = { scheme = "internal" }
# network = { proxy_only_cidr = "10.24.0.0/23" }
# tls = {
#   mode         = "existing"
#   certificates = ["platforma-example-regional-cert"]
# }
# dns = { managed_zone = "example-com" }

# Kept data of an earlier installation: the module uses these resources and does not create them.
# null keys: the module creates the resource.
# existing_storages = {
#   bucket          = "platforma-primary-123456789012"
#   workspace       = { ip_address = "10.30.0.2", share_name = "workspace", capacity_gib = 1024 }
#   database_volume = "platforma-database"
# }

# Buckets of the data libraries: the backend gets read rights on them.
data_libraries = []

node_service_account = { grant_project_roles = true }

# Both image caches (Artifact Registry remote repositories) are on:
#   - software: the jobs pull their images through it (the root cluster passes its path on);
#   - backend: to pull the backend image through it, set backend_service.backend.image.repository
#     of the root services to platforma_infrastructure.registries.backend_image_repository.
# enabled = false turns a cache off.
registry_mirrors = {
  software          = { enabled = true }
  backend           = { enabled = true }
  grant_node_access = true
}

# The registries of the backend. null: the jobs pull the software images of the public blocks
# through the software cache, and the backend uses no other registries.
# registries = {
#   trusted_docker_registries = ["registry.example.com"]
# }
