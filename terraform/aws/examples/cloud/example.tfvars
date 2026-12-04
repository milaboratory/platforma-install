# An example of the values of the root `cloud`: a small test installation. Few small nodes, job
# pools that scale from zero, no GPU nodes. Copy it to experiment.tfvars and change the values.
# A value that is not set here gets the default of platforma-tf-cloud-base.
# No secret values here.

region      = "eu-central-1"
aws_profile = null # null = the AWS credentials of the environment.
name        = "platforma"

tags = {
  owner   = "my-team"
  purpose = "platforma"
}

# api_allowed_cidrs: required, no default. The networks that can reach the API of the cluster.
# ["0.0.0.0/0"] = the API is open to the whole internet. We recommend only your own networks: the
# machines that run Terraform and kubectl, for example ["203.0.113.0/24"].
kubernetes = {
  version           = "1.35"
  api_allowed_cidrs = ["0.0.0.0/0"]
}

node_pools = {
  system = { instance_type = "t3.medium", min_size = 2, max_size = 2, desired_size = 2, boot_disk_size_gib = 30 }
  # zone: the zone of the database volume. The backend pod requests 7 CPU and 24 GiB:
  # m7i.2xlarge (8 vCPU, 32 GiB) gives it 7.2 CPU and 27 GiB. min_size = 0: the node starts only
  # with the backend pod.
  backend = { zone = "eu-central-1a", instance_type = "m7i.2xlarge", min_size = 0, max_size = 1, desired_size = 0, boot_disk_size_gib = 30 }
  # Each job pool has node groups of 2 or more instance types.
  ui = {
    node_groups = [
      { name = "ui-2c-4g", instance_type = "t3.medium", max_size = 1, boot_disk_size_gib = 30 },
      { name = "ui-2c-8g", instance_type = "t3.large", max_size = 1, boot_disk_size_gib = 30 },
    ]
  }
  batch = {
    node_groups = [
      { name = "batch-2c-8g", instance_type = "t3.large", max_size = 1, boot_disk_size_gib = 30 },
      { name = "batch-4c-16g", instance_type = "t3.xlarge", max_size = 1, boot_disk_size_gib = 30 },
    ]
    # The quota of the batch queue. Not set = max_size x allocatable of the node groups.
    # quota = { cpu = 6, memory_gib = 24 }
  }
  # GPU node groups of 2 instance types. gpu.type is not used on AWS: the instance type sets the
  # GPU (g6: NVIDIA L4, 24 GiB).
  # gpu = {
  #   node_groups = [
  #     { name = "gpu-l4-8c", instance_type = "g6.2xlarge", max_size = 1, gpu = { gpus_per_node = 1, gpu_memory_gib = 24 } },
  #     { name = "gpu-l4-16c", instance_type = "g6.4xlarge", max_size = 1, gpu = { gpus_per_node = 1, gpu_memory_gib = 24 } },
  #   ]
  # }
}

# The host of Platforma. The Desktop App connects to it.
hosts = ["platforma.example.com"]

# A zone that the module creates for the host: platforma.example.com. Its parent zone is
# example.com. Delegate the new zone from the parent zone before the full apply (see
# https://docs.platforma.bio/configuration-domain-and-tls/), or the certificate validation waits and no client can
# resolve the records. For an existing zone, use dns = { zone_id = "<zone ID>" }: then each host
# must be in that zone.
dns = { create_zone_name = "platforma.example.com" }

# One ACM certificate for all hosts, validated in the zone. The zone must be delegated. For
# existing ACM certificates: tls = { mode = "existing", certificates = ["<ARN>", ...] }.
tls = { mode = "managed" }

# The networks of the Desktop App users that can reach the Gateway. Narrow them to your networks.
gateway = { allowed_cidrs = ["0.0.0.0/0"] }

# A private entry point: the ALB is in the private subnets and has no public address. The users
# reach it through a VPN or another private connection to the VPC.
# gateway = { scheme = "internal", allowed_cidrs = ["10.0.0.0/8"] }

# Kept data of an earlier installation: the module uses these resources and does not create them.
# The database volume must be in the zone of node_pools.backend.zone.
# existing_storages = {
#   bucket          = "platforma-primary-storage"
#   workspace       = { file_system_id = "fs-0123456789abcdef0" }
#   database_volume = "vol-0123456789abcdef0"
# }

# The S3 buckets of the data libraries: the backend gets read rights on them. The example root
# services (example.tfvars) names the library bucket "example-demo-library". Give the same bucket
# here, or remove the library there. Not set = no data library.
data_libraries = [
  { bucket = "example-demo-library" },
]
