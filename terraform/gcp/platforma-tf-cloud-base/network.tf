# =============================================================================
# Network
# =============================================================================
# The VPC of the installation. The nodes have private IP addresses only. Cloud
# NAT gives them access to the internet: the license server and the image
# registries. The firewall rules let the Google load balancers reach the
# backend pods.
# =============================================================================

locals {
  # The ports of the backend pod that the load balancers reach directly (NEG
  # endpoints): the gRPC port, which also answers the gRPC health check, and the
  # port of the HTTP health check.
  backend_grpc_port        = "6345"
  backend_http_health_port = "9090"
}

resource "google_compute_network" "this" {
  project                 = var.project_id
  name                    = var.name
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"

  depends_on = [google_project_service.this]
}

# The subnet of the nodes, with the secondary ranges of the pods and of the
# Kubernetes services.
resource "google_compute_subnetwork" "nodes" {
  project                  = var.project_id
  name                     = "${var.name}-nodes"
  region                   = var.region
  network                  = google_compute_network.this.id
  ip_cidr_range            = module.inputs.network.nodes_cidr
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = module.inputs.network.pods_cidr
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = module.inputs.network.services_cidr
  }
}

resource "google_compute_router" "this" {
  project = var.project_id
  name    = "${var.name}-router"
  region  = var.region
  network = google_compute_network.this.id
}

resource "google_compute_router_nat" "this" {
  project                            = var.project_id
  name                               = "${var.name}-nat"
  router                             = google_compute_router.this.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  # A job holds connections to the registries for a long time. So the NAT keeps
  # the mappings of idle TCP connections longer than the default. Some outbound
  # clients of the backend have no timeout: the NAT must not cut their idle
  # connections early.
  tcp_established_idle_timeout_sec    = 7200
  enable_endpoint_independent_mapping = false

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# The health checks of the Google load balancers come from these Google ranges.
# They reach the backend pods directly (NEG endpoints): the gRPC health check
# and the HTTP health check.
resource "google_compute_firewall" "lb_health_checks" {
  project       = var.project_id
  name          = "${var.name}-allow-lb-health-checks"
  network       = google_compute_network.this.id
  direction     = "INGRESS"
  source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
  target_tags   = [local.node_tag]

  allow {
    protocol = "tcp"
    ports    = [local.backend_grpc_port, local.backend_http_health_port]
  }
}

# The regional internal load balancer (gateway.scheme = internal) runs its
# proxies in a proxy-only subnet of the region. A VPC can have only one active
# proxy-only subnet in each region.
resource "google_compute_subnetwork" "proxy_only" {
  count = module.inputs.gateway.scheme == "internal" ? 1 : 0

  project       = var.project_id
  name          = "${var.name}-proxy-only"
  region        = var.region
  network       = google_compute_network.this.id
  ip_cidr_range = module.inputs.network.proxy_only_cidr
  purpose       = "REGIONAL_MANAGED_PROXY"
  role          = "ACTIVE"
}

# The proxies of the internal load balancer send the gRPC traffic to the
# backend pods (NEG endpoints). The health checks come from the ranges of
# lb_health_checks.
resource "google_compute_firewall" "lb_proxies" {
  count = module.inputs.gateway.scheme == "internal" ? 1 : 0

  project       = var.project_id
  name          = "${var.name}-allow-lb-proxies"
  network       = google_compute_network.this.id
  direction     = "INGRESS"
  source_ranges = [module.inputs.network.proxy_only_cidr]
  target_tags   = [local.node_tag]

  allow {
    protocol = "tcp"
    ports    = [local.backend_grpc_port]
  }
}
