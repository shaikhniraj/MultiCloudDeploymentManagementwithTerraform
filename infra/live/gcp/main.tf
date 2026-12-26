
# CloudCart GCP infrastructure
# Task A: Billing budget and remote state configuration

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }

  # Shared AWS S3 remote state backend
  backend "s3" {
    key          = "gcp/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}

# --------------------------------------------------
# Input variables
# --------------------------------------------------

variable "project_id" {
  type        = string
  description = "Google Cloud project ID"
}

variable "billing_account" {
  type        = string
  description = "Google Cloud billing account ID"
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "zone" {
  type    = string
  default = "us-central1-a"
}

variable "currency" {
  type        = string
  description = "Billing account currency"
  default     = "USD"
}

variable "budget_units" {
  type        = string
  description = "Monthly budget in billing account currency"
  default     = "30"
}

# --------------------------------------------------
# Google Cloud provider
# --------------------------------------------------

provider "google" {
  project = var.project_id
  region  = var.region

  billing_project       = var.project_id
  user_project_override = true
}

# Retrieve GCP project information
data "google_project" "this" {}

# --------------------------------------------------
# Monthly billing budget
# --------------------------------------------------

resource "google_billing_budget" "monthly" {
  billing_account = var.billing_account
  display_name    = "cloudcart-monthly"

  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
  }

  amount {
    specified_amount {
      currency_code = var.currency
      units         = var.budget_units
    }
  }

  threshold_rules {
    threshold_percent = 0.33
  }

  threshold_rules {
    threshold_percent = 0.66
  }

  threshold_rules {
    threshold_percent = 1.0
  }

  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "FORECASTED_SPEND"
  }
}

# --------------------------------------------------
# GKE Infrastructure Module
# --------------------------------------------------

module "gke" {
  source     = "../../modules/gcp-gke"
  project_id = var.project_id
  region     = var.region
  zone       = var.zone

  labels = {
    project = "cloudcart"
    managed = "terraform"
    cloud   = "gcp"
  }
}

# --------------------------------------------------
# GKE Cluster Outputs
# --------------------------------------------------

output "cluster_name" {
  description = "Name of the CloudCart GKE cluster"
  value       = module.gke.cluster_name
}

output "zone" {
  description = "GKE cluster deployment zone"
  value       = module.gke.zone
}
