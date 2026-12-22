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
  description = "The domain for the CloudCart project"
  default     = "cloudcarts.shop"
}

# scripts/dns-update.ps1 fills in the addresses. Empty = this cloud has no cluster yet.
variable "aws_lb_hostname" {
  type        = string
  description = "Host name of the AWS load balancer"
  default     = ""
}

variable "azure_ip" {
  type        = string
  description = "Public IP of the Azure cluster"
  default     = ""
}

variable "gcp_ip" {
  type        = string
  description = "Public IP of the Google Cloud cluster"
  default     = ""
}

variable "hold_aws" {
  type        = bool
  description = "true keeps users away from AWS during a takeover"
  default     = false
}

locals {
  health_path = "/api/products/categories" # needs the catalogue service AND the database
  app         = "app.${var.domain}"
  standby     = "standby.${var.domain}"

  # Only the standby clouds that have an address.
  standby_ips = { for cloud, ip in { azure = var.azure_ip, gcp = var.gcp_ip } : cloud => ip if ip != "" }
}


resource "aws_route53_zone" "main" {
  name = var.domain
  lifecycle {
    prevent_destroy = true # a new zone gets other name servers; remove this only for the final clean-up
  }
}

# ---------- one health check per cloud ----------

resource "aws_route53_health_check" "aws" {
  count             = var.aws_lb_hostname != "" ? 1 : 0
  fqdn              = var.aws_lb_hostname
  port              = var.hold_aws ? 81 : 80 # nothing listens on 81, so the check fails on purpose
  type              = "HTTP"
  resource_path     = local.health_path
  request_interval  = 30
  failure_threshold = 3 # unhealthy after 3 failures, about 90 seconds
  tags              = { Name = "cloudcart-aws" }

}

resource "aws_route53_health_check" "standby" {
  for_each          = local.standby_ips # one check per standby cluster
  ip_address        = each.value
  port              = 80
  type              = "HTTP"
  resource_path     = local.health_path
  request_interval  = 30
  failure_threshold = 3
  tags              = { Name = "cloudcart-${each.key}" }
  lifecycle {
    create_before_destroy = true # a new address needs a new check; make it before the old one goes
  }
}

# ---------- app.<domain>: AWS first, otherwise the standby name ----------

data "aws_elb_hosted_zone_id" "main" {} # the zone of AWS's own load balancer names in this region

resource "aws_route53_record" "app_primary" {
  count           = var.aws_lb_hostname != "" ? 1 : 0
  zone_id         = aws_route53_zone.main.zone_id
  name            = local.app
  type            = "A"
  set_identifier  = "aws"
  health_check_id = aws_route53_health_check.aws[0].id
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
  count          = length(local.standby_ips) > 0 ? 1 : 0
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
  for_each        = local.standby_ips
  zone_id         = aws_route53_zone.main.zone_id
  name            = local.standby
  type            = "A"
  ttl             = 60
  records         = [each.value]
  set_identifier  = each.key
  health_check_id = aws_route53_health_check.standby[each.key].id
  failover_routing_policy {
    type = each.key == "azure" ? "PRIMARY" : "SECONDARY"
  }
}

output "name_servers" {
  value = aws_route53_zone.main.name_servers
}

# dns-update.ps1 reads these, so that it changes one cloud and keeps the others.
output "settings" {
  value = {
    aws_lb_hostname = var.aws_lb_hostname
    azure_ip        = var.azure_ip
    gcp_ip          = var.gcp_ip
    hold_aws        = var.hold_aws
  }
}
