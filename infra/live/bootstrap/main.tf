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