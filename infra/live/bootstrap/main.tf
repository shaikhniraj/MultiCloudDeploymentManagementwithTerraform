# -----------------------------------------------------------------------------
# File:    infra/live/bootstrap/main.tf
# Author:  Niraj Shaikh
# Created: 2026-12-18
# -----------------------------------------------------------------------------
# Bootstrap: run once. Creates the bucket that stores Terraform state for the
# other folders, plus the budget alert. Its own state stays on your laptop.

# Settings for Terraform itself.
terraform {
    required_version = ">= 1.5.0" # oldest Terraform version allowed to run this
    required_providers {
        aws = {
            source = "hashicorp/aws" # where the AWS plugin is downloaded from
            version = ">= 6.0"       # version 6.0 or newer
        }
    }
}

# How Terraform connects to AWS.
provider "aws" {
    region = "us-east-1" # N. Virginia
    default_tags{        # labels added to every resource automatically
        tags= {
            project = "Cloudcart"
            managed = "terraform"
        }
    }
}

# "data" only reads information: here, the account you are logged in to.
data "aws_caller_identity" "current" {}

#Bucket name is globaly unique, so we will use the account ID to make it unique

# The S3 bucket that holds the state files.
resource "aws_s3_bucket" "state" {
    bucket = "cloudcart-terraform-state-${data.aws_caller_identity.current.account_id}"

}

# Keep old versions of each file, so a damaged state file can be restored.
resource "aws_s3_bucket_versioning" "state" {
    bucket = aws_s3_bucket.state.id # which bucket this setting belongs to
    versioning_configuration {
        status = "Enabled"
    }
}

# Encrypt everything stored in the bucket, because state can contain secrets.
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
    bucket = aws_s3_bucket.state.id
    rule {
        apply_server_side_encryption_by_default {
            sse_algorithm = "AES256" # encryption with keys managed by S3
        }
    }
}

# Block every way of making the bucket public.
resource "aws_s3_bucket_public_access_block" "state" {
    bucket = aws_s3_bucket.state.id
    block_public_acls       = true # reject new public access lists
    block_public_policy     = true # reject new public bucket policies
    ignore_public_acls      = true # ignore any public access lists that exist
    restrict_public_buckets = true # limit access even if a public policy exists
}

# Printed after apply: the bucket name, needed for "terraform init" elsewhere.
output "state_bucket" {
    value = aws_s3_bucket.state.bucket
}


# Input value. It is set in terraform.tfvars, which Git ignores.
variable "alert_email" {
    type = string
    description = "Email address that receives budget alerts"
}

# Monthly spending limit with email warnings. It warns; it does not stop spending.
resource "aws_budgets_budget" "monthly" {
  name = "cloudcart-monthly"
  budget_type = "COST"   # track money spent
  limit_amount = "5"
  limit_unit = "USD"
  time_unit = "MONTHLY"  # resets every month

#Email when budget exceeds 80% of the limit
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE" # 80 means 80%, not 80 dollars
    notification_type          = "ACTUAL"     # money already spent
    subscriber_email_addresses = [var.alert_email]
  }

  # Email when FORECAST spend is predicted to pass 100% ($5).
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED" # AWS's estimate for the month
    subscriber_email_addresses = [var.alert_email]
  }
}


