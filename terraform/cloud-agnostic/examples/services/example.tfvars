# Example values of the administrator (the person who installs Platforma): the
# input backend_service of platforma-tf-services.
# All names are placeholders. The namespace has these Secrets before the apply:
#   platforma-license         (key MI_LICENSE)
#   platforma-master-secret   (key master-secret)
#   platforma-users           (key htpasswd; bcrypt: htpasswd -nB <user>)
# The commands that create them are on https://docs.platforma.bio/security-secrets/.
# This file is a template in git. Copy it to experiment.tfvars, and change the copy.

backend_service = {
  jobs = {
    # max_attempts: the number of runs of one job, the first run included.
    # warmup_timeout: the time for all pods of a job to become ready.
    # gpu_timeout: the time for a GPU job to get a GPU node. It must be lower
    # than warmup_timeout.
    # default_time_limit: how long a job may run when its block sets no time
    # limit. "0" means no default limit.
    scheduling = { max_attempts = 3, warmup_timeout = "30m", gpu_timeout = "10m", default_time_limit = "30h" }
  }

  secrets = {
    license       = { name = "platforma-license", key = "MI_LICENSE" }
    master_secret = { name = "platforma-master-secret", key = "master-secret" }
  }

  volumes = {
    database  = { size = "50Gi" }
    workspace = { size = "1Ti" }
  }

  # The backend reads this S3 bucket with its cloud identity (no Secret). The
  # root `cloud` must give it read rights: see
  # https://docs.platforma.bio/security-data-library-access/. On GCP, remove the
  # library or use a gcs bucket.
  data_libraries = [
    {
      id   = "demo"
      name = "Demo data"
      s3   = { bucket = "example-demo-library", region = "eu-central-1" }
    },
  ]

  auth = {
    providers = [
      {
        name        = "local"
        title       = "Local password"
        htpasswd    = { secret = { name = "platforma-users", key = "htpasswd" } }
        admin_users = ["admin"]
      },
    ]
  }
}
