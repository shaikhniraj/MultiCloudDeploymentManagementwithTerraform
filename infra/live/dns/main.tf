# -----------------------------------------------------------------------------
# File:    infra/live/dns/main.tf
# Author:  Niraj Shaikh
# Created: 2026-12-22
# -----------------------------------------------------------------------------

# DNS failover: app.<domain> answers from AWS, then Azure, then Google Cloud.

terraform {
  required_version = ">=1.10"
  backend "s3" {
    key          = "dns/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws",
      version = "~>6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = { project = "cloudcart",
    managed = "terraform" }
  }
}

variable "domain" {
  type        = string
  description = "The domain for cloud cart project, cloudcarts.shop"
}

variable "aws_lb_hostname" {
  type        = string
  description = "Output from aws-up.ps1 (url of cluster)"
}

variable "azure_ip" {
  type        = string
  description = "Last line of azure-up.ps1 (url of cluster)"
}

variable "gcp_ip" {
  type        = string
  description = "Last line of gcp-up.ps1"
}

locals {
  health_path = "/api/products/categories" # needs the catalogue service AND the database
  app         = "app.${var.domain}"
  standby     = "standby.${var.domain}"
}


resource "aws_route53_zone" "main" {
  name = var.domain

}

# ---------- one health check per cloud ----------

resource "aws_route53_health_check" "aws" {
  fqdn              = var.aws_lb_hostname
  port              = 80
  type              = "HTTP"
  resource_path     = local.health_path
  request_interval  = 30
  failure_threshold = 3 # unhealthy after 3 failures, about 90 seconds
  tags              = { Name = "cloudcart-aws" }

}

resource "aws_route53_health_check" "standby" {
  for_each          = { azure = var.azure_ip, gcp = var.gcp_ip } # checking stanby clusters health checks
  ip_address        = each.value
  port              = 80
  type              = "HTTP"
  resource_path     = local.health_path
  request_interval  = 30
  failure_threshold = 3
  tags              = { Name = "cloudcart-${each.key}" }
}

# ---------- app.<domain>: AWS first, otherwise the standby name ----------

data "aws_elb_hosted_zone_id" "main" {} # the zone of AWS's own load balancer names in this region

resource "aws_route53_record" "app_primary" {
  zone_id         = aws_route53_zone.main.zone_id
  name            = local.app
  type            = "A"
  set_identifier  = "aws"
  health_check_id = aws_route53_health_check.aws.id
  failover_routing_policy {
    type = "PRIMARY"
  }
  alias {
    name                   = var.aws_lb_hostname
    zone_id                = data.aws_elb_hosted_zone_id.main.id
    evaluate_target_health = false # our own healthcheck decides 
  }
}

resource "aws_route53_record" "app_secondary" {
  zone_id        = aws_route53_zone.main.zone_id
  name           = local.app
  type           = "A"
  set_identifier = "standby"
  failover_routing_policy {
    type = "SECONDARY"
  }
  alias {
    name                   = local.standby
    zone_id                = aws_route53_zone.main.zone_id
    evaluate_target_health = true # follows the health of the two records below
  }
  depends_on = [aws_route53_record.standby]
}

# ---------- standby.<domain>: Azure first, otherwise Google Cloud ----------
resource "aws_route53_record" "standby" {
  for_each = {
    azure = { ip = var.azure_ip, role = "PRIMARY" }
    gcp   = { ip = var.gcp_ip, role = "SECONDARY" }
  }
  zone_id         = aws_route53_zone.main.zone_id
  name            = local.standby
  type            = "A"
  ttl             = 60
  records         = [each.value.ip]
  set_identifier  = each.key
  health_check_id = aws_route53_health_check.standby[each.key].id
  failover_routing_policy {
    type = each.value.role
  }
}

output "name_servers" {
  value = aws_route53_zone.main.name_servers
}


