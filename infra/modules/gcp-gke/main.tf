
# CloudCart GKE Infrastructure Module

terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
}

# 1. Custom VPC network
resource "google_compute_network" "this" {
  name                    = "${var.name}-vpc"
  project                 = var.project_id
  auto_create_subnetworks = false
}

# 2. Subnet for Kubernetes nodes
resource "google_compute_subnetwork" "nodes" {
  name          = "${var.name}-nodes"
  project       = var.project_id
  region        = var.region
  network       = google_compute_network.this.id
  ip_cidr_range = "10.30.0.0/24"
}

# 3. Dedicated GKE node service account
resource "google_service_account" "nodes" {
  project      = var.project_id
  account_id   = "${var.name}-nodes"
  display_name = "CloudCart GKE Node Service Account"
}

resource "google_project_iam_member" "nodes" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = "serviceAccount:${google_service_account.nodes.email}"
}

# 4. Zonal GKE cluster
resource "google_container_cluster" "this" {
  name     = var.name
  project  = var.project_id
  location = var.zone

  network    = google_compute_network.this.id
  subnetwork = google_compute_subnetwork.nodes.id

  remove_default_node_pool = true
  initial_node_count       = 1

  networking_mode = "VPC_NATIVE"

  ip_allocation_policy {}

  deletion_protection = false
  resource_labels     = var.labels

  # Temporary initial node pool
  node_config {
    machine_type    = var.machine_type
    disk_size_gb    = 30
    disk_type       = "pd-standard"
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
  }
  # Worker nodes are managed by the separate Spot node pool.
  lifecycle {
    ignore_changes = [node_config]
  }

  depends_on = [google_project_iam_member.nodes]
}

# 5. Separate Spot worker node pool
resource "google_container_node_pool" "spot" {
  name       = "spot"
  project    = var.project_id
  location   = var.zone
  cluster    = google_container_cluster.this.name
  node_count = var.node_count

  node_config {
    spot            = true
    machine_type    = var.machine_type
    disk_size_gb    = 30
    disk_type       = "pd-standard"
    labels          = var.labels
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
  }
}
