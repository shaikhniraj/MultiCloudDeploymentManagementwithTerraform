# -----------------------------------------------------------------------------
# File:    infra/live/certificate/main.tf
# Author:  Niraj Shaikh
# Created: 2026-12-28
# -----------------------------------------------------------------------------
# One free certificate for app.cloudcarts.shop, used by all three clouds.
# It has its own state, because the DNS folder is applied only by dns-update.ps1.

terraform {
  required_version = ">= 1.10"
  backend "s3" {
    key          = "certificate/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = {
      project = "cloudcart"
      managed = "terraform"
    }
  }
}

variable "domain" {
  type        = string
  description = "The domain for the CloudCart project"
  default     = "cloudcarts.shop"
}

data "aws_route53_zone" "main" {
  name = var.domain
}

resource "aws_acm_certificate" "app" {
  domain_name       = "app.${var.domain}"
  validation_method = "DNS"
  options {
    export = "ENABLED" # lets us use the certificate outside AWS too
  }
  lifecycle {
    create_before_destroy = true
  }
}

# This record proves to AWS that we own the domain. Keep it: renewal needs it as well.
resource "aws_route53_record" "validation" {
  for_each = {
    for o in aws_acm_certificate.app.domain_validation_options : o.domain_name => o
  }
  zone_id = data.aws_route53_zone.main.zone_id
  name    = each.value.resource_record_name
  type    = each.value.resource_record_type
  records = [each.value.resource_record_value]
  ttl     = 300
}

# Waits until AWS has issued the certificate.
resource "aws_acm_certificate_validation" "app" {
  certificate_arn         = aws_acm_certificate.app.arn
  validation_record_fqdns = [for r in aws_route53_record.validation : r.fqdn]
}

output "certificate_arn" {
  value = aws_acm_certificate_validation.app.certificate_arn
}
