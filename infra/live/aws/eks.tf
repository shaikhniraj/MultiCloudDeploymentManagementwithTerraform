# -----------------------------------------------------------------------------
# File:    infra/live/aws/eks.tf
# Author:  Niraj Shaikh
# Created: 2026-12-21
# -----------------------------------------------------------------------------
# The EKS cluster: two small Spot nodes in the public subnets.

variable "ops_principal_arn" {
  type        = string
  default     = "" # empty no access for operations
  description = "ARN of the IAM user mueen-ops. Set in terraform.tfvars, which git ignores."
}

variable "enable_secrets_encryption" {
  type        = bool
  default     = false # on for the final demo: encrypts Kubernetes secrets with our own KMS key
  description = "Encrypt Kubernetes secrets with a customer-managed KMS key (about $1 a month)"
}

variable "enable_control_plane_logs" {
  type        = bool
  default     = false # on for the final demo: sends API and audit logs to CloudWatch
  description = "Send control-plane logs to CloudWatch (kept 3 days)"
}

variable "capacity_type" {
  type        = string
  default     = "SPOT" # cheap; switch to ON_DEMAND if Spot capacity is refused
  description = "SPOT or ON_DEMAND for the worker nodes"
  validation {
    condition     = contains(["SPOT", "ON_DEMAND"], var.capacity_type)
    error_message = "capacity_type must be SPOT or ON_DEMAND."
  }
}

# ----- the role that lets the storage driver creat disk -------
data "aws_iam_policy_document" "ebs_csi_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"] # EKS Pod Identity
    }
  }
}

resource "aws_iam_role" "ebs_csi" {
  name               = "cloudcart-aws-ebs-csi"
  assume_role_policy = data.aws_iam_policy_document.ebs_csi_assume.json
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2"
}


# ---------- the cluster ----------
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0" # 20.x does not work with AWS provider 6

  name               = "cloudcart-aws"
  kubernetes_version = "1.36" # must be in STANDARD support

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnets # no NAT gateway: nodes sit in public subnets

  endpoint_public_access                   = true
  enable_cluster_creator_admin_permissions = true # you can use kubectl without extra steps

  # Optional extras: switched on with -var, removed again by destroy.
  create_kms_key                  = var.enable_secrets_encryption
  kms_key_deletion_window_in_days = 7 # shortest allowed, so a destroyed key is gone quickly
  encryption_config               = var.enable_secrets_encryption ? { resources = ["secrets"] } : null

  enabled_log_types                      = var.enable_control_plane_logs ? ["api", "audit", "authenticator"] : []
  create_cloudwatch_log_group            = var.enable_control_plane_logs
  cloudwatch_log_group_retention_in_days = 3

  # The module installs no default add-ons: every one must be listed.
  addons = {
    vpc-cni                = { before_compute = true } # pod network, needed before the nodes
    eks-pod-identity-agent = { before_compute = true }
    kube-proxy             = {}
    coredns                = {}
    aws-ebs-csi-driver = { # disks for Postgres
      pod_identity_association = [{
        role_arn        = aws_iam_role.ebs_csi.arn
        service_account = "ebs-csi-controller-sa"
      }]
    }
  }

  eks_managed_node_groups = {
    spot = {
      capacity_type  = var.capacity_type
      instance_types = ["t3.medium", "t3a.medium"] # two types: Spot is refused less often
      min_size       = 2
      max_size       = 2
      desired_size   = 2
    }
  }

  # kubectl access for operations (Mueen). Whole cluster, because Prometheus has its own namespace.
  access_entries = {
    for name, arn in { ops = var.ops_principal_arn } : name => {
      principal_arn        = arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    } if arn != ""
  }
}

output "cluster_name" {
  value = module.eks.cluster_name
}