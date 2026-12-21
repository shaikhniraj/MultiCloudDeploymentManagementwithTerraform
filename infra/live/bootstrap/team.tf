# -----------------------------------------------------------------------------
# File:    infra/live/bootstrap/team.tf
# Author:  Niraj Shaikh
# Created: 2026-12-20
# -----------------------------------------------------------------------------
# One AWS user per teammate. Each can use only one folder of the state bucket.
locals {
  teammates = toset(["azure", "gcp", "ops"])
}

resource "aws_iam_user" "state" {
  for_each = local.teammates
  name     = "cloudcart-state-${each.key}"
}

resource "aws_iam_user_policy" "state" {
  for_each = local.teammates
  name     = "state-access"
  user     = aws_iam_user.state[each.key].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # List only their own folder. Terraform also lists "env:/" during init.
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = aws_s3_bucket.state.arn
        Condition = { StringLike = { "s3:prefix" = ["${each.key}/*", "env:/*"] } }
      },
      {
        # Read and write their own state file.
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${aws_s3_bucket.state.arn}/${each.key}/terraform.tfstate"
      },
      {
        # Take and release the lock. Only the lock file can be deleted.
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.state.arn}/${each.key}/terraform.tfstate.tflock"
      }
    ]
  })
}