terraform {
    required_version = ">= 1.10.0"
    required_providers { 
        aws = { 
            source = "hashicorp/aws"
            version = ">= 6.0"
        }
    }

    #Remote state in bootstrap bucket 
    backend "s3" { 
            key = "aws/terraform.tfstate"
            region = "us-east-1"
            use_lockfile = true
            encrypt = true
        }
            }

            provider "aws" { 
                region = "us-east-1"
                default_tags{
                    tags= {
                        project = "cloudcart"
                        managed = "terraform"
                    }
                }
            }
    # Official community module: a VPC is ~20 resources, and this one is well tested.
    module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = "cloudcart-aws"
  cidr = "10.0.0.0/16"

  azs            = ["us-east-1a", "us-east-1b"]
  public_subnets = ["10.0.1.0/24", "10.0.2.0/24"]

  # No private subnets and no NAT gateway: this is what saves about $1 a day.
  enable_nat_gateway      = false
  map_public_ip_on_launch = true

  # Lets Kubernetes put internet-facing load balancers in these subnets.
  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnets
}