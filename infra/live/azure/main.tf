
# Azure: the budget alert and (from task B) the AKS cluster.
# The backup storage is NOT here: brainstorm8mueen owns it.

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }

  # State lives in the shared S3 bucket.
  # The bucket name is supplied separately during terraform init.
  backend "s3" {
    key          = "azure/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}

# Connect to Azure using your az login session.
provider "azurerm" {
  features {}
}

# ---------- inputs ----------

variable "location" {
  type        = string
  description = "Azure region."
  default     = "centralindia"
}

variable "alert_email" {
  type        = string
  description = "Email address that receives budget alerts"
}

variable "budget_amount" {
  type        = number
  description = "Monthly budget in your billing currency"
  default     = 30
}

# ---------- budget ----------

data "azurerm_subscription" "current" {}

resource "azurerm_consumption_budget_subscription" "monthly" {
  name            = "cloudcart-monthly"
  subscription_id = data.azurerm_subscription.current.id
  amount          = var.budget_amount
  time_grain      = "Monthly"

  time_period {
    start_date = "2026-12-01T00:00:00Z"
  }

  dynamic "notification" {
    for_each = [33, 66, 100]

    content {
      enabled        = true
      threshold      = notification.value
      operator       = "GreaterThan"
      threshold_type = "Actual"
      contact_emails = [var.alert_email]
    }
  }

  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = [var.alert_email]
  }

  # Azure may rewrite the end date.
  lifecycle {
    ignore_changes = [time_period]
  }
}
# AKS module configuration
variable "spot_node_count" {
  type    = number
  default = 0
}

variable "system_node_count" {
  type    = number
  default = 2
}

variable "ops_user_object_id" {
  type        = string
  description = "Object ID of the operations user"
  default     = ""
}

module "aks" {
  source = "../../modules/azure-aks"

  location           = var.location
  spot_node_count    = var.spot_node_count
  system_node_count  = var.system_node_count
  ops_user_object_id = var.ops_user_object_id

  tags = {
    project = "cloudcart"
    managed = "terraform"
    cloud   = "azure"
  }
}

output "resource_group_name" {
  value = module.aks.resource_group_name
}

output "cluster_name" {
  value = module.aks.cluster_name
}