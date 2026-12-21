# Guide for `mahidev0`: Google Cloud (GKE, budget, app on GKE, standby restore)

You build the Google Cloud side of CloudCart: a small Kubernetes cluster (GKE), a budget alert, the app running on the cluster, start and destroy scripts, and later a standby database restored from the backups. The backups themselves are not yours: `brainstorm8mueen` owns all three backup buckets (including the Cloud Storage bucket) and the backup job. Your part is to give them controlled access to your Google Cloud project and your cluster (task A, part 2). Read [team-plan.md](../team-plan.md) and [state-access.md](../state-access.md) first. This guide gives every command and the code. Type the code yourself instead of pasting: you will understand it, and you will be asked about it in the viva.

The code and commands were checked on 21 December against the official documentation; the Terraform passes `terraform validate`. Nothing was run in a real Google Cloud project, so read every plan before you apply it. Where something depends on your own account, the guide gives a check. Tell `shaikhniraj` if the guide is wrong.

## 0. Overview

| Task | What | Done when |
|---|---|---|
| A | Project, tools, budget in code; give `brainstorm8mueen` access | Budget exists; Mueen can create a bucket in your project |
| B | GKE cluster with Terraform (destroyed at the end of every session) | `kubectl get nodes` shows nodes `Ready` |
| C | CloudCart on GKE | Web page opens; smoke test passes (after Niraj's routing is ready) |
| D | Start and destroy scripts | `gcp-down.ps1` leaves nothing running in the console |
| E | Standby restore (disaster recovery phase 1), run with Mueen | Row counts on GKE match the AWS database after a restore |

Branch: `feat/gcp-gke`. Use one pull request per task if you can (extra branches `feat/gcp-gke-2`, ...): small pull requests are reviewed faster.

### Where files go

```
infra/live/gcp/             your Terraform: budget + the cluster module call   (state key gcp/terraform.tfstate)
infra/modules/gcp-gke/      the reusable cluster module
charts/cloudcart/values-gcp.yaml
scripts/gcp-up.ps1
scripts/gcp-down.ps1
docs/runbooks/gcp-standby-restore.md
```

You do **not** create a bucket or a backup service account. `brainstorm8mueen` creates them in your project with the access you give them (task A, part 2). Your Terraform state is one file (`gcp/terraform.tfstate`) holding the budget and the cluster. Because the budget must survive when you destroy the cluster at the end of a session, the destroy script removes only the cluster (`terraform destroy "-target=module.gke"`). Terraform warns that `-target` is for special cases; here it is deliberate.

### Rules (from the team plan)

- Destroy your cluster at the end of every working session.
- Your cloud account is yours. Never share a password.
- The repository is public. Never commit a key, token, password, project or billing account ID, the state bucket name, `*.tfvars`, `*-key.json`, kubeconfig or `*.local.yaml` files. If you commit one by mistake, tell `shaikhniraj` at once: a leaked key must be deleted, not just removed from Git.
- If you are stuck for more than two hours, send a message.
- Run every command from the **root folder of the repository**, in PowerShell.
- Keep the quotes in `"-target=module.gke"` and `"-chdir=$tf"`. Without them PowerShell splits the first at the dot and passes the second as the literal text `$tf`.

## 1. Day-by-day timeline

| Date | You do | You need from others |
|---|---|---|
| 21-22 Dec | Task A: project, tools, budget, access for Mueen. Start task B: module and cluster code, `terraform plan` | State access key from Niraj. Mueen's Google account email (privately) |
| 22 Dec | Chart merged to `main` (Niraj). Read `charts/cloudcart` | Chart on `main` |
| 23-24 Dec | Finish task B: `apply`, check nodes. Task C: deploy the chart | Nothing new: the chart's key names are fixed (task C) |
| 24 Dec | Mueen's access to your project and cluster works | Mueen creates the bucket (24 Dec) |
| 25-26 Dec | Public URL and smoke test passing. Task D scripts | Traefik with its load balancer, part of the chart (25 Dec); Postgres as a StatefulSet on a volume (Niraj, 25-26 Dec, right after the catalog service) |
| 26-27 Dec | Task E: standby restore with Mueen, runbook | `scripts/dr-restore.ps1` and dumps in the bucket (Mueen) |
| 28 Dec | Everyone: failover and restore tests, write down the times | |
| 29 Dec | Documents, cost report, demo video | |
| 30 Dec | Submit, destroy the cluster, then remove Mueen's access (section 8) | |

### What to do while you wait

- Chart not ready: finish Terraform and run `terraform plan` (free).
- No cluster yet: write scripts and `values-gcp.yaml`.
- Waiting for the restore script: write the runbook skeleton.
- Read `docs/guides/operations.md` (the backup job and restore script) so you know what lands in your project.

## 2. Task A: project, tools, budget in code, and access for operations

### Goal and why it matters

A safe place to work (a project with a budget alert in code) and a controlled way for the operations owner, `brainstorm8mueen`, to create the Cloud Storage backup bucket and reach your cluster. The budget alert warns you; it does not stop spending. The access you give is small, and you remove it after submission.

### Prerequisites

1. A Google Cloud account with the free trial ($300 for 90 days, per `PROJECT_PLAN.md`). Turn on 2-step verification. Create a project (for example `cloudcart-gcp`; the project ID is unique and is yours) and link it to your billing account.
2. Tools (restart PowerShell after installing):

   ```powershell
   winget install --id Google.CloudSDK -e
   winget install --id Hashicorp.Terraform -e
   winget install --id Kubernetes.kubectl -e
   winget install --id Helm.Helm -e
   winget install --id Amazon.AWSCLI -e
   winget install --id Git.Git -e
   winget install --id Python.Python.3.12 -e
   ```

   If an ID is not found, use `winget search NAME`. Then allow PowerShell to run local scripts. Windows blocks them by default, and `gcloud` itself is a script; this changes only your own user:

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
   ```

   Install the plugin `kubectl` needs for GKE. If it says that you have no permission, open PowerShell as administrator for this one command:

   ```powershell
   gcloud components install gke-gcloud-auth-plugin
   gke-gcloud-auth-plugin --version
   ```

   Check versions (Terraform must be 1.10 or newer):

   ```powershell
   terraform version
   gcloud version
   kubectl version --client
   helm version
   aws --version
   ```

3. The project on your laptop (skip if you already have it):

   ```powershell
   git clone https://github.com/shaikhniraj/MultiCloudDeploymentManagementwithTerraform.git
   ```

   Then open PowerShell in that folder.
4. State access: Part 2 of [state-access.md](../state-access.md). `BUCKET_NAME` below is the Terraform **state** bucket name you were sent privately.

### Steps (part 1: budget)

1. Log in twice. The first is for the `gcloud` command, the second lets Terraform use your login:

   ```powershell
   gcloud auth login
   gcloud config set project YOUR_PROJECT_ID
   gcloud auth application-default login
   ```

2. Switch on the services (APIs) you need (Cloud Storage is for Mueen's bucket):

   ```powershell
   gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com container.googleapis.com compute.googleapis.com storage.googleapis.com iam.googleapis.com billingbudgets.googleapis.com cloudbilling.googleapis.com
   ```

   It takes a minute and prints "Operation ... finished successfully". (`cloudresourcemanager` is needed because Terraform reads your project number.) Then tell Terraform's login which project pays for its API calls:

   ```powershell
   gcloud auth application-default set-quota-project YOUR_PROJECT_ID
   ```

3. Find your billing account ID (Terraform needs it for the budget):

   ```powershell
   gcloud billing accounts list
   ```

   Copy the `ACCOUNT_ID` (three groups, like `XXXXXX-XXXXXX-XXXXXX`). It goes in your git-ignored `terraform.tfvars`, never in a committed file.

4. Branch:

   ```powershell
   git switch main
   git pull
   git switch -c feat/gcp-gke
   ```

5. Check the Git ignore rules (Niraj should have added them):

   ```powershell
   git check-ignore -v infra/live/gcp/terraform.tfvars
   git check-ignore -v secrets.gcp.local.yaml
   ```

   Both must print a rule. If the second prints nothing, Niraj's `.gitignore` change (21 Dec) is not on `main` yet: do not create the secrets file in task C before it is.

6. Create `infra/live/gcp/main.tf`:

   ```hcl
   # Google Cloud: the budget alert and (from task B) the GKE cluster.
   # The backup bucket is NOT here: brainstorm8mueen owns it.

   terraform {
     required_version = ">= 1.10.0" # 1.10 added S3 state locking
     required_providers {
       google = {
         source  = "hashicorp/google"
         version = "~> 6.0" # any 6.x, not 7 or 8: see the notes
       }
     }

     # State lives in the shared S3 bucket. The bucket name is given at "terraform init".
     backend "s3" {
       key          = "gcp/terraform.tfstate" # your own file only
       region       = "us-east-1"
       use_lockfile = true # stops two applies running at once
       encrypt      = true
     }
   }

   # ---------- inputs (values go in terraform.tfvars, which Git ignores) ----------
   variable "project_id" {
     type        = string
     description = "Your Google Cloud project ID"
   }

   variable "billing_account" {
     type        = string
     description = "Billing account ID, like XXXXXX-XXXXXX-XXXXXX"
   }

   variable "region" {
     type    = string
     default = "us-central1"
   }

   variable "zone" {
     type    = string
     default = "us-central1-a"
   }

   variable "currency" {
     type        = string
     description = "Currency of your billing account (USD, INR ...). The budget must use it."
     default     = "USD"
   }

   variable "budget_units" {
     type        = string
     description = "Monthly budget as whole units of that currency (about 30 USD)"
     default     = "30"
   }

   # How Terraform connects to Google. It uses your "gcloud auth application-default login".
   provider "google" {
     project = var.project_id
     region  = var.region

     # Budgets are billing resources: they need these two settings with a user login.
     billing_project       = var.project_id
     user_project_override = true
   }

   data "google_project" "this" {}

   # ---------- budget ----------
   # Warns at about 10, 20 and 30 USD of a 30 USD budget (PROJECT_PLAN section 4.4).
   # By default the emails go to the billing account administrators. It warns; it does not stop spending.
   resource "google_billing_budget" "monthly" {
     billing_account = var.billing_account
     display_name    = "cloudcart-monthly"

     budget_filter {
       projects = ["projects/${data.google_project.this.number}"]
     }

     amount {
       specified_amount {
         currency_code = var.currency
         units         = var.budget_units
       }
     }

     threshold_rules {
       threshold_percent = 0.33
     }
     threshold_rules {
       threshold_percent = 0.66
     }
     threshold_rules {
       threshold_percent = 1.0
     }
     threshold_rules {
       threshold_percent = 1.0
       spend_basis       = "FORECASTED_SPEND"
     }
   }
   ```

   Notes:
   - Your login needs a role on the **billing account**: Billing Account Administrator (`roles/billing.admin`; you have it if you created the account) or Billing Account Costs Manager (`roles/billing.costsManager`).
   - `currency` must be the currency of your billing account (Console, Billing, Account management). For INR set `currency = "INR"` and `budget_units = "2700"` (about 30 USD; use today's rate).
   - The cluster module in task B puts `project`, `managed` and `cloud` labels on what it creates. A budget has no labels.
   - Newer major versions of the provider exist (8.x). This code was validated with 6.50. Keep `~> 6.0`, and commit the `.terraform.lock.hcl` file that `init` creates: it pins the exact version.

7. `infra/live/gcp/terraform.tfvars.example`; copy it and fill in your real values:

   ```hcl
   # Copy to terraform.tfvars and edit. terraform.tfvars is ignored by Git.
   project_id      = "your-project-id"
   billing_account = "XXXXXX-XXXXXX-XXXXXX"
   currency        = "USD"
   budget_units    = "30"
   ```

   ```powershell
   Copy-Item infra/live/gcp/terraform.tfvars.example infra/live/gcp/terraform.tfvars
   notepad infra/live/gcp/terraform.tfvars
   ```

8. Init, check, plan, apply:

   ```powershell
   terraform -chdir=infra/live/gcp init -backend-config="bucket=BUCKET_NAME" -backend-config="profile=cloudcart-state"
   terraform -chdir=infra/live/gcp fmt
   terraform -chdir=infra/live/gcp validate
   terraform -chdir=infra/live/gcp plan
   terraform -chdir=infra/live/gcp apply
   ```

   The plan adds 1 resource (the budget). Type `yes` at apply.

### Steps (part 2: access for `brainstorm8mueen`, by 24 Dec)

Mueen creates the backup bucket, a bucket-only service account and its key in your project, and later runs `kubectl` on your cluster. Do not give Mueen the Owner role or your password. Everything is removed after submission (section 8).

1. Get Mueen's Google account email privately (not in GitHub or a pull request).
2. Give Mueen these roles on the project (each command is one role):

   ```powershell
   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/storage.admin"
   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/iam.serviceAccountAdmin"
   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/iam.serviceAccountKeyAdmin"
   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/container.admin"
   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/serviceusage.serviceUsageConsumer"
   ```

   In order: create the bucket; create the backup service account; create its key; use `kubectl` on the cluster; use your project for API calls. `roles/container.admin` is used (not `container.developer`) because the Prometheus install creates cluster roles. Each command prints the policy; Mueen's email must appear. Send them your project ID privately.

   These roles are wide for the service accounts of this project, so use a project that contains **nothing but CloudCart**, and remove the roles on 30 Dec (section 8). The backup job itself gets a key for one bucket only.
3. If creating a service-account key is refused ("organization policy"), tell `shaikhniraj`: Google organisations created since May 2024 block service-account keys by default. A project of a personal Gmail account normally has no organisation. The fix is to turn off the policy `iam.disableServiceAccountKeyCreation` for this project (organisation administrator only).

### Check that it is done

- Console: Billing, Budgets shows `cloudcart-monthly`.
- `aws s3 ls s3://BUCKET_NAME/gcp/ --profile cloudcart-state` lists `terraform.tfstate`.
- `gcloud projects get-iam-policy YOUR_PROJECT_ID --flatten="bindings[].members" --filter="bindings.members:MUEEN_EMAIL" --format="table(bindings.role)"` lists the five roles.
- Screenshots (hide the email and project ID).

### Common errors

| Message | Fix |
|---|---|
| `API has not been used in project ... or it is disabled` | Run the `gcloud services enable` of step 2 (or the one named in the error) and wait one minute |
| `Error 403 ... billingbudgets` / `requires a quota project` | Keep `billing_project` and `user_project_override = true` in the provider; enable `billingbudgets.googleapis.com` |
| Budget: `permission denied on billing account` | Ask whoever owns the billing account to give you a budget role |
| `could not find default credentials` / `invalid_grant` | Run `gcloud auth application-default login` again, then `set-quota-project` (step 2) |
| Access Denied at `init` | The key starts with `gcp/`; the profile is `cloudcart-state` |
| Mueen cannot create the bucket | Check that the roles are listed; roles can take a minute |

### Cost and clean-up

The budget and the roles are free. Mueen's bucket costs cents and is theirs to destroy. Remove the access after the project (section 8).

### Pull request checklist

- [ ] `terraform fmt -check -recursive infra/live/gcp` is quiet; `terraform validate` says Success; `.terraform.lock.hcl` is committed
- [ ] No secrets: no project ID, billing account ID, email, state bucket name, `terraform.tfvars`, key files
- [ ] Screenshots: budget and Mueen's roles
- [ ] How to run (steps 6-8) and destroy (section 8) written down
- [ ] Real cost so far (Billing, Reports)

## 3. Task B: the GKE cluster

### Goal and why it matters

A managed Kubernetes cluster where CloudCart runs as a standby, cheap and easy to destroy.

### Choices made for you

- A **zonal** cluster (one zone). The GKE pricing page gives every billing account a credit of $74.40 a month, enough for one zonal cluster, so the control plane costs nothing. A regional cluster is not covered.
- **Spot** nodes: 2 × `e2-medium` (2 vCPUs, 4 GB), 30 GB standard disk. In a node pool you create yourself, GKE only adds the label `cloud.google.com/gke-spot=true` and no taint, so the app runs there without any chart change. Spot nodes can be taken back at any time, which is fine for a standby.
- VPC-native cluster in its own small network. No Cloud NAT, no extra services.
- `deletion_protection = false`, otherwise `terraform destroy` refuses to delete the cluster.

### Prerequisites

Task A (part 1) done; logins from step 1 still active.

### Steps

1. `infra/modules/gcp-gke/variables.tf`:

   ```hcl
   variable "name" {
     type    = string
     default = "cloudcart-gcp"
   }

   variable "project_id" {
     type = string
   }

   variable "region" {
     type        = string
     description = "Region of the network"
   }

   variable "zone" {
     type        = string
     description = "Zone of the cluster. A zone (not a region) gives a zonal cluster."
   }

   variable "node_count" {
     type    = number
     default = 2
   }

   variable "machine_type" {
     type    = string
     default = "e2-medium" # 2 vCPUs, 4 GB
   }

   variable "labels" {
     type        = map(string)
     description = "Labels added to every resource (lowercase letters, digits, - and _ only)"
   }
   ```

2. `infra/modules/gcp-gke/main.tf`:

   ```hcl
   terraform {
     required_providers {
       google = {
         source  = "hashicorp/google"
         version = "~> 6.0"
       }
     }
   }

   # Private network for the cluster. We create our own (not the default one).
   resource "google_compute_network" "this" {
     name                    = "${var.name}-vpc"
     project                 = var.project_id
     auto_create_subnetworks = false # we create the subnet ourselves
   }

   resource "google_compute_subnetwork" "nodes" {
     name          = "${var.name}-nodes"
     project       = var.project_id
     region        = var.region
     network       = google_compute_network.this.id
     ip_cidr_range = "10.30.0.0/24"
   }

   resource "google_container_cluster" "this" {
     name     = var.name
     project  = var.project_id
     location = var.zone # a zone means a zonal cluster (cheaper, and covered by the free credit)

     network    = google_compute_network.this.id
     subnetwork = google_compute_subnetwork.nodes.id

     # We want our own node pool (Spot), so we let GKE create the default pool and delete it at once.
     remove_default_node_pool = true
     initial_node_count       = 1

     networking_mode = "VPC_NATIVE"
     ip_allocation_policy {} # empty block: GKE picks the pod and service ranges

     deletion_protection = false # needed so that "terraform destroy" works

     resource_labels = var.labels
   }

   resource "google_container_node_pool" "spot" {
     name       = "spot"
     project    = var.project_id
     location   = var.zone
     cluster    = google_container_cluster.this.name
     node_count = var.node_count

     node_config {
       spot         = true # Spot VMs: 60-90% cheaper, can be taken back
       machine_type = var.machine_type
       disk_size_gb = 30
       disk_type    = "pd-standard" # cheapest disk
       labels       = var.labels
       oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
     }
   }
   ```

3. `infra/modules/gcp-gke/outputs.tf`:

   ```hcl
   output "cluster_name" {
     value = google_container_cluster.this.name
   }

   output "zone" {
     value = var.zone
   }
   ```

4. Add the cluster to the same file as the budget, `infra/live/gcp/main.tf` (append at the end):

   ```hcl
   # ---------- the cluster: created when you start work, destroyed when you stop ----------
   module "gke" {
     source     = "../../modules/gcp-gke"
     project_id = var.project_id
     region     = var.region
     zone       = var.zone
     labels = {
       project = "cloudcart"
       managed = "terraform"
       cloud   = "gcp"
     }
   }

   output "cluster_name" {
     value = module.gke.cluster_name
   }

   output "zone" {
     value = module.gke.zone
   }
   ```

   `terraform.tfvars` from task A already has your project ID. The budget and the cluster share one state file, so the destroy script uses `"-target=module.gke"` (task D).

5. Init, check, plan, apply (the cluster takes 5-10 minutes):

   ```powershell
   terraform -chdir=infra/live/gcp init -backend-config="bucket=BUCKET_NAME" -backend-config="profile=cloudcart-state"
   terraform fmt -recursive infra/live/gcp
   terraform fmt -recursive infra/modules/gcp-gke
   terraform -chdir=infra/live/gcp validate
   terraform -chdir=infra/live/gcp plan
   terraform -chdir=infra/live/gcp apply
   ```

   The plan adds 4 resources: network, subnet, cluster and node pool.

6. Connect `kubectl`:

   ```powershell
   gcloud container clusters get-credentials cloudcart-gcp --zone us-central1-a --project YOUR_PROJECT_ID
   kubectl config delete-context cloudcart-gcp
   kubectl config rename-context gke_YOUR_PROJECT_ID_us-central1-a_cloudcart-gcp cloudcart-gcp
   kubectl --context cloudcart-gcp get nodes
   ```

   Google's own context name contains your project ID. The two `config` lines give it the short name `cloudcart-gcp`, used in all guides and safe in screenshots. (`delete-context` prints an error the first time, when there is nothing to delete: ignore it.)

   You should see 2 nodes `Ready`. If `kubectl` says the auth plugin is missing, install it (prerequisites, step 2).

### Check that it is done

- `kubectl get nodes -o wide` shows 2 nodes `Ready`; `kubectl get pods -A` shows system pods `Running`.
- Labels exist: `gcloud container clusters describe cloudcart-gcp --zone us-central1-a --format="value(resourceLabels)"` shows `project=cloudcart`.
- Screenshots for the pull request.

### Common errors

| Message | Fix |
|---|---|
| `Quota ... exceeded` (CPUs, `IN_USE_ADDRESSES`, SSD) | The cluster creates a default pool briefly. Pick another zone, or request quota (Console, IAM and Admin, Quotas) |
| `ZONE_RESOURCE_POOL_EXHAUSTED` | Spot capacity is short. Set `zone = "us-central1-b"` in `terraform.tfvars`, and use the same zone in the `gcloud` commands and as `-Zone` of the scripts |
| Nodes never `Ready`, or a warning about the node service account | Newer projects give the default service account no roles. Run `gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member="serviceAccount:PROJECT_NUMBER-compute@developer.gserviceaccount.com" --role="roles/container.defaultNodeServiceAccount"` (`gcloud projects describe YOUR_PROJECT_ID` shows the number) |
| `deletion_protection` error on destroy | The cluster still has `deletion_protection = true` in state. Set it to `false`, `apply`, then `destroy` |
| `gke-gcloud-auth-plugin` not found | `gcloud components install gke-gcloud-auth-plugin`, open a new PowerShell window |
| `kubectl` forbidden | `gcloud auth login` again; re-run `get-credentials` |
| `Error 403: Kubernetes Engine API not enabled` | Run the `gcloud services enable` command of task A |

### Cost and clean-up

- About **$0.06 an hour** (`PROJECT_PLAN.md` section 4.1: nodes about $0.02, load balancer about $0.025, disks and IP about $0.01; the zonal control plane is covered by the monthly credit). Six hours a day for six days is about $2-3.
- Destroy order: **(1)** Helm release, volumes and load balancers, **(2)** `terraform destroy`, **(3)** check the console. Task D scripts it. Manual:

  ```powershell
  helm uninstall cloudcart -n cloudcart --kube-context cloudcart-gcp
  kubectl --context cloudcart-gcp delete pvc --all -n cloudcart
  terraform -chdir=infra/live/gcp destroy "-target=module.gke"
  ```

  Leftover check (all must print nothing, or only things you know):

  ```powershell
  gcloud container clusters list
  gcloud compute forwarding-rules list
  gcloud compute addresses list
  gcloud compute disks list
  gcloud compute instances list
  ```

### Pull request checklist

- [ ] `terraform fmt -check -recursive` is quiet for `infra/live/gcp` and `infra/modules/gcp-gke`; `terraform validate` passes
- [ ] No secrets or bucket/project names in the diff
- [ ] Screenshot: nodes `Ready`, labels visible
- [ ] How to run and destroy written in the description
- [ ] Real cost so far

## 4. Task C: deploy CloudCart to GKE

### Goal and why it matters

The same Helm chart as on AWS, with a small settings file for Google Cloud. It shows the app is portable.

### Prerequisites

Task B done; chart on `main` (`git pull`); images can be pulled without a login (checked on 21 Dec: all four are public). Read `charts/cloudcart/values.yaml`.

### Steps

1. `charts/cloudcart/values-gcp.yaml`. The key names are those of the chart. Copy them exactly: Helm says nothing about a key it does not know, so a wrong name (for example a top-level `readOnly`) is silently ignored and the standby would accept orders.

   ```yaml
   # Settings that differ on Google Cloud. Everything else comes from values.yaml.
   web:
     replicas: 1          # a standby runs one copy of each service
   catalog:
     replicas: 1
   orders:
     replicas: 1
     readOnly: true       # standby: checkout is blocked until this cloud takes over
   worker:
     replicas: 1

   # Shown in the page footer, so everybody sees which cloud answers.
   cloud:
     name: gcp
     region: us-central1
   ```

   Check what Helm makes of it (run this after step 2, because it needs the secrets file):

   ```powershell
   helm template cloudcart charts/cloudcart -f charts/cloudcart/values-gcp.yaml -f secrets.gcp.local.yaml | Select-String -Context 0,1 "READ_ONLY|CLOUD_NAME"
   ```

   It must show `READ_ONLY` with `"true"` and `CLOUD_NAME` with `"gcp"`. No tolerations are needed: these Spot nodes have no taint.

2. Database passwords: a **git-ignored** local file with random values:

   ```powershell
   function New-Password { -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ }) }
   @"
   secrets:
     postgresPassword: "$(New-Password)"
     catalogDbPassword: "$(New-Password)"
     ordersDbPassword: "$(New-Password)"
   "@ | Set-Content -Path secrets.gcp.local.yaml
   git check-ignore -v secrets.gcp.local.yaml
   ```

   The last command must print a rule. If not, stop and tell Niraj. Do not use `--set` for passwords (they stay in the shell history). When Mueen's Vault scripts are on `main` ([operations.md](operations.md), task 2), use them to make this file for your next new cluster: start Vault, `vault-seed.ps1`, then `vault-render-values.ps1 -Cloud gcp`. Postgres takes its passwords only on its **first** start, so change to a new file only together with a fresh cluster (or `helm uninstall` plus `kubectl delete pvc --all -n cloudcart`), never on a running one.

3. Install (all guides use the release name `cloudcart` and the namespace `cloudcart`):

   ```powershell
   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace -f charts/cloudcart/values-gcp.yaml -f secrets.gcp.local.yaml
   kubectl get pods -n cloudcart -w
   ```

   Press Ctrl+C when everything is `Running` (migration Jobs `Completed`). Allow 2-5 minutes.

4. Open the page. Until Traefik is in the chart on `main` (due 25 Dec), use a tunnel:

   ```powershell
   kubectl get svc -n cloudcart
   kubectl port-forward -n cloudcart svc/web 8080:80
   ```

   Leave it running and open http://localhost:8080 (Ctrl+C stops it). Products do not load yet: the tunnel reaches only the web page, not `/api`. When the routing is on `main`, update `main`, run step 3 again and find the public address:

   ```powershell
   kubectl get svc -A | Select-String LoadBalancer
   ```

   Open `http://EXTERNAL-IP`; the footer says **gcp**.

5. Smoke test (needs the routing):

   ```powershell
   python scripts/smoke_test.py http://EXTERNAL-IP
   ```

   The standby is read-only, so the script tests the information, product and search pages (`PASS`) and then prints `SKIP  checkout tests (site is in read-only mode)`. That is the correct result. For one fully green run, switch read-only off, test, and switch it back:

   ```powershell
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-gcp --reuse-values --set orders.readOnly=false --wait
   python scripts/smoke_test.py http://EXTERNAL-IP
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-gcp --reuse-values --set orders.readOnly=true --wait
   ```

   The first of these three commands is also the **takeover** command for the runbook (task E).

### Check that it is done

Pods `Running`/`Completed` (screenshot), shop with footer gcp (screenshot), smoke test output: once with `SKIP` (read-only) and once with `All checks passed.`

### Common errors

| Message | Fix |
|---|---|
| `ImagePullBackOff` | `kubectl describe pod NAME -n cloudcart`. `not found` means the chart's `tag` has no image: ask Niraj |
| `Invalid value: "-service"` at install | A known typo in the chart's orders-service container name; Niraj fixes it before the merge (niraj.md section 1, step 3). Update `main` |
| Pods `Pending`, `Insufficient cpu/memory` | Look at the events in `kubectl describe pod NAME -n cloudcart` and at `kubectl top nodes`; send both to Niraj |
| Pod evicted or disappeared | A Spot node was taken back. Wait for a new node (a few minutes) |
| `required: set secrets...` | `-f secrets.gcp.local.yaml` is missing or empty |
| Migration Job `Error` | `kubectl logs job/catalog-migrate -n cloudcart`; re-run `helm upgrade` |
| Data disappears after restart | Postgres is on a temporary `emptyDir` in the chart now. The StatefulSet with a volume comes on 25-26 Dec (Niraj). A running installation cannot be upgraded to it: run `helm uninstall cloudcart -n cloudcart --kube-context cloudcart-gcp` and install again, otherwise the shop starts on an empty database without tables |
| External IP `<pending>` | Wait 2-3 minutes; `kubectl describe svc NAME` |

### Cost and clean-up

As task B. Always uninstall before destroying (task D).

### Pull request checklist

- [ ] Only `values-gcp.yaml` (no chart edits); `git status` shows no `*.local.yaml`
- [ ] Screenshots: pods, browser footer; smoke test output
- [ ] How to run (steps 2-3) and destroy (task D)
- [ ] Real cost so far

## 5. Task D: start and destroy scripts

### Goal and why it matters

You will create and destroy the cluster many times. If Kubernetes load balancers and disks are not removed first, Google keeps them, they keep billing, and Terraform does not know about them. Niraj's `up.ps1` (and after submission `dr.ps1`) will call your scripts, so keep this interface: exit code 0 means success; the last line printed by `gcp-up.ps1` is the public address or `none`.

### Steps

1. `scripts/gcp-up.ps1`:

   ```powershell
   # Creates the GKE cluster and installs CloudCart. Usage: .\scripts\gcp-up.ps1
   # Exit code 0 = success. The LAST line printed is the public address (or "none").
   param(
       [string]$SecretsFile = "secrets.gcp.local.yaml",   # git-ignored file with the database passwords
       [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,     # state bucket name, set in YOUR window only
       [string]$Zone = "us-central1-a",
       [string]$Context = "cloudcart-gcp"                 # short kubectl name for this cluster
   )
   $ErrorActionPreference = "Stop"   # stop at the first error

   if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first (the bucket name you were sent)." }
   if (-not (Test-Path $SecretsFile)) { throw "$SecretsFile not found. Create it first (task C, step 2)." }
   $project = (gcloud config get-value project)

   $tf = "infra/live/gcp"
   terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket" "-backend-config=profile=cloudcart-state"
   if ($LASTEXITCODE -ne 0) { exit 1 }
   terraform "-chdir=$tf" apply -input=false -auto-approve
   if ($LASTEXITCODE -ne 0) { exit 1 }

   gcloud container clusters get-credentials cloudcart-gcp --zone $Zone --project $project
   if ($LASTEXITCODE -ne 0) { exit 1 }
   # Give the context a short name (Google's own name contains the project ID).
   if ((kubectl config get-contexts -o name) -contains $Context) { kubectl config delete-context $Context }
   kubectl config rename-context "gke_${project}_${Zone}_cloudcart-gcp" $Context
   if ($LASTEXITCODE -ne 0) { exit 1 }

   # The context is named every time, so the script can never touch another cluster.
   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace --kube-context $Context `
       -f charts/cloudcart/values-gcp.yaml -f $SecretsFile --wait --timeout 10m
   if ($LASTEXITCODE -ne 0) { exit 1 }

   # Wait up to 5 minutes for the public address.
   $ip = "none"
   for ($i = 0; $i -lt 30; $i++) {
       $found = kubectl --context $Context get svc -A -o jsonpath="{.items[?(@.spec.type=='LoadBalancer')].status.loadBalancer.ingress[0].ip}"
       if ($found) { $ip = ($found -split " ")[0]; break }   # several load balancers print several addresses: take the first
       Start-Sleep -Seconds 10
   }
   Write-Output $ip
   ```

2. `scripts/gcp-down.ps1`:

   ```powershell
   # Safe destroy: Kubernetes things first, then Terraform, then check for leftovers.
   param(
       [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
       [string]$Zone = "us-central1-a",
       [string]$Context = "cloudcart-gcp"
   )
   $ErrorActionPreference = "Continue"   # keep going so that we always reach the checks
   if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }
   $project = (gcloud config get-value project)

   # 1. Remove everything that makes Google resources (load balancers, disks).
   #    Only if we can log in to THIS cluster: otherwise the commands would hit whatever cluster kubectl used last.
   gcloud container clusters get-credentials cloudcart-gcp --zone $Zone --project $project
   if ($LASTEXITCODE -eq 0) {
       if ((kubectl config get-contexts -o name) -contains $Context) { kubectl config delete-context $Context }
       kubectl config rename-context "gke_${project}_${Zone}_cloudcart-gcp" $Context
       helm uninstall cloudcart -n cloudcart --kube-context $Context --wait
       kubectl --context $Context delete pvc --all -n cloudcart --wait=true --timeout=120s
       kubectl --context $Context get svc -A -o json | ConvertFrom-Json | ForEach-Object { $_.items } |
           Where-Object { $_.spec.type -eq "LoadBalancer" } |
           ForEach-Object { kubectl --context $Context delete svc $_.metadata.name -n $_.metadata.namespace }
       Start-Sleep -Seconds 60   # give Google time to remove forwarding rules and IPs
   } else {
       Write-Warning "No cluster login: is the cluster already gone? Skipping the Kubernetes clean-up."
   }

   # 2. Destroy the cluster and the network.
   $tf = "infra/live/gcp"
   terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket" "-backend-config=profile=cloudcart-state"
   # -target keeps the budget: only the cluster module is destroyed. The quotes are needed (PowerShell splits at the dot).
   terraform "-chdir=$tf" destroy "-target=module.gke" -input=false -auto-approve
   if ($LASTEXITCODE -ne 0) { Write-Warning "terraform destroy failed. Do NOT walk away: read the error."; exit 1 }

   # 3. Leftover check. Everything below should print nothing.
   Write-Output "--- clusters ---";         gcloud container clusters list
   Write-Output "--- forwarding rules ---"; gcloud compute forwarding-rules list
   Write-Output "--- addresses ---";        gcloud compute addresses list
   Write-Output "--- disks ---";            gcloud compute disks list
   Write-Output "--- instances ---";        gcloud compute instances list
   Write-Output "Now check the console: Compute Engine and Network services for anything left."
   ```

3. Run `$env:CLOUDCART_STATE_BUCKET = "BUCKET_NAME"` (once per window), then `.\scripts\gcp-up.ps1`, check, then `.\scripts\gcp-down.ps1`. If the chart has no load balancer yet, the last line of `gcp-up.ps1` is `none`: that is fine. Note the real times.

### Check that it is done

After `gcp-down.ps1` all five leftover commands print nothing. Screenshot of the output and of the console.

### Common errors

| Message | Fix |
|---|---|
| `destroy` fails: network or subnet `in use` | A Kubernetes load balancer or firewall rule is left. Delete `LoadBalancer` services, wait 2 minutes, retry. List: `gcloud compute forwarding-rules list`, `gcloud compute firewall-rules list --filter="network:cloudcart-gcp-vpc"` (delete the `k8s-` rules by name) |
| Leftover disks (`pvc-...`) | Delete the PVCs first (the script does); then `gcloud compute disks delete NAME --zone ZONE` |
| `destroy` fails: cluster `deletion_protection` | Set `deletion_protection = false`, apply, destroy |
| Script says bucket not set | `$env:CLOUDCART_STATE_BUCKET = "BUCKET_NAME"` in that window |
| `running scripts is disabled on this system` | Run the `Set-ExecutionPolicy` command of task A, prerequisites, step 2 |

### Cost and clean-up

Scripts cost nothing. A cluster left overnight costs about $0.7-1.5: always run `gcp-down.ps1` when you stop.

### Pull request checklist

- [ ] Both scripts run without errors; output of one up and one down pasted
- [ ] No secrets in the scripts
- [ ] Screenshot: leftover check empty
- [ ] Time taken for up and down
- [ ] Real cost so far

## 6. Task E: disaster recovery, phase 1: standby restore

### Goal and why it matters

If AWS fails, Route 53 sends users to a standby. The standby must have recent data. In phase 1 the AWS cluster dumps the database every 15 minutes into the bucket that `brainstorm8mueen` created in your project (data at most 15 minutes old: the "RPO"). The restore is run by Mueen with `scripts/dr-restore.ps1`, because Mueen holds the bucket credentials. You bring the cluster up, watch, check the result, and write the runbook with the real times.

### Prerequisites

- Task C done and Mueen can run `kubectl` on your cluster (the `roles/container.admin` role from task A).
- Mueen has created the bucket, dumps arrive (25-26 Dec), and `dr-restore.ps1` is ready (26 Dec).
- Postgres runs as a StatefulSet on a volume (Niraj, 25-26 Dec). Before that a restore is lost when the pod restarts, and Spot nodes make that likely. Check: `kubectl --context cloudcart-gcp get statefulset,pvc -n cloudcart` shows `postgres` and a volume claim that is `Bound`.

### Steps

1. Bring the cluster up and check the app (`.\scripts\gcp-up.ps1`).
2. Tell Mueen the cluster is up. They get the credentials and rename the context with the same three commands as in task B, step 6, and check `kubectl --context cloudcart-gcp get nodes`. This is needed again every time the cluster was recreated.
3. Mueen runs the restore (from [operations.md](operations.md), task 4):

   ```powershell
   .\scripts\dr-restore.ps1 -Cloud gcp -Context cloudcart-gcp
   ```

   Start a stopwatch when they start; the script prints `RESTORE OK in NN s`. It stops the app, downloads `latest.dump`, restores it with `pg_restore --clean --if-exists`, and starts the app again.
4. Compare row counts on AWS and GCP. Run this on your cluster; Mueen runs the same line with `--context cloudcart-aws`:

   ```powershell
   $pod = kubectl --context cloudcart-gcp -n cloudcart get pod -l app=postgres -o name | Select-Object -First 1
   kubectl --context cloudcart-gcp -n cloudcart exec $pod -- psql -U postgres -d cloudcart -c "select (select count(*) from catalog.products) as products, (select count(*) from orders.orders) as orders, (select count(*) from orders.order_items) as items;"
   ```

   The numbers must match AWS at the time of the last dump (a small difference is only orders from the last 15 minutes). If AWS is already destroyed, compare with the numbers Mueen saved.
5. Run the smoke test against GKE: `python scripts/smoke_test.py http://EXTERNAL-IP`. Expect `PASS` lines and then `SKIP  checkout tests`. Then practise the takeover once: run the takeover command of task C, step 5, run the smoke test again (`All checks passed.`), and switch read-only back on.
6. Write `docs/runbooks/gcp-standby-restore.md`: when to use it, the exact commands, the real times, what to check, the takeover command (`orders.readOnly=false`), what to do when it fails. Also write the limit of phase 1: orders placed here after a takeover are **not** copied back to AWS.

### Check that it is done

Row counts from both clouds, restore time, the two smoke tests (read-only with `SKIP`, and after takeover all `PASS`), and the runbook, in the pull request.

### Common errors

| Message | Fix |
|---|---|
| Mueen: `kubectl` forbidden | Check Mueen's `roles/container.admin` binding; get new credentials after the cluster is recreated |
| `role "catalog_svc" does not exist` | Postgres was created without the init script. Reinstall the chart so that the ConfigMap `postgres-init` runs on first start |
| Many `already exists` | The restore needs `--clean --if-exists` (the script has it) |
| Counts do not match | Check which dump `latest.dump` is; Mueen can list the bucket |
| Data gone after restart | Postgres is still on `emptyDir`, or a Spot node was taken back: wait for Niraj's StatefulSet |

### Cost and clean-up

The restore costs only cluster time. Clean up with `gcp-down.ps1`; Mueen removes the restore job and secrets (they disappear with the cluster).

### What happens after 30 December

Replication (active-passive) and active-active are planned **after submission** (owner `shaikhniraj`). Nothing for you before 30 Dec except keeping the cluster module separate from app code, as here.

### Pull request checklist

- [ ] Runbook added; no secrets (no key file contents)
- [ ] Output: row counts on both clouds, restore time, smoke test
- [ ] How to run and destroy
- [ ] Real cost so far

## 7. What you need from others, and when

| Needed | From | By | If late |
|---|---|---|---|
| State access key and bucket name | Niraj | 21 Dec | You cannot run `terraform init`: ask at once |
| Chart on `main` | Niraj | 22 Dec | Write cluster code first |
| Routing (Traefik with a public address) in the chart | Niraj | 25 Dec | Use `kubectl port-forward` |
| Postgres as a StatefulSet on a volume | Niraj | 25-26 Dec | Restore tests are unreliable until then |
| Bucket and the backup job | `brainstorm8mueen` | 24-26 Dec | Task E waits |
| `scripts/dr-restore.ps1` | `brainstorm8mueen` | 26 Dec | Write the runbook skeleton |

## 8. Final day (30 December)

Follow the shared order in [README.md](README.md), "Final day". Your steps:

1. Save the evidence (screenshots, outputs, billing report).
2. `.\scripts\gcp-down.ps1` and check the console.
3. **Wait for Mueen's message** that their bucket and service account are destroyed. They need the access until then.
4. Remove everything you granted, then the budget:

   ```powershell
   gcloud projects remove-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/storage.admin"
   gcloud projects remove-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/iam.serviceAccountAdmin"
   gcloud projects remove-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/iam.serviceAccountKeyAdmin"
   gcloud projects remove-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/container.admin"
   gcloud projects remove-iam-policy-binding YOUR_PROJECT_ID --member="user:MUEEN_EMAIL" --role="roles/serviceusage.serviceUsageConsumer"
   terraform -chdir=infra/live/gcp destroy
   gcloud storage buckets list --format="value(name)"
   gcloud iam service-accounts list --format="value(email)"
   ```

   (`terraform destroy` without `-target` also removes the budget.) The last two commands must show no `cloudcart` bucket and no `cloudcart-backup-job`. Anything left: tell Mueen, or delete it in the console.
5. Tell Niraj that you are finished, so that they delete your AWS state key (only after your last `terraform destroy`). Send your real total cost to `shaikhniraj` for `docs/cost.md`.
