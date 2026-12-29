
# GKE module outputs

output "cluster_name" {
  description = "Name of the GKE cluster"
  value       = google_container_cluster.this.name
}

output "zone" {
  description = "Zone where the GKE cluster is deployed"
  value       = var.zone
}
