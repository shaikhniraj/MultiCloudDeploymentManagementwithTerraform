
# Input variables for the reusable GKE module

variable "name" {
  type        = string
  description = "GKE cluster name"
  default     = "cloudcart-gcp"
}

variable "project_id" {
  type        = string
  description = "Google Cloud project ID"
}

variable "region" {
  type        = string
  description = "Region of the network"
}

variable "zone" {
  type        = string
  description = "Zone of the GKE cluster"
}

variable "node_count" {
  type        = number
  description = "Number of worker nodes"
  default     = 2
}

variable "machine_type" {
  type        = string
  description = "GKE worker node machine type"
  default     = "e2-medium"
}

variable "labels" {
  type        = map(string)
  description = "Labels for supported GCP resources"
}
