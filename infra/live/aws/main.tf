# -----------------------------------------------------------------------------
# File:    infra/live/aws/main.tf
# Author:  Niraj Shaikh
# Created: 2026-12-18
# -----------------------------------------------------------------------------
# AWS environment: the network now, the EKS cluster later.

# Settings for Terraform itself.
terraform {
  required_version = ">= 1.10.0" # 1.10 added S3 state locking
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }

  #Remote state in bootstrap bucket
  # The bucket name is given at "terraform init" with -backend-config.
  backend "s3" {
    key          = "aws/terraform.tfstate" # path of this state file in the bucket
    region       = "us-east-1"             # region of the bucket
    use_lockfile = true                    # stops two applies running at once
    encrypt      = true                    # store the state encrypted
  }
}

# How Terraform connects to AWS.
provider "aws" {
  region = "us-east-1"
  default_tags { # labels added to every resource automatically
    tags = {
      project = "cloudcart"
      managed = "terraform"
    }
  }
}
# Official community module: a VPC is ~20 resources, and this one is well tested.
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0" # any 6.x, but not 7

  name = "cloudcart-aws"
  cidr = "10.0.0.0/16" # private address range of the whole network

  # Two availability zones (separate data centres); EKS needs at least two.
  azs            = ["us-east-1a", "us-east-1b"]
  public_subnets = ["10.0.1.0/24", "10.0.2.0/24"] # one subnet per zone

  # No private subnets and no NAT gateway: this is what saves about $1 a day.
  enable_nat_gateway      = false
  map_public_ip_on_launch = true # servers here get a public IP address

  # Lets Kubernetes put internet-facing load balancers in these subnets.
  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
}

# Printed after apply, and usable by later code.
output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnets
}
