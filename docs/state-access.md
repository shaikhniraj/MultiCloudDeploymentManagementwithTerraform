# Shared Terraform state in S3

All Terraform state is kept in one S3 bucket. Each teammate gets an AWS access key that can use only their own state file, and nothing else in the AWS account.

| Person | State file (key) | IAM user |
|---|---|---|
| `shaikhniraj` | `aws/terraform.tfstate` | own admin user |
| `sachindew077-byte` | `azure/terraform.tfstate` | `cloudcart-state-azure` |
| `mahidev0` | `gcp/terraform.tfstate` | `cloudcart-state-gcp` |
| `brainstorm8mueen` | `ops/terraform.tfstate` | `cloudcart-state-ops` |

This repository is public. Never commit an access key, the bucket name (it contains the AWS account ID) or a state file.

## Part 1: create the access (project owner, once)

Create `infra/live/bootstrap/team.tf`:

```hcl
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
```

Apply it:

```powershell
terraform -chdir=infra/live/bootstrap plan
```

```powershell
terraform -chdir=infra/live/bootstrap apply
```

The plan should add 6 resources (3 users and 3 policies) and change or destroy nothing.

Create one key for each user. Keys are made with the AWS CLI, not Terraform, so that the secrets are not written into a state file.

```powershell
aws iam create-access-key --user-name cloudcart-state-azure
```

```powershell
aws iam create-access-key --user-name cloudcart-state-gcp
```

```powershell
aws iam create-access-key --user-name cloudcart-state-ops
```

The secret is shown only once. Send each person their own `AccessKeyId`, `SecretAccessKey` and the bucket name privately, not in GitHub or a group chat.

## Part 2: use the state (teammates)

1. Install Terraform 1.10 or newer and the AWS CLI. You do not need an AWS account.

2. Save your key under its own profile name. Enter `us-east-1` as the region and `json` as the output format.

   ```powershell
   aws configure --profile cloudcart-state
   ```

3. Add this inside the `terraform` block in your folder. The example is for Azure; use `gcp/` or `ops/` for the others.

   ```hcl
   backend "s3" {
     key          = "azure/terraform.tfstate" # your own file only
     region       = "us-east-1"
     use_lockfile = true # stops two applies running at once
     encrypt      = true
   }
   ```

4. Start Terraform, replacing `BUCKET_NAME` with the name you were sent:

   ```powershell
   terraform init -backend-config="bucket=BUCKET_NAME" -backend-config="profile=cloudcart-state"
   ```

5. Use `terraform plan`, `apply` and `destroy` as usual. The state is read from and saved to S3 automatically.

## Check that it works

- `terraform init` ends with "successfully initialized".
- After the first `apply`, this lists your state file:

  ```powershell
  aws s3 ls s3://BUCKET_NAME/azure/ --profile cloudcart-state
  ```

- This must fail with "Access Denied":

  ```powershell
  aws s3 ls s3://BUCKET_NAME/aws/ --profile cloudcart-state
  ```

## Problems

| Message | What to do |
|---|---|
| Access Denied during `init` | Check the `key` starts with your own folder and the profile name is correct |
| Error acquiring the state lock | Another run is in progress. Wait for it to finish. Use `terraform force-unlock` only if you are sure nothing is running |

## Lost keys and clean-up

If a key is exposed, tell the project owner at once. The owner deletes it and makes a new one:

```powershell
aws iam delete-access-key --user-name cloudcart-state-azure --access-key-id KEY_ID
```

After submission, delete all three keys, then remove `team.tf` and apply again.
