terraform {
    required_version = ">= 1.5.0"
    required_providers {
        aws = {
            source = "hashicorp/aws"
            version = ">= 6.0"
        }
    }
}

provider "aws" { 
    region = "us-east-1"
    default_tags{
        tags= {
            project = "Cloudcart"
            managed = "terraform"
        }
    }
}

data "aws_caller_identity" "current" {}

#Bucket name is globaly unique, so we will use the account ID to make it unique

resource "aws_s3_bucket" "state" {
    bucket = "cloudcart-terraform-state-${data.aws_caller_identity.current.account_id}"

}

resource "aws_s3_bucket_versioning" "state" {
    bucket = aws_s3_bucket.state.id
    versioning_configuration {
        status = "Enabled"
    }   
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
    bucket = aws_s3_bucket.state.id 
    rule {
        apply_server_side_encryption_by_default {
            sse_algorithm = "AES256"
        }
    }
}

resource "aws_s3_bucket_public_access_block" "state" {
    bucket = aws_s3_bucket.state.id
    block_public_acls       = true
    block_public_policy     = true
    ignore_public_acls      = true
    restrict_public_buckets = true
}

output "state_bucket" {
    value = aws_s3_bucket.state.bucket
}


variable "alert_email" { 
    type = string
    description = "Email address that receives budget alerts"
}

resource "aws_budgets_budget" "monthly" {
  name = "cloudcart-monthly"
  budget_type = "COST"
  limit_amount = "5"
  limit_unit = "USD"
  time_unit = "MONTHLY"

#Email when budget exceeds 80% of the limit
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  # Email when FORECAST spend is predicted to pass 100% ($5).
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}


