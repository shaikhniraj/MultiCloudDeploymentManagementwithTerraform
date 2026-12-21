# Guide for `brainstorm8mueen`: Operations (backups, restore, Vault, monitoring, alerts)

You make CloudCart safe to run: the database is backed up every 15 minutes into all three clouds, you can restore it (and prove it), secrets are kept in Vault, and Grafana tells the team in Slack when something breaks. Read [team-plan.md](../team-plan.md) and [state-access.md](../state-access.md) first. This guide gives every command and the code. Type the code yourself instead of pasting: you will understand it, and you will be asked about it in the viva.

The code and commands were checked on 21 December against the official documentation; the Terraform passes `terraform validate`. Nothing was run in a real cloud account, so read every plan before you apply it. The few items still marked **to verify** say exactly what to check. Tell `shaikhniraj` if the guide is wrong.

## 0. Overview

| Task | What | Branch | Done when |
|---|---|---|---|
| 1 | Backup and restore on Docker Compose, with a test script | `feat/backup-restore` | Test script prints PASS: counts match after a restore |
| 2 | Vault on your laptop, seed and read scripts | `feat/backup-restore` | A script writes the database passwords to Vault and reads them back |
| 3A | Create the three backup buckets (S3, Blob, GCS) in Terraform, with access given by the three cloud owners | `feat/ops-buckets` | Three empty buckets exist, each with a key that works for that one bucket only |
| 3 | Backup CronJob: dump every 15 minutes, copy to S3, Blob and GCS | `feat/backup-restore` | A dump exists in all three buckets, new every 15 minutes |
| 4 | Restore script and a tested restore on another cloud | `feat/backup-restore` | Restored data on Azure or GCP matches AWS; times written down |
| 5 | Prometheus agent on each cluster sending to Grafana Cloud | `feat/monitoring` | A dashboard shows data from all three clouds |
| 6 | Slack alerts as code | `feat/monitoring` | Each of the four alerts has been fired once on purpose |

### Where files go

```
scripts/backup-restore-test.ps1                local test on Docker Compose (task 1)
local/vault/docker-run.ps1                     start Vault (task 2)
local/vault/secrets.example.json               example only (real file is local/vault/secrets.json, ignored by Git)
scripts/vault-seed.ps1, scripts/vault-render-values.ps1, scripts/vault-render-monitoring.ps1
k8s/platform/backup/cronjob.yaml               the backup CronJob (task 3)
scripts/backup-secrets.ps1                     creates the Kubernetes secrets from Vault
scripts/dr-restore.ps1                         restore script (task 4)
docs/runbooks/backup-restore.md                runbook with your real times
k8s/platform/monitoring/prometheus-values.yaml (task 5)
k8s/platform/monitoring/dashboard.json         exported dashboard (task 5)
infra/live/ops/                                the three backup buckets (task 3A) and the Grafana alerts (task 6): ONE folder, ONE state, key ops/terraform.tfstate
```

Never edit `charts/`: the chart belongs to `shaikhniraj`. The CronJob lives in `k8s/platform/` and is applied with `kubectl` only to AWS.

### Rules you must keep

- The backup CronJob runs **only on AWS (EKS)**. If a standby cluster ran it, it would upload its own nearly empty database over the real backups.
- The repository is public. Never commit keys, tokens, SAS URLs, webhook URLs, passwords, the state bucket name, `*.tfvars`, `*-key.json`, `*.local.yaml`, `local/vault/secrets.json`, or an `rclone.conf`. You create the bucket keys yourself (task 3A); other teammates only give you access, privately. If you commit a secret by mistake, tell `shaikhniraj` at once: it must be deleted, not just removed from Git.
- After every restart of the AWS cluster, **restore first, then start the CronJob** (task 3, "Order after every EKS restart"). A CronJob on a fresh cluster would copy an empty database over `latest.dump`.
- Every `kubectl` and `helm` command names its cluster (`--context` or `--kube-context`), because you work with three clusters.
- Run every command from the **root folder of the repository**. Keep the quotes in arguments such as `"-target=aws_iam_user_policy.backup"` and `"-field=$name"`: PowerShell breaks them without quotes.
- If you are stuck for more than two hours, send a message.

## 1. Day-by-day timeline

| Date | You do | You need from others |
|---|---|---|
| 21-22 Dec | Install tools, task 1 (Compose backup and restore test). Start task 2 (Vault) | Chart on `main` (22 Dec, Niraj) |
| 23-24 Dec | Task 2 done. Task 3: write the CronJob and test it on a local kind cluster. Task 3A: ask the three owners for access (section 4A) | Access to create a bucket plus use the cluster: from Niraj (AWS), `sachindew077-byte` (Azure), `mahidev0` (GCP), all by 24 Dec. EKS running (24 Dec) |
| 25-26 Dec | Task 3 on AWS: dumps reach all three buckets. Task 5: Grafana Cloud, Prometheus on each cluster. Start task 6 (Slack, alerts) | Pod scrape annotations in the chart (25 Dec). Postgres on a persistent volume (25-26 Dec). Public URL (25 Dec) |
| 26 Dec | Finish `dr-restore.ps1` (you run it yourself on the standby clusters) | |
| 27 Dec | Task 4: restore test on Azure and GCP, runbook | Azure and GCP clusters up, each owner at the keyboard to bring the cluster up and down |
| 28 Dec | Everyone: restore tests, record the times | |
| 29 Dec | Documents, cost report, demo video | |
| 30 Dec | Submit, then clean up (section 11) | |

The team plan puts the restore test on 27 Dec. Do the **local** version in task 1 by 22 Dec so that 27 Dec is only about the clouds.

### What to do while you wait

- No chart yet: tasks 1 and 2 need only Docker.
- No cluster yet: write the CronJob and test it on kind.
- No credentials yet: test the CronJob with the local remotes (task 3, step 5).
- No Grafana data yet: sign up for Grafana Cloud and Slack early; build dashboards on the first cluster.

## 2. Tools

Open PowerShell and run (restart the window afterwards):

```powershell
winget install --id Docker.DockerDesktop -e
winget install --id Git.Git -e
winget install --id Python.Python.3.12 -e
winget install --id Kubernetes.kubectl -e
winget install --id Helm.Helm -e
winget install --id Kubernetes.kind -e
winget install --id Hashicorp.Terraform -e
winget install --id Amazon.AWSCLI -e
winget install --id Rclone.Rclone -e
winget install --id Microsoft.AzureCLI -e
winget install --id Google.CloudSDK -e
winget install --id Microsoft.PowerShell -e
```

The scripts work in the normal Windows PowerShell and in PowerShell 7 (`pwsh`). Allow local scripts to run (Windows blocks them by default, and `gcloud` is a script too; this changes only your own user), and install the plugin that `kubectl` needs for GKE:

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

```powershell
gcloud components install gke-gcloud-auth-plugin
```

If the second one says that you have no permission, run it once in a PowerShell window opened as administrator. Get the project if you do not have it, then open PowerShell in that folder:

```powershell
git clone https://github.com/shaikhniraj/MultiCloudDeploymentManagementwithTerraform.git
```

If an ID is not found, use `winget search NAME`. Start Docker Desktop. Check:

```powershell
docker version
kubectl version --client
helm version
kind version
terraform version
rclone version
```

Terraform must be 1.10 or newer. You will need accounts for **Grafana Cloud** (free tier) and a **Slack** workspace where you can add an app. For state access follow Part 2 of [state-access.md](../state-access.md); `BUCKET_NAME` below means the state bucket name you were sent.

Create your branch:

```powershell
git switch main
git pull
git switch -c feat/backup-restore
```

**Your branches, in order.** Each one starts from an updated `main` after the one before is merged:

1. `feat/backup-restore`, first round: tasks 1 and 2. Open the pull request by 22 Dec, because task 3A uses the Vault scripts.
2. `feat/ops-buckets`: task 3A.
3. `feat/backup-restore`, second round: tasks 3 and 4. The first round was squash-merged, so make the branch again: `git switch main`, `git pull`, `git branch -D feat/backup-restore`, `git switch -c feat/backup-restore`.
4. `feat/monitoring`: tasks 5 and 6 (task 6 needs `infra/live/ops` from task 3A on `main`).

## 3. Task 1: backup and restore on Docker Compose

### Goal and why it matters

A backup you have never restored is only a hope. First prove the idea on your laptop for free: dump the database, damage it, restore it, and check the data is back.

### Prerequisites

Docker running; the project cloned; `docker compose up --build -d` works (see `docker-compose.yml`; shop at http://localhost:8080).

### Steps

1. Start CloudCart and put some data in it (the smoke test places orders):

   ```powershell
   docker compose up --build -d
   python scripts/smoke_test.py
   ```

   Every line says `PASS`, and the last line is `All checks passed.`

2. Take a dump by hand first, to see how it works. **Do not use PowerShell `>` to save a dump**: PowerShell re-encodes the output as text and damages a binary file. Make the file inside the container and copy it out:

   ```powershell
   docker compose exec postgres pg_dump -U postgres -d cloudcart -Fc -f /tmp/test.dump
   New-Item -ItemType Directory -Force local-backups | Out-Null
   docker compose cp postgres:/tmp/test.dump ./local-backups/test.dump
   Get-Item ./local-backups/test.dump | Select-Object Name, Length
   ```

   `-Fc` is the "custom" format: compressed and restorable with `pg_restore`. You should see a file of a few tens of KB.

   Do not commit dumps: run `git status`. If the folder shows, Niraj's `.gitignore` change (21 Dec) is not in your branch yet.

3. Create `scripts/backup-restore-test.ps1`:

   ```powershell
   # Proves that a backup can be restored. Runs on Docker Compose (no cloud, no cost).
   # Usage: .\scripts\backup-restore-test.ps1
   $ErrorActionPreference = "Stop"

   # Row counts of the three tables, as "products,orders,items".
   function Get-Counts {
       docker compose exec -T postgres psql -U postgres -d cloudcart -At -c `
           "select (select count(*) from catalog.products) || ',' || (select count(*) from orders.orders) || ',' || (select count(*) from orders.order_items)"
   }

   $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
   $dump = "cloudcart-$stamp.dump"
   New-Item -ItemType Directory -Force local-backups | Out-Null

   $before = Get-Counts
   Write-Output "1. Counts before the backup: $before"
   if ($before -match ",0,0$") { throw "There are no orders. Run: python scripts/smoke_test.py" }

   # 2. Back up.
   docker compose exec -T postgres pg_dump -U postgres -d cloudcart -Fc -f /tmp/$dump
   docker compose cp postgres:/tmp/$dump ./local-backups/$dump
   Write-Output "2. Backup written: local-backups/$dump"

   # 3. Damage the data on purpose.
   docker compose exec -T postgres psql -U postgres -d cloudcart -c "delete from orders.order_items; delete from orders.orders;"
   $damaged = Get-Counts
   Write-Output "3. Counts after the damage: $damaged"

   # 4. Restore. --clean --if-exists drops the existing tables first; --single-transaction undoes
   #    everything if there is any error, so we never end up half restored.
   docker compose cp ./local-backups/$dump postgres:/tmp/restore.dump
   docker compose exec -T postgres pg_restore -U postgres -d cloudcart --clean --if-exists --single-transaction /tmp/restore.dump
   $after = Get-Counts
   Write-Output "4. Counts after the restore: $after"

   if ($after -eq $before -and $damaged -ne $before) {
       Write-Output "PASS: the restore brought the data back."
   } else {
       Write-Output "FAIL: before=$before damaged=$damaged after=$after"
       exit 1
   }
   ```

4. Run it:

   ```powershell
   .\scripts\backup-restore-test.ps1
   ```

   Expected: four numbered lines and `PASS`. Take a screenshot.

### Check that it is done

The script prints PASS. Also open http://localhost:8080 after the restore: the old orders are visible again.

### Common errors

| Message | Fix |
|---|---|
| `service "postgres" is not running` | `docker compose up -d`; wait until `docker compose ps` shows `healthy` |
| `pg_restore: error: ... role "catalog_svc" does not exist` | The restore ran in a database without the init script. Use the compose database, or `docker compose down -v` and `up` again |
| `ERROR: cannot drop ... because other objects depend on it` | The app is holding connections. For the test use `docker compose stop catalog-service orders-service order-worker`, restore, then start them again |
| `running scripts is disabled on this system` | Run the `Set-ExecutionPolicy` command of section 2 |
| Dump file is 0 bytes or corrupt | You used `>`. Use `-f` inside the container, then `docker compose cp` |
| `There are no orders` | Run the smoke test first |

### Cost and clean-up

Free. Clean up: `docker compose down` (add `-v` to delete the data) and delete `local-backups`.

### Pull request checklist

- [ ] The script passes; output pasted in the description
- [ ] No dumps committed (`git status` shows no `.dump`)
- [ ] How to run and clean up written down
- [ ] Real cost so far: 0

## 4. Task 2: Vault

### Goal and why it matters

The brief asks for secrets in Vault: nothing secret in code or in Git. Each person who deploys runs their own **local** Vault in Docker (a Vault on one laptop cannot be reached by the others). Scripts read secrets from it and create Kubernetes secrets. We use Vault's **dev mode**: it starts unsealed and ready, but it keeps data only in memory, so it is empty after every restart and has no TLS. That is fine for this project, and you should say so honestly in the viva. A real setup would use a server with persistent storage and auto-unseal.

### Prerequisites

Docker running.

### Steps

1. Choose a throwaway root token for this window only (do not reuse a real password). Then start Vault, bound to your own machine only:

   ```powershell
   $env:VAULT_TOKEN = "dev-" + (-join ((48..57) + (97..122) | Get-Random -Count 16 | ForEach-Object { [char]$_ }))
   docker run -d --name cloudcart-vault --cap-add=IPC_LOCK -p 127.0.0.1:8200:8200 `
       -e VAULT_DEV_ROOT_TOKEN_ID=$env:VAULT_TOKEN -e VAULT_DEV_LISTEN_ADDRESS=0.0.0.0:8200 `
       hashicorp/vault:2.2.2 server -dev
   ```

   Save these lines as `local/vault/docker-run.ps1` and run it from there next time. In a new window, read the token back from the running container:

   ```powershell
   $env:VAULT_TOKEN = docker exec cloudcart-vault printenv VAULT_DEV_ROOT_TOKEN_ID
   ```

   Check it started:

   ```powershell
   docker logs cloudcart-vault --tail 5
   ```

   You should see that Vault is unsealed, running in dev mode, and the root token line (it is your `VAULT_TOKEN`).

2. A helper to run the Vault command inside the container. It is at the top of every script that needs Vault. Also type it into your window whenever you want to use `vlt` by hand:

   ```powershell
   # Runs the vault command inside the container, using your token.
   function vlt { docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN=$env:VAULT_TOKEN cloudcart-vault vault @args }
   ```

   Try it:

   ```powershell
   vlt kv put -mount=secret cloudcart/test hello=world
   vlt kv get -mount=secret -field=hello cloudcart/test
   ```

   The second command prints `world`. (`-mount=secret` is the KV version 2 store that dev mode mounts at `secret/`.)

3. `local/vault/secrets.example.json` (only example values; the real file `local/vault/secrets.json` is ignored by Git. Check with `git check-ignore -v local/vault/secrets.json`; if it prints nothing, ask Niraj to add it to `.gitignore` before you create the real file):

   ```json
   {
     "backup": {
       "aws_access_key_id": "REPLACE_ME",
       "aws_secret_access_key": "REPLACE_ME",
       "aws_region": "us-east-1",
       "s3_bucket": "REPLACE_ME",
       "azure_account": "REPLACE_ME",
       "azure_sas_url": "REPLACE_ME",
       "gcs_bucket": "REPLACE_ME",
       "gcs_key_b64": "REPLACE_ME"
     },
     "monitoring": {
       "slack_webhook_url": "REPLACE_ME",
       "grafana_remote_write_url": "REPLACE_ME",
       "grafana_instance_id": "REPLACE_ME",
       "grafana_token": "REPLACE_ME"
     }
   }
   ```

   `gcs_key_b64` is the Google key file turned into text so it fits on one line (you get the file in task 3A, step 8; leave `REPLACE_ME` until then):

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("$env:USERPROFILE\cloudcart-secrets\gcs-key.json"))
   ```

4. `scripts/vault-seed.ps1`: puts the secrets in Vault. The database passwords are created at random if they are not there yet:

   ```powershell
   # Fills Vault. Usage: $env:VAULT_TOKEN = "..." ; .\scripts\vault-seed.ps1
   # "Continue" (not "Stop"): the first check below is EXPECTED to fail on a new Vault,
   # and in Windows PowerShell 5.1 "Stop" would end the script there.
   $ErrorActionPreference = "Continue"
   function vlt { docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN=$env:VAULT_TOKEN cloudcart-vault vault @args }
   function New-Password { -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ }) }

   # Stop if Vault does not answer. Otherwise the next check would look like "no passwords yet".
   vlt token lookup | Out-Null
   if ($LASTEXITCODE -ne 0) { Write-Output "Vault does not answer. Is the container running, and is VAULT_TOKEN set in this window?"; exit 1 }

   # 1. Database passwords: keep the existing ones, or make new ones.
   vlt kv get -mount=secret -field=postgres_password cloudcart/db 2>$null | Out-Null
   if ($LASTEXITCODE -ne 0) {
       vlt kv put -mount=secret cloudcart/db postgres_password=$(New-Password) catalog_db_password=$(New-Password) orders_db_password=$(New-Password) | Out-Null
       Write-Output "Created new database passwords in Vault."
   }

   # 2. Everything else comes from the git-ignored file.
   $file = "local/vault/secrets.json"
   if (Test-Path $file) {
       $data = Get-Content $file -Raw | ConvertFrom-Json
       foreach ($group in "backup", "monitoring") {
           if (-not $data.$group) { continue }   # a teammate may fill only the part they own
           $pairs = @()
           $data.$group.PSObject.Properties | ForEach-Object { $pairs += "$($_.Name)=$($_.Value)" }
           vlt kv put -mount=secret "cloudcart/$group" @pairs | Out-Null
           Write-Output "Stored cloudcart/$group ($($pairs.Count) values)."
       }
   } else {
       Write-Output "No ${file}: only the database passwords were stored."
   }
   ```

5. `scripts/vault-render-values.ps1`: creates the git-ignored file that Helm reads (so that nobody uses `--set` with passwords):

   ```powershell
   # Writes secrets.<cloud>.local.yaml from Vault. Usage: .\scripts\vault-render-values.ps1 -Cloud azure
   param([Parameter(Mandatory)][string]$Cloud)
   $ErrorActionPreference = "Stop"
   function vlt { docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN=$env:VAULT_TOKEN cloudcart-vault vault @args }

   $pg  = vlt kv get -mount=secret -field=postgres_password cloudcart/db
   if ($LASTEXITCODE -ne 0) { throw "No passwords in Vault. Run vault-seed.ps1 first." }
   $cat = vlt kv get -mount=secret -field=catalog_db_password cloudcart/db
   $ord = vlt kv get -mount=secret -field=orders_db_password cloudcart/db

   $out = "secrets.$Cloud.local.yaml"
   @"
   secrets:
     postgresPassword: "$pg"
     catalogDbPassword: "$cat"
     ordersDbPassword: "$ord"
   "@ | Set-Content -Path $out
   git check-ignore -q $out
   if ($LASTEXITCODE -ne 0) { Remove-Item $out; throw "$out is not ignored by Git. Deleted. Ask Niraj to add *.local.yaml to .gitignore." }
   Write-Output "Wrote $out"
   ```

   The other guides create this file with random passwords, so nobody has to wait for your script.

   **Postgres takes its passwords only on its first start**, and dev-mode Vault makes new ones after every restart. So create this file only for a **new** installation. On a running cluster keep the file that it was installed with; a new one would lock the app out of its database.

6. Run both:

   ```powershell
   .\scripts\vault-seed.ps1
   .\scripts\vault-render-values.ps1 -Cloud test
   ```

### Check that it is done

- `vlt kv get -mount=secret cloudcart/db` lists three password fields (this shows the values: do not screenshot them; show only the field names).
- `secrets.test.local.yaml` exists and `git status` does **not** list it. Delete it afterwards.
- Explain in the pull request: why dev mode, what is lost at restart (everything: run `vault-seed.ps1` again).

### Common errors

| Message | Fix |
|---|---|
| `port is already allocated` | Another container uses 8200. `docker rm -f cloudcart-vault` and start again |
| `permission denied` / `missing client token` | `$env:VAULT_TOKEN` must be set in this window and equal the token Vault started with (`docker logs cloudcart-vault`) |
| `no handler for route` | The path must use `-mount=secret` |
| Values empty after restarting Docker | Dev mode keeps nothing. Run the seed script again |

### Cost and clean-up

Free. Stop and delete: `docker rm -f cloudcart-vault`.

### Pull request checklist

- [ ] Scripts and example JSON only; `git status` shows no real secrets
- [ ] Output of the seed script (without values)
- [ ] How to run and destroy written down
- [ ] Real cost so far: 0

## 4A. Task 3A: create the three backup buckets

### Goal and why it matters

The backups must live in three different clouds, and the buckets must not be created by the people whose clusters are being backed up. You own all three buckets. Each is described in Terraform in one folder, `infra/live/ops/`, with one state file (`ops/terraform.tfstate`). The cloud owners give you **temporary** permission in their own account (privately, never committed). The backup job then gets a key that works for **one bucket only**. After the submission, all your access is removed.

### What you ask for, and from whom

Send each owner this list on 21 or 22 Dec. Ask for it by 24 Dec.

| From | What to ask | What it allows |
|---|---|---|
| `shaikhniraj` (AWS) | The key of the IAM user `mueen-ops`, which can create one S3 bucket and one IAM user; plus an EKS access entry for you on the CloudCart cluster | The S3 bucket and `kubectl` on EKS |
| `sachindew077-byte` (Azure) | Your email invited as a guest in the tenant; Contributor on the resource group `cloudcart-azure-data` only; the role "Azure Kubernetes Service Cluster Admin Role" on the AKS cluster; the tenant ID and the subscription ID | The storage account and `kubectl` on AKS |
| `mahidev0` (GCP) | Your Google account added to the project with roles to create a bucket, a service account and its key, and use GKE (five roles, listed in `gcp.md`, task A part 2); the project ID | The bucket, the service account and `kubectl` on GKE |

They do this with the commands in their own guides. You never receive anybody's password: on Azure and Google you sign in with your own account, on AWS you get a separate user with its own key. If anything is missing, the error names the missing permission; copy it into your message.

### Prerequisites

Section 2 done; state access works (Part 2 of [state-access.md](../state-access.md), profile `cloudcart-state`); the Vault scripts of task 2 are on `main`.

### Steps

1. Sign in to each cloud with your own account (never use someone else's login):

   ```powershell
   az login --tenant TENANT_ID                  # TENANT_ID: ask sachindew077-byte privately
   az account set --subscription SUBSCRIPTION_ID # also from sachindew077-byte
   gcloud auth login
   gcloud config set project PROJECT_ID         # ask mahidev0 privately
   gcloud auth application-default login        # Terraform uses this one
   gcloud auth application-default set-quota-project PROJECT_ID
   aws configure --profile cloudcart-ops      # access key id and secret that Niraj sent you privately (IAM user mueen-ops)
   ```

   You should see your account name in `az account show`, `gcloud auth list` and `aws sts get-caller-identity --profile cloudcart-ops`.

2. Branch and folder:

   ```powershell
   git switch main
   git pull
   git switch -c feat/ops-buckets
   New-Item -ItemType Directory -Force infra/live/ops | Out-Null
   ```

3. `infra/live/ops/main.tf`. One state, three providers. The backend values are never written into the file (ask Niraj for the bucket name privately):

   ```hcl
   terraform {
     required_version = ">= 1.10"
     backend "s3" {
       key          = "ops/terraform.tfstate"
       region       = "us-east-1" # same region as the state bucket (docs/state-access.md)
       use_lockfile = true
       encrypt      = true
     }
     required_providers {
       aws     = { source = "hashicorp/aws", version = ">= 6.0" }
       azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
       google  = { source = "hashicorp/google", version = "~> 6.0" }
       grafana = { source = "grafana/grafana", version = "~> 5.0" } # used by alerts.tf (task 6)
     }
   }

   variable "azure_subscription_id" {
     type    = string
     default = "00000000-0000-0000-0000-000000000000" # placeholder until you have access; real value is set in a git-ignored tfvars file
   }
   variable "gcp_project_id" {
     type    = string
     default = "placeholder-project" # same: set the real value in terraform.tfvars
   }
   variable "azure_resource_group" {
     type    = string
     default = "cloudcart-azure-data"
   }
   variable "bucket_suffix" {
     type        = string
     description = "Short random text so that bucket names are globally unique, e.g. 7f3a"
   }

   provider "aws" {
     region  = "us-east-1" # region of the VPC and EKS cluster in infra/live/aws
     profile = "cloudcart-ops"
     default_tags {
       tags = { project = "cloudcart", managed = "terraform" }
     }
   }
   provider "azurerm" {
     features {}
     subscription_id = var.azure_subscription_id
     # You only have Contributor on one resource group, so you cannot register resource providers
     # for the whole subscription. sachindew077-byte registers Microsoft.Storage (azure.md, task A).
     resource_provider_registrations = "none"
   }
   provider "google" {
     project = var.gcp_project_id
     region  = "us-central1" # the GKE region used in gcp.md
   }
   ```

   The real values go in `infra/live/ops/terraform.tfvars`. Check that `git check-ignore -v infra/live/ops/terraform.tfvars` prints a rule, then write:

   ```hcl
   bucket_suffix         = "7f3a"            # choose your own: 4 to 8 lowercase letters and digits
   azure_subscription_id = "SUBSCRIPTION_ID"
   gcp_project_id        = "PROJECT_ID"
   ```

4. `infra/live/ops/s3.tf`:

   ```hcl
   resource "aws_s3_bucket" "backup" {
     bucket        = "cloudcart-backups-${var.bucket_suffix}"
     force_destroy = true # so that terraform destroy also removes the dumps
   }

   resource "aws_s3_bucket_public_access_block" "backup" {
     bucket                  = aws_s3_bucket.backup.id
     block_public_acls       = true
     block_public_policy     = true
     ignore_public_acls      = true
     restrict_public_buckets = true
   }

   # Delete old dumps after 7 days: this keeps the cost close to zero
   resource "aws_s3_bucket_lifecycle_configuration" "backup" {
     bucket = aws_s3_bucket.backup.id
     rule {
       id     = "expire-old-dumps"
       status = "Enabled"
       filter {}
       expiration { days = 7 }
     }
   }

   data "aws_caller_identity" "current" {}

   resource "aws_iam_user" "backup" {
     name = "cloudcart-backup-job"
     # The upper limit of what this user can ever do. Niraj created this policy (niraj.md, 6a);
     # AWS refuses to let you create the user without it.
     permissions_boundary = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/cloudcart-backup-boundary"
   }

   data "aws_iam_policy_document" "backup" {
     statement {
       actions   = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
       resources = [aws_s3_bucket.backup.arn, "${aws_s3_bucket.backup.arn}/*"]
     }
   }

   resource "aws_iam_user_policy" "backup" {
     name   = "one-bucket-only"
     user   = aws_iam_user.backup.name
     policy = data.aws_iam_policy_document.backup.json
   }
   ```

   The access key is **not** created in Terraform (it would be written into the state). You create it with the CLI in step 8.

5. `infra/live/ops/blob.tf`. Azure has no default tags, so tags are on each resource:

   ```hcl
   locals {
     azure_tags = { project = "cloudcart", managed = "terraform" }
   }

   data "azurerm_resource_group" "data" {
     name = var.azure_resource_group
   }

   resource "azurerm_storage_account" "backup" {
     name                     = "cloudcartbk${var.bucket_suffix}" # 3-24 characters, lowercase letters and digits only
     resource_group_name      = data.azurerm_resource_group.data.name
     location                 = data.azurerm_resource_group.data.location
     account_tier             = "Standard"
     account_replication_type = "LRS"
     min_tls_version          = "TLS1_2"
     tags                     = local.azure_tags
   }

   # Delete old dumps after 7 days, like S3 and GCS
   resource "azurerm_storage_management_policy" "backup" {
     storage_account_id = azurerm_storage_account.backup.id
     rule {
       name    = "expire-old-dumps"
       enabled = true
       filters {
         blob_types   = ["blockBlob"]
         prefix_match = ["backups/dumps"]
       }
       actions {
         base_blob { delete_after_days_since_modification_greater_than = 7 }
       }
     }
   }

   resource "azurerm_storage_container" "backup" {
     name                  = "backups"
     storage_account_id    = azurerm_storage_account.backup.id
     container_access_type = "private"
   }
   ```

6. `infra/live/ops/gcs.tf`. GCP uses labels instead of tags:

   ```hcl
   resource "google_storage_bucket" "backup" {
     name                        = "cloudcart-backups-${var.bucket_suffix}"
     location                    = "US-CENTRAL1" # same region as the GKE cluster in gcp.md
     uniform_bucket_level_access = true
     force_destroy               = true # so that terraform destroy also removes the dumps
     labels                      = { project = "cloudcart", managed = "terraform" }
     lifecycle_rule {
       condition { age = 7 }
       action { type = "Delete" }
     }
   }

   resource "google_service_account" "backup" {
     account_id   = "cloudcart-backup-job"
     display_name = "CloudCart backup job"
   }

   resource "google_storage_bucket_iam_member" "backup" {
     bucket = google_storage_bucket.backup.name
     role   = "roles/storage.objectAdmin" # only on this one bucket
     member = "serviceAccount:${google_service_account.backup.email}"
   }
   ```

   `infra/live/ops/outputs.tf` (names only, no secrets):

   ```hcl
   output "s3_bucket" {
     value = aws_s3_bucket.backup.bucket
   }

   output "azure_account" {
     value = azurerm_storage_account.backup.name
   }

   output "gcs_bucket" {
     value = google_storage_bucket.backup.name
   }
   ```

7. Apply **one cloud at a time**, so that a missing permission in one cloud does not block the others:

   ```powershell
   $env:ARM_SUBSCRIPTION_ID = "SUBSCRIPTION_ID"
   terraform -chdir=infra/live/ops init "-backend-config=bucket=BUCKET_NAME" "-backend-config=profile=cloudcart-state"
   terraform fmt -recursive infra/live/ops
   terraform -chdir=infra/live/ops validate
   terraform -chdir=infra/live/ops apply "-target=aws_s3_bucket_public_access_block.backup" "-target=aws_s3_bucket_lifecycle_configuration.backup" "-target=aws_iam_user_policy.backup"
   ```

   Read the plan before you type `yes`: only AWS things. (`BUCKET_NAME` is the state bucket; Niraj sent it to you privately.) `-target` also creates what a resource needs, but not what needs it. That is why each resource that nothing else depends on is named; the bucket and the IAM user come with them. Then Azure:

   ```powershell
   terraform -chdir=infra/live/ops apply "-target=azurerm_storage_container.backup" "-target=azurerm_storage_management_policy.backup"
   ```

   Then Google:

   ```powershell
   terraform -chdir=infra/live/ops apply "-target=google_storage_bucket_iam_member.backup"
   ```

   When all three work, finish with a plain run, which also writes the outputs. After it, `plan` must say "No changes":

   ```powershell
   terraform -chdir=infra/live/ops apply
   terraform -chdir=infra/live/ops plan
   ```

   If one cloud's access comes late, go on with the other two; the backup job needs all three only at the end (see "Azure or Google is late" under Common errors).

8. Create the credentials for the job **outside the repository and outside the state**. Keep the files in a folder such as `$env:USERPROFILE\cloudcart-secrets`:

   ```powershell
   New-Item -ItemType Directory -Force "$env:USERPROFILE\cloudcart-secrets" | Out-Null

   # AWS: access key for the one-bucket user. Read the output once and put it in local/vault/secrets.json
   aws iam create-access-key --user-name cloudcart-backup-job --profile cloudcart-ops

   # GCP: key file for the one-bucket service account
   gcloud iam service-accounts keys create "$env:USERPROFILE\cloudcart-secrets\gcs-key.json" --iam-account=cloudcart-backup-job@PROJECT_ID.iam.gserviceaccount.com

   # Azure: a revocable SAS for the container. First a stored access policy, then the SAS that uses it
   $exp = (Get-Date).ToUniversalTime().AddDays(10).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
   az storage container policy create --account-name ACCOUNT --container-name backups --name backup-job --permissions racwl --expiry $exp --auth-mode key
   az storage container generate-sas --account-name ACCOUNT --name backups --policy-name backup-job --https-only --auth-mode key -o tsv
   ```

   Use `--auth-mode key` (the CLI fetches the account key itself, which Contributor allows): a user-delegation SAS (`--as-user`) cannot use a stored access policy, and `--auth-mode login` would need a Storage Blob Data role that Contributor does not include. A new stored policy needs about 30 seconds before it works. Never print the account key. The SAS stops working after 10 days (31 Dec if you make it today, 21 Dec): that is on purpose. Names to replace: `ACCOUNT` (storage account), `PROJECT_ID`. The SAS is revoked at any time by deleting the stored policy (`az storage container policy delete ... --name backup-job`).

9. Put the values into `local/vault/secrets.json` and run `.\scripts\vault-seed.ps1` (task 2). Add exactly the field names of `secrets.example.json` (group `backup`): `aws_access_key_id`, `aws_secret_access_key`, `aws_region`, `s3_bucket`, `azure_account`, `azure_sas_url` (`https://ACCOUNT.blob.core.windows.net/backups?` followed by the SAS, without quotes), `gcs_bucket`, `gcs_key_b64`. Then delete any text file that held the raw values.

10. Prove that each key works for **one bucket only**. For S3, save the new key under a temporary profile, then test:

    ```powershell
    aws configure --profile cloudcart-backup-test
    aws s3 ls s3://cloudcart-backups-SUFFIX --profile cloudcart-backup-test
    aws s3 ls s3://BUCKET_NAME --profile cloudcart-backup-test
    ```

    The first `ls` prints nothing (the bucket is empty) and no error; the second must print `AccessDenied`. Then delete the block `[cloudcart-backup-test]` from the files `credentials` and `config` in `$env:USERPROFILE\.aws`.

    For Azure (run it in a window where `vlt` is defined, task 2, step 2):

    ```powershell
    $env:RCLONE_CONFIG_AZ_TYPE = "azureblob"
    $env:RCLONE_CONFIG_AZ_SAS_URL = (vlt kv get -mount=secret -field=azure_sas_url cloudcart/backup)
    rclone lsf az:backups
    rclone lsf az:another-container
    Remove-Item Env:RCLONE_CONFIG_AZ_SAS_URL
    ```

    The first `lsf` prints no error, the second must print an error. For Google, use the key for a moment, then go back to your own account:

    ```powershell
    gcloud auth activate-service-account --key-file="$env:USERPROFILE\cloudcart-secrets\gcs-key.json"
    gcloud storage ls gs://cloudcart-backups-SUFFIX
    gcloud storage buckets list --project=PROJECT_ID
    gcloud auth revoke cloudcart-backup-job@PROJECT_ID.iam.gserviceaccount.com
    gcloud config set account YOUR_GOOGLE_EMAIL
    ```

    The first command prints no `403`; the list of all buckets must fail with `403`.

11. Connect `kubectl` to the clusters. Each owner tells you when a cluster is up; repeat the command after every restart of that cluster:

    ```powershell
    aws eks update-kubeconfig --region us-east-1 --name cloudcart-aws --alias cloudcart-aws --profile cloudcart-ops
    ```

    ```powershell
    az aks get-credentials --resource-group cloudcart-azure-rg --name cloudcart-azure --admin --overwrite-existing
    ```

    ```powershell
    gcloud container clusters get-credentials cloudcart-gcp --zone us-central1-a --project PROJECT_ID
    kubectl config delete-context cloudcart-gcp
    kubectl config rename-context gke_PROJECT_ID_us-central1-a_cloudcart-gcp cloudcart-gcp
    ```

    (`delete-context` prints an error the first time: ignore it.) From now on the names are:

    | Cluster | Context name in your commands |
    |---|---|
    | EKS | `cloudcart-aws` |
    | AKS | `cloudcart-azure-admin` |
    | GKE | `cloudcart-gcp` |
    | kind (test on your laptop) | `kind-cc-test` |

    Test each with `kubectl --context cloudcart-aws get nodes`.

### Check that it is done

- `terraform plan` in `infra/live/ops` shows no changes.
- Three empty buckets exist (screenshot of the Azure and Google pages with the ids covered; for S3 the output of `aws s3 ls` from step 10, because `mueen-ops` cannot open the AWS console).
- The wrong-bucket test fails for S3, Azure and Google.
- `kubectl get nodes` works for each cluster that is up.
- No secret in `git status`, `git diff` or the plan output you paste.

### Common errors and fixes

| Error | Cause and fix |
|---|---|
| Azure or Google is late | Apply the clouds you have with `-target`. In `cronjob.yaml` (task 3) take the missing destination out of the `for dest in` line for now, and put it back later |
| `AccessDenied` on `iam:CreateUser` | The `permissions_boundary` line is missing or misspelt, or Niraj has not created the policy `cloudcart-backup-boundary` yet |
| `AuthorizationFailed` on the Azure resource group | Contributor was given on the wrong scope. Ask for it on `cloudcart-azure-data` |
| `Error 403` on `storage.buckets.create` | The GCP role is missing; copy the message to `mahidev0` |
| `BucketAlreadyExists` or `409` | Names are global: change `bucket_suffix` |
| `The storage account name is invalid` | Only 3-24 lowercase letters and digits |
| `Error acquiring the state lock` | Someone else is applying, or a failed run left `ops/terraform.tfstate.tflock`. Wait; if sure no one runs, `terraform force-unlock LOCK_ID` |
| `AccessDenied` on the state bucket | Your profile is wrong, or your key is not `ops/terraform.tfstate` (ask Niraj) |
| `terraform destroy` fails with `BucketNotEmpty` | `force_destroy` was added after the last apply. Run `apply`, then `destroy`, or empty it first: `aws s3 rm s3://BUCKET --recursive --profile cloudcart-ops` |
| Provider asks for `subscription_id` | Set `azure_subscription_id` in `terraform.tfvars` |

### Cost

A few dumps of a few megabytes with 7-day expiry cost cents. S3 and GCS free tiers cover this; Azure LRS storage is about $0.02 per GB-month. Real cost: record it for `docs/cost.md`.

### Clean-up (30 Dec, after the evidence is saved)

First destroy the alerts (task 6, clean-up). Delete the keys that Terraform does not know about, then destroy the rest. `destroy` also deletes the dumps in the three buckets:

```powershell
aws iam list-access-keys --user-name cloudcart-backup-job --profile cloudcart-ops
aws iam delete-access-key --user-name cloudcart-backup-job --access-key-id KEY_ID --profile cloudcart-ops
terraform -chdir=infra/live/ops destroy
```

(The Google key and the SAS disappear with the service account and the storage account.) Set the variables of task 6, step 7 first: it is one state. Check that nothing is left; the first command must say `NoSuchBucket`, the second must print nothing, the third must say `404`:

```powershell
aws s3 ls s3://cloudcart-backups-SUFFIX --profile cloudcart-ops
az storage account list --resource-group cloudcart-azure-data -o table
gcloud storage ls gs://cloudcart-backups-SUFFIX
```

Then ask the three owners to remove your access (they have the commands) and delete the folder `$env:USERPROFILE\cloudcart-secrets`.

### Branch and pull request

Branch `feat/ops-buckets`. Checklist:

- [ ] `terraform fmt -check` and `validate` pass
- [ ] `terraform plan` shows no changes after the apply
- [ ] No keys, SAS, tfvars or account ids in the diff
- [ ] Screenshot of the three buckets and of the failed wrong-bucket test (ids covered)
- [ ] How to run and destroy
- [ ] Real cost so far

## 5. Task 3: backup CronJob to S3, Blob and GCS

### Goal and why it matters

Every 15 minutes a Kubernetes job on the **AWS** cluster dumps Postgres and copies the dump to three clouds. If AWS is lost, Azure or GCP still has data at most 15 minutes old (the "RPO"). The tool `rclone` speaks to all three storage systems with one command.

### What you need

| Item | From | By |
|---|---|---|
| The three buckets and their one-bucket credentials | **You** (task 3A) | 24 Dec |
| EKS cluster with CloudCart installed, namespace `cloudcart`, secret `cloudcart-db`, service `postgres` | `shaikhniraj` | 24 Dec |

You created the credentials yourself in task 3A and stored them in Vault. If you restarted Vault since then, run `.\scripts\vault-seed.ps1` again.

How the pieces fit: an init container (the official `postgres:16-alpine` image) runs `pg_dump` into a shared temporary folder; the main container (the `rclone/rclone` image) copies the file to the three destinations. If any copy fails, the job fails, so the "backup age" alert catches it.

### Steps

1. Create `k8s/platform/backup/cronjob.yaml`:

   ```yaml
   # Database backup every 15 minutes. Apply ONLY on the AWS cluster.
   apiVersion: batch/v1
   kind: CronJob
   metadata:
     name: postgres-backup
     namespace: cloudcart
     labels:
       app: postgres-backup
       project: cloudcart
       managed: kubectl
   spec:
     schedule: "*/15 * * * *"        # every 15 minutes (UTC)
     concurrencyPolicy: Forbid        # never two backups at the same time
     startingDeadlineSeconds: 300     # skip a run that could not start within 5 minutes
     successfulJobsHistoryLimit: 3    # keep the last 3 finished jobs (for logs)
     failedJobsHistoryLimit: 3
     jobTemplate:
       spec:
         backoffLimit: 1              # retry once if it fails
         activeDeadlineSeconds: 600   # kill a job that runs longer than 10 minutes
         template:
           spec:
             restartPolicy: Never
             volumes:
               - name: dump           # shared temporary folder
                 emptyDir: {}
               - name: gcs-key
                 secret:
                   secretName: backup-gcs-key
             initContainers:
               - name: dump
                 image: postgres:16-alpine     # the same version as the database
                 env:
                   - name: PGHOST
                     value: postgres            # the database Service (a parameter: it will change with CloudNativePG)
                   - name: PGUSER
                     value: postgres
                   - name: PGDATABASE
                     value: cloudcart
                   - name: PGPASSWORD
                     valueFrom:
                       secretKeyRef:
                         name: cloudcart-db    # created by the chart
                         key: POSTGRES_PASSWORD
                 command: ["sh", "-c"]
                 args:
                   - |
                     set -eu
                     # A new, not yet restored database has no orders. Never copy it over a good backup.
                     orders=$(psql -Atc "select count(*) from orders.orders")
                     if [ "$orders" -eq 0 ]; then echo "No orders in the database: backup refused. Restore first."; exit 1; fi
                     pg_dump -Fc -f /dump/latest.dump
                     ls -l /dump
                 volumeMounts:
                   - { name: dump, mountPath: /dump }
             containers:
               - name: upload
                 image: rclone/rclone:1.76.1  # based on Alpine Linux, so it has /bin/sh
                 command: ["/bin/sh", "-c"]
                 envFrom:
                   - secretRef:
                       name: backup-remotes   # rclone settings and bucket paths (see backup-secrets.ps1)
                 args:
                   - |
                     set -u
                     stamp=$(date -u +%Y%m%d-%H%M%S)
                     fail=0
                     for dest in "$DEST_S3" "$DEST_AZURE" "$DEST_GCS"; do
                       # one copy with a time stamp (history) and one named latest.dump (used by the restore)
                       rclone copyto /dump/latest.dump "$dest/cloudcart-$stamp.dump" || fail=1
                       rclone copyto /dump/latest.dump "$dest/latest.dump" || fail=1
                       echo "== $dest"; rclone lsf "$dest" | tail -n 3
                     done
                     exit $fail
                 volumeMounts:
                   - { name: dump, mountPath: /dump, readOnly: true }
                   - { name: gcs-key, mountPath: /secrets, readOnly: true }
   ```

   Why it is written this way: `copyto` writes to the exact name; `latest.dump` always points at the newest file; `|| fail=1` tries all three clouds even if one fails, then fails the job at the end. The check for orders protects the good backups when somebody starts the CronJob before the restore.

2. `scripts/backup-secrets.ps1` creates the two Kubernetes secrets from Vault (no secret ever touches a file in the repository):

   ```powershell
   # Creates the Kubernetes secrets for the backup job from Vault.
   # Usage: .\scripts\backup-secrets.ps1 -Context cloudcart-aws            (the real job)
   #        .\scripts\backup-secrets.ps1 -Context kind-cc-test -Local      (test with local folders, no cloud)
   param(
       [Parameter(Mandatory)][string]$Context,
       [string]$Namespace = "cloudcart",
       [switch]$Local
   )
   $ErrorActionPreference = "Stop"
   function vlt { docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN=$env:VAULT_TOKEN cloudcart-vault vault @args }
   function Get-Field($name) {
       $value = vlt kv get -mount=secret "-field=$name" cloudcart/backup
       if ($LASTEXITCODE -ne 0 -or -not $value -or $value -eq "REPLACE_ME") { throw "Vault has no value for $name. Fill local/vault/secrets.json and run vault-seed.ps1." }
       $value
   }

   $envFile = Join-Path $env:TEMP "backup-remotes.env"
   $keyFile = Join-Path $env:TEMP "gcs-key.json"
   try {
       if ($Local) {
           # Test mode: three "remotes" are plain folders inside the pod.
           @(
               "RCLONE_CONFIG_S3_TYPE=local", "RCLONE_CONFIG_AZURE_TYPE=local", "RCLONE_CONFIG_GCS_TYPE=local",
               "DEST_S3=s3:/tmp/test-s3/dumps", "DEST_AZURE=azure:/tmp/test-azure/dumps", "DEST_GCS=gcs:/tmp/test-gcs/dumps"
           ) | Set-Content $envFile
           Set-Content $keyFile "{}"
       } else {
           $bucketS3  = Get-Field "s3_bucket"
           $bucketGcs = Get-Field "gcs_bucket"
           @(
               "RCLONE_CONFIG_S3_TYPE=s3",
               "RCLONE_CONFIG_S3_PROVIDER=AWS",
               "RCLONE_CONFIG_S3_NO_CHECK_BUCKET=true",   # the key is limited to one bucket: do not try to check or create it
               "RCLONE_CONFIG_S3_REGION=$(Get-Field 'aws_region')",
               "RCLONE_CONFIG_S3_ACCESS_KEY_ID=$(Get-Field 'aws_access_key_id')",
               "RCLONE_CONFIG_S3_SECRET_ACCESS_KEY=$(Get-Field 'aws_secret_access_key')",
               "RCLONE_CONFIG_AZURE_TYPE=azureblob",
               "RCLONE_CONFIG_AZURE_SAS_URL=$(Get-Field 'azure_sas_url')",
               "RCLONE_CONFIG_AZURE_NO_CHECK_CONTAINER=true",
               "RCLONE_CONFIG_GCS_TYPE=google cloud storage",
               "RCLONE_CONFIG_GCS_SERVICE_ACCOUNT_FILE=/secrets/key.json",
               "RCLONE_CONFIG_GCS_BUCKET_POLICY_ONLY=true",
               "RCLONE_CONFIG_GCS_NO_CHECK_BUCKET=true",
               "DEST_S3=s3:$bucketS3/dumps",
               "DEST_AZURE=azure:backups/dumps",
               "DEST_GCS=gcs:$bucketGcs/dumps"
           ) | Set-Content $envFile
           [IO.File]::WriteAllBytes($keyFile, [Convert]::FromBase64String((Get-Field "gcs_key_b64")))
       }

       # "dry-run | apply" makes the command safe to run again.
       kubectl --context $Context -n $Namespace create secret generic backup-remotes --from-env-file=$envFile --dry-run=client -o yaml | kubectl --context $Context apply -f -
       kubectl --context $Context -n $Namespace create secret generic backup-gcs-key --from-file=key.json=$keyFile --dry-run=client -o yaml | kubectl --context $Context apply -f -
   } finally {
       Remove-Item $envFile, $keyFile -ErrorAction SilentlyContinue   # never leave secrets on disk
   }
   ```

   Facts this relies on (checked in the rclone documentation): remotes can be defined by environment variables named `RCLONE_CONFIG_<NAME>_TYPE` and `RCLONE_CONFIG_<NAME>_<OPTION>`; the Azure remote can use `sas_url`, and a container-level SAS still needs the container name in the path (`azure:backups/dumps`); the Google remote uses `service_account_file`.

3. Start a local Kubernetes cluster and install CloudCart (free):

   ```powershell
   kind create cluster --name cc-test
   .\scripts\vault-render-values.ps1 -Cloud test
   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace --kube-context kind-cc-test -f secrets.test.local.yaml --set traefik.serviceType=ClusterIP --wait --timeout 10m
   kubectl --context kind-cc-test get pods -n cloudcart
   ```

   All pods are `Running` (migration Jobs `Completed`). The `--set` is only for kind: it has no load balancers, so Helm would wait for one forever.

   The backup refuses an empty database, so place an order. Leave the first command running, and run the smoke test in a second window (stop the first with Ctrl+C afterwards):

   ```powershell
   kubectl --context kind-cc-test -n cloudcart port-forward svc/traefik 8080:80
   ```

   ```powershell
   python scripts/smoke_test.py http://localhost:8080
   ```

4. Create the secrets in **test mode** and apply the CronJob:

   ```powershell
   .\scripts\backup-secrets.ps1 -Context kind-cc-test -Local
   kubectl --context kind-cc-test apply -f k8s/platform/backup/cronjob.yaml
   ```

5. Do not wait 15 minutes: start one job now from the CronJob and read its logs.

   ```powershell
   kubectl --context kind-cc-test -n cloudcart create job backup-now --from=cronjob/postgres-backup
   kubectl --context kind-cc-test -n cloudcart wait --for=condition=complete job/backup-now --timeout=180s
   kubectl --context kind-cc-test -n cloudcart logs job/backup-now -c upload
   ```

   You should see three blocks starting `== s3:/tmp/test-s3/dumps`, `== azure:...`, `== gcs:...`, each listing `latest.dump` and a time-stamped file. The init container log (`-c dump`) shows the size of the dump.

6. On **AWS**, once the cluster, the chart and the credentials exist (24-26 Dec). The very first time there is nothing to restore. Place an order first with `python scripts/smoke_test.py http://AWS_ADDRESS` (the backup refuses a database without orders), then:

   ```powershell
   .\scripts\backup-secrets.ps1 -Context cloudcart-aws
   kubectl --context cloudcart-aws apply -f k8s/platform/backup/cronjob.yaml
   kubectl --context cloudcart-aws -n cloudcart create job backup-now --from=cronjob/postgres-backup
   kubectl --context cloudcart-aws -n cloudcart wait --for=condition=complete job/backup-now --timeout=180s
   kubectl --context cloudcart-aws -n cloudcart logs job/backup-now -c upload
   ```

   Do **not** apply the CronJob to AKS or GKE.

7. Check the three buckets from your laptop:

   ```powershell
   aws s3 ls s3://cloudcart-backups-SUFFIX/dumps/ --profile cloudcart-ops
   az storage blob list --account-name ACCOUNT --container-name backups --prefix dumps/ --auth-mode key -o table
   gcloud storage ls -l gs://cloudcart-backups-SUFFIX/dumps/
   ```

   Each lists `latest.dump` and time-stamped files. Wait 15 minutes and check that a new time-stamped file appears.

### Order after every EKS restart

Niraj destroys EKS at the end of each session, and the database goes with it. A new cluster starts with an **empty** order table. The CronJob refuses to back up a database without orders, but a single new order is enough to replace `latest.dump`. So always:

1. **Before** Niraj destroys EKS: take one last backup, write down the name of the newest time-stamped dump, and only then stop the CronJob:

   ```powershell
   kubectl --context cloudcart-aws -n cloudcart delete job backup-final --ignore-not-found
   kubectl --context cloudcart-aws -n cloudcart create job backup-final --from=cronjob/postgres-backup
   kubectl --context cloudcart-aws -n cloudcart wait --for=condition=complete job/backup-final --timeout=180s
   aws s3 ls s3://cloudcart-backups-SUFFIX/dumps/ --profile cloudcart-ops
   kubectl --context cloudcart-aws -n cloudcart delete cronjob postgres-backup
   ```

   If `wait` ends with a timeout, there is no new dump: read the logs (`logs job/backup-final --all-containers`) and tell Niraj **not** to destroy EKS yet.
2. Niraj starts EKS again and installs the chart (`aws-up.ps1`). Connect `kubectl` again (task 3A, step 11).
3. Restore (the script is in task 4). Name the time-stamped dump to be safe, and check the counts it prints:

   ```powershell
   .\scripts\dr-restore.ps1 -Cloud aws -Context cloudcart-aws -From azure -DumpName cloudcart-YYYYMMDD-HHMMSS.dump
   ```
4. Only now: `backup-secrets.ps1` and the CronJob (step 6), then Prometheus (task 5).

If `latest.dump` was overwritten anyway, nothing is lost: the time-stamped dumps of the last 7 days are still there. Restore one of them with `-DumpName`.

The same order applies when Niraj reinstalls the chart on a running cluster (the change to the StatefulSet, 25-26 Dec): last backup, delete the CronJob, reinstall, restore, CronJob.

### Check that it is done

- `kubectl --context cloudcart-aws get cronjob -n cloudcart` shows `postgres-backup`, `SUSPEND False`, with a recent `LAST SCHEDULE`.
- All three buckets contain `latest.dump` and a file less than 15 minutes old (screenshots or listings).
- A failing copy fails the job: temporarily break one value (for example a wrong SAS URL) in a kind test, run the job, see `Failed`, restore the value.

### Common errors

| Message | Fix |
|---|---|
| `No orders in the database: backup refused` | The database is new: restore first, or, the very first time, place an order with the smoke test |
| `pg_dump: connection refused` / could not translate host `postgres` | The chart is not installed or Postgres is not running; the Service is named `postgres` |
| `password authentication failed` | The secret `cloudcart-db` key `POSTGRES_PASSWORD` is not the real password. Reinstall the chart with the secrets file |
| `didn't find section in config file` | The environment variable remote name must match the path prefix (`s3`, `azure`, `gcs`). Names are case-insensitive in the variable, lowercase in the path |
| Azure `AuthenticationFailed` / `403` | SAS expired or missing `racwl` permission, or the `?` is missing in the URL. Create a new one (task 3A, step 8) |
| GCS `403` or `bucket policy only` errors | The service account has no role on the bucket, or `RCLONE_CONFIG_GCS_BUCKET_POLICY_ONLY=true` is missing |
| S3 `AccessDenied` | The key can only use its own bucket: check the bucket name and the region |
| Job `DeadlineExceeded` | Slow upload. Check the dump size; raise `activeDeadlineSeconds` |

### Cost and clean-up

- Cost: S3, Blob and GCS together cost a few cents (small dumps, 7 days kept by the lifecycle rules you created in task 3A). Copying out of AWS to other clouds costs data-transfer fees, tiny for a few MB. Check the size: `kubectl --context cloudcart-aws -n cloudcart logs job/backup-now -c dump`.
- Clean up on kind: `kind delete cluster --name cc-test`; delete `secrets.test.local.yaml`.
- Clean up on AWS: `kubectl --context cloudcart-aws -n cloudcart delete cronjob postgres-backup` and `kubectl --context cloudcart-aws -n cloudcart delete secret backup-remotes backup-gcs-key`. The dumps in the buckets stay: they are your evidence. At the very end you destroy the buckets yourself (task 3A, clean-up).

### Pull request checklist

- [ ] `k8s/platform/backup/cronjob.yaml` and `scripts/backup-secrets.ps1`; no secrets (`git status`, search the diff for `sv=`, `AKIA`, `private_key`)
- [ ] Output: kind test logs; listing of all three buckets; screenshot of `kubectl get cronjob`
- [ ] How to run (steps 4 to 6, and the order after a restart) and destroy (above)
- [ ] Real cost so far

## 6. Task 4: restore script and a tested restore

### Goal and why it matters

A backup is only worth something if you can restore it, fast, and you have proof. This task gives the team a script that restores the latest dump from a chosen cloud into a chosen cluster, and the times (RTO) and data age (RPO) to put in the report.

### Prerequisites

Task 3 working (dumps in the buckets). You run this script yourself, from your laptop, against the standby clusters, with the cluster access that `sachindew077-byte` and `mahidev0` gave you in task 3A. Your Vault holds all three bucket credentials. At least one standby cluster must be up: the owner runs `azure-up.ps1` or `gcp-up.ps1` while you work and tells you when it is ready, then destroys it when you have finished. Vault seeded.

### Steps

1. `scripts/dr-restore.ps1` (due **26 Dec**: the Azure and GCP owners need it). It runs a Kubernetes Job in the target cluster: an init container (rclone) downloads the dump, then `pg_restore` loads it. The app is stopped during the restore, then started again.

   ```powershell
   # Restores the latest database dump from a cloud's bucket into a cluster's Postgres.
   # Usage: .\scripts\dr-restore.ps1 -Cloud azure -Context cloudcart-azure-admin      (restore from Azure's own bucket)
   #        .\scripts\dr-restore.ps1 -Cloud aws -Context cloudcart-aws -From azure    (rebuild AWS from the Azure copy)
   param(
       [Parameter(Mandatory)][ValidateSet("aws", "azure", "gcp")][string]$Cloud,   # which cluster to restore INTO
       [Parameter(Mandatory)][string]$Context,                                      # kubectl context of that cluster
       [ValidateSet("aws", "azure", "gcp")][string]$From = $Cloud,                  # which bucket to read FROM
       [string]$Namespace = "cloudcart",
       [string]$DumpName = "latest.dump",
       [string[]]$Apps = @("catalog-service", "orders-service", "order-worker")     # deployments that use the database
   )
   $ErrorActionPreference = "Stop"
   function vlt { docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN=$env:VAULT_TOKEN cloudcart-vault vault @args }
   function Get-Field($name) {
       $value = vlt kv get -mount=secret "-field=$name" cloudcart/backup
       if ($LASTEXITCODE -ne 0 -or -not $value -or $value -eq "REPLACE_ME") { throw "Vault has no value for $name. Fill local/vault/secrets.json and run vault-seed.ps1." }
       $value
   }
   $k = @("--context", $Context, "-n", $Namespace)
   $timer = [Diagnostics.Stopwatch]::StartNew()
   $restoreOk = $false

   # Stop early if the cluster does not answer or the chart is not installed there.
   kubectl @k get deploy catalog-service | Out-Null
   if ($LASTEXITCODE -ne 0) { throw "No CloudCart in context $Context. Is the cluster up, and did you connect kubectl (task 3A, step 11)?" }

   # 1. Which bucket do we read, and how do we log in to it?
   $envFile = Join-Path $env:TEMP "restore-remote.env"
   $keyFile = Join-Path $env:TEMP "restore-gcs-key.json"
   switch ($From) {
       "aws"   { $lines = @("RCLONE_CONFIG_SRC_TYPE=s3", "RCLONE_CONFIG_SRC_PROVIDER=AWS", "RCLONE_CONFIG_SRC_NO_CHECK_BUCKET=true", "RCLONE_CONFIG_SRC_REGION=$(Get-Field 'aws_region')",
                            "RCLONE_CONFIG_SRC_ACCESS_KEY_ID=$(Get-Field 'aws_access_key_id')", "RCLONE_CONFIG_SRC_SECRET_ACCESS_KEY=$(Get-Field 'aws_secret_access_key')",
                            "SRC_PATH=SRC:$(Get-Field 's3_bucket')/dumps/$DumpName"); Set-Content $keyFile "{}" }
       "azure" { $lines = @("RCLONE_CONFIG_SRC_TYPE=azureblob", "RCLONE_CONFIG_SRC_SAS_URL=$(Get-Field 'azure_sas_url')", "RCLONE_CONFIG_SRC_NO_CHECK_CONTAINER=true",
                            "SRC_PATH=SRC:backups/dumps/$DumpName"); Set-Content $keyFile "{}" }
       "gcp"   { $lines = @("RCLONE_CONFIG_SRC_TYPE=google cloud storage", "RCLONE_CONFIG_SRC_SERVICE_ACCOUNT_FILE=/secrets/key.json",
                            "RCLONE_CONFIG_SRC_BUCKET_POLICY_ONLY=true", "SRC_PATH=SRC:$(Get-Field 'gcs_bucket')/dumps/$DumpName")
                 [IO.File]::WriteAllBytes($keyFile, [Convert]::FromBase64String((Get-Field "gcs_key_b64"))) }
   }
   $lines | Set-Content $envFile

   # 2. Remember how many copies of each app run now, then stop them (no connections during the restore).
   $replicas = @{}
   foreach ($app in $Apps) {
       $n = kubectl @k get deploy $app -o jsonpath="{.spec.replicas}"
       if (-not $n -or $n -eq "0") { $n = "1" }   # an earlier run was interrupted: do not leave the app at 0
       $replicas[$app] = $n
   }
   foreach ($app in $Apps) { kubectl @k scale deploy $app --replicas=0 | Out-Null }

   try {
       kubectl @k create secret generic restore-remote --from-env-file=$envFile --dry-run=client -o yaml | kubectl --context $Context apply -f - | Out-Null
       kubectl @k create secret generic restore-gcs-key --from-file=key.json=$keyFile --dry-run=client -o yaml | kubectl --context $Context apply -f - | Out-Null

       # 3. The restore Job. --clean --if-exists replaces the tables the migration Jobs created;
       #    --single-transaction undoes everything if there is any error.
       kubectl @k delete job pg-restore --ignore-not-found | Out-Null
       @"
   apiVersion: batch/v1
   kind: Job
   metadata:
     name: pg-restore
     labels: { project: cloudcart, managed: kubectl }
   spec:
     backoffLimit: 0
     activeDeadlineSeconds: 900
     template:
       spec:
         restartPolicy: Never
         volumes:
           - { name: dump, emptyDir: {} }
           - { name: key, secret: { secretName: restore-gcs-key } }
         initContainers:
           - name: download
             image: rclone/rclone:1.76.1
             command: ["/bin/sh", "-c", 'rclone copyto "`$SRC_PATH" /dump/restore.dump && ls -l /dump']
             envFrom: [ { secretRef: { name: restore-remote } } ]
             volumeMounts: [ { name: dump, mountPath: /dump }, { name: key, mountPath: /secrets, readOnly: true } ]
         containers:
           - name: restore
             image: postgres:16-alpine
             env:
               - { name: PGHOST, value: postgres }
               - { name: PGUSER, value: postgres }
               - { name: PGDATABASE, value: cloudcart }
               - name: PGPASSWORD
                 valueFrom: { secretKeyRef: { name: cloudcart-db, key: POSTGRES_PASSWORD } }
             command: ["pg_restore", "-d", "cloudcart", "--clean", "--if-exists", "--single-transaction", "/dump/restore.dump"]   # -d is essential: without it pg_restore only prints SQL and restores nothing
             volumeMounts: [ { name: dump, mountPath: /dump } ]
   "@ | kubectl @k apply -f - | Out-Null

       # Wait until the Job has succeeded or failed (at most 16 minutes).
       for ($i = 0; $i -lt 192; $i++) {
           $state = kubectl @k get job pg-restore -o jsonpath="{.status.succeeded}/{.status.failed}"
           if ($state -like "1/*") { $restoreOk = $true; break }
           if ($state -match "/[1-9]") { break }
           Start-Sleep -Seconds 5
       }
       kubectl @k logs job/pg-restore --all-containers=true
   } finally {
       Remove-Item $envFile, $keyFile -ErrorAction SilentlyContinue   # never leave secrets on disk
       # 4. Start the apps again, whatever happened.
       foreach ($app in $Apps) { kubectl @k scale deploy $app --replicas=$($replicas[$app]) | Out-Null }
   }

   if (-not $restoreOk) { Write-Output "RESTORE FAILED after $([int]$timer.Elapsed.TotalSeconds) s"; exit 1 }

   foreach ($app in $Apps) {
       kubectl @k rollout status deploy/$app --timeout=180s
       if ($LASTEXITCODE -ne 0) { Write-Output "The data is restored, but $app does not start. Look at its logs."; exit 1 }
   }

   # 5. Show what is in the database now, and the time it took.
   kubectl @k exec (kubectl @k get pod -l app=postgres -o name | Select-Object -First 1) -- psql -U postgres -d cloudcart -At -c "select 'products=' || (select count(*) from catalog.products) || ' orders=' || (select count(*) from orders.orders) || ' items=' || (select count(*) from orders.order_items)"
   Write-Output "RESTORE OK in $([int]$timer.Elapsed.TotalSeconds) s (from $From into $Cloud)"
   ```

   Notes: the names in `$Apps` are the deployment names of the chart. The script works because the standby's chart already created the database roles (`catalog_svc`, `orders_svc`) and tables: `pg_restore` keeps the original owners, so those roles must exist. (The chart creates them in the same way as `local/postgres-init.sh`.)

2. Test it with a real standby cluster (the kind test mode cannot be used: its files disappear with the job). Ask the Azure or Google owner to run their `up` script, connect `kubectl` (task 3A, step 11), then:

   ```powershell
   .\scripts\dr-restore.ps1 -Cloud azure -Context cloudcart-azure-admin
   ```

   Expected: the download log (file size), one line with row counts, and `RESTORE OK in NN s`.

3. Compare with the primary. Run the same count on AWS, and note the time of the last dump (task 3, step 7):

   ```powershell
   $pod = kubectl --context cloudcart-aws -n cloudcart get pod -l app=postgres -o name | Select-Object -First 1
   kubectl --context cloudcart-aws -n cloudcart exec $pod -- psql -U postgres -d cloudcart -c "select (select count(*) from catalog.products) as products, (select count(*) from orders.orders) as orders, (select count(*) from orders.order_items) as items;"
   ```

   A difference of at most the orders from the last 15 minutes is expected. **Save this output**: when AWS is destroyed on the game day, it is what you compare with.

4. Run the smoke test against the standby to prove that the app works on restored data: `python scripts/smoke_test.py http://EXTERNAL-IP`. A standby is read-only (`orders.readOnly: true`), so the script prints `PASS` lines and then `SKIP  checkout tests`: that is correct. For the takeover, the owner switches read-only off (their guide, task C) and runs it again: now it ends with `All checks passed.`

5. Repeat for the other standby: `.\scripts\dr-restore.ps1 -Cloud gcp -Context cloudcart-gcp`. Then, together with `shaikhniraj` on 28 Dec, run the full game day and write down the time of every step:

   1. Place an order on AWS, take a last backup, save the counts and the name of the dump.
   2. Niraj destroys EKS (`aws-down.ps1`). This is the "disaster": start the stopwatch.
   3. Restore that dump on Azure and compare the counts. The Azure owner switches read-only off; the smoke test must end with `All checks passed.` Stop the stopwatch: this is the **RTO**. The age of the dump at step 2 is the **RPO**.
   4. Niraj rebuilds AWS (`aws-up.ps1`); restore into it as in "Order after every EKS restart".
   5. **Before** Niraj points the DNS at AWS again, the Azure owner switches read-only back on (their guide, task C). Otherwise orders can still land on Azure.

   A limit of phase 1 to write in the report: orders placed on Azure after the takeover are **not** copied back to AWS by itself. (By hand: dump Azure and restore that dump on AWS. Replication after 30 Dec solves this.)

6. Write `docs/runbooks/backup-restore.md`: what is backed up and how often; where; how to check backup age; the exact restore commands; **your measured numbers** (restore seconds per cloud, dump size, age of the dump at restore time, counts on both sides); what to do when `pg_restore` fails; how to restore into a freshly rebuilt AWS cluster; the limit of phase 1 from step 5.

### Check that it is done

- `dr-restore.ps1` printed `RESTORE OK` on Azure and on GCP; counts match the AWS primary within the 15-minute window.
- The runbook has real numbers.

### Common errors

| Message | Fix |
|---|---|
| `deployments.apps "catalog-service" not found` | The chart is not installed on that cluster, or it is the wrong context |
| `pg_restore: error: role "catalog_svc" does not exist` | The roles are created by the Postgres init script on first start. Reinstall the chart on that cluster (a fresh Postgres) and try again |
| `must be owner of table` | The restore ran as another user. It must use `PGUSER=postgres` as the script does |
| `already exists` messages and rollback | `--clean --if-exists --single-transaction` are all needed together; check the Job's command |
| `unable to open ... key.json` | The GCS key secret is empty or not mounted; check `-From gcp` and Vault `gcs_key_b64` |
| Download `404`/`directory not found` | Nothing was backed up yet, or the path is wrong. List the bucket |
| Job `DeadlineExceeded` | Large dump or slow network; check the init container log |
| Apps stay at 0 replicas | The script restores replicas in `finally`; if you stopped it with Ctrl+C: run the script again, or `kubectl --context CONTEXT -n cloudcart scale deploy NAME --replicas=1` |

### Cost and clean-up

The restore costs only cluster time. Clean up on each standby, so that no key stays there: `kubectl --context CONTEXT -n cloudcart delete job pg-restore` and `kubectl --context CONTEXT -n cloudcart delete secret restore-remote restore-gcs-key`; the cluster owners destroy their clusters.

### Pull request checklist

- [ ] `scripts/dr-restore.ps1` and the runbook; no secrets
- [ ] Output of two restores (Azure, GCP), counts on both sides, times
- [ ] How to run and clean up written down
- [ ] Real cost so far

## 7. Task 5: Prometheus on each cluster, sending to Grafana Cloud

### Goal and why it matters

You cannot run a platform you cannot see. Each cluster runs a small Prometheus in **agent mode** (it collects metrics and sends them away, keeping no database of its own) and sends them to Grafana Cloud (free tier). One dashboard then shows all three clouds, and alerts work without servers of our own.

### What the free tier allows

10,000 active metric series and 14 days of history. Synthetic monitoring is included too, with a monthly number of test runs (100,000 when `PROJECT_PLAN.md` was written; **to verify** on your stack's Usage page: task 6 uses about 86,000 in a full month, so far less in one week). **Ten thousand series is small**: three clusters with every metric would exceed it. So we send only the metrics we use (the `keep` rule in step 4).

### Prerequisites

- Your branch: `git switch main`, `git pull`, `git switch -c feat/monitoring`.
- A Grafana Cloud free account and stack. In the portal: your stack, Prometheus (Details) shows the **remote write URL** and the **instance ID (username)**. Create a **Cloud Access Policy** token with the scope `metrics:write`. Put the three values in `local/vault/secrets.json` under `monitoring`, and run `vault-seed.ps1`.
- A cluster to test on (kind is fine: `kind create cluster --name cc-test`).

### Steps

1. Add the Helm repository and look at the chart (the community Prometheus chart bundles `kube-state-metrics`, which provides pod restarts and CronJob success times; **agent mode does not stop them working**):

   ```powershell
   helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
   helm repo update
   helm show values prometheus-community/prometheus | Select-String -Pattern "defaultFlagsOverride|remoteWrite|persistentVolume" | Select-Object -First 8
   ```

2. Create `k8s/platform/monitoring/prometheus-values.yaml` (no secrets here):

   ```yaml
   # Prometheus in agent mode: collects metrics and sends them to Grafana Cloud. No local database.
   server:
     # Replaces the chart's default flags. Agent mode: no queries, no alerting, no local database.
     defaultFlagsOverride:
       - --agent
       - --config.file=/etc/config/prometheus.yml
       - --storage.agent.path=/data
       - --web.enable-lifecycle     # lets the chart's config reloader tell Prometheus about changes
     persistentVolume:
       enabled: false          # nothing to keep: no PVC, no leftover disk
     resources:
       requests: { cpu: 50m, memory: 128Mi }
       limits: { memory: 384Mi }
   # The chart lists rule files by default, but an agent refuses to start with them.
   serverFiles:
     prometheus.yml:
       rule_files: []
   # We do not use these. Alerts are evaluated in Grafana Cloud.
   alertmanager:
     enabled: false
   prometheus-pushgateway:
     enabled: false
   # Node metrics: CPU and memory of the nodes. kube-state-metrics stays on (default).
   prometheus-node-exporter:
     enabled: true
   ```

3. `scripts/vault-render-monitoring.ps1` writes the second, **git-ignored** values file from Vault, one for each cluster. It contains the token:

   ```powershell
   # Writes prometheus-remote-write.<cloud>.local.yaml from Vault.
   # Usage: .\scripts\vault-render-monitoring.ps1 -Cloud aws
   param([Parameter(Mandatory)][ValidateSet("aws", "azure", "gcp")][string]$Cloud)
   $ErrorActionPreference = "Stop"
   function vlt { docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN=$env:VAULT_TOKEN cloudcart-vault vault @args }
   function Get-Field($name) {
       $value = vlt kv get -mount=secret "-field=$name" cloudcart/monitoring
       if ($LASTEXITCODE -ne 0 -or -not $value -or $value -eq "REPLACE_ME") { throw "Vault has no value for $name. Fill local/vault/secrets.json and run vault-seed.ps1." }
       $value
   }

   $out = "prometheus-remote-write.$Cloud.local.yaml"
   git check-ignore -q $out
   if ($LASTEXITCODE -ne 0) { throw "$out is not ignored by Git. Ask Niraj to add *.local.yaml to .gitignore." }
   # "cloud" tells the three clusters apart in Grafana.
   # The "keep" rule sends only the metrics we use (free tier: 10,000 series).
   @"
   server:
     global:
       external_labels:
         cloud: $Cloud
     remoteWrite:
       - url: "$(Get-Field 'grafana_remote_write_url')"
         basic_auth:
           username: "$(Get-Field 'grafana_instance_id')"
           password: "$(Get-Field 'grafana_token')"
         write_relabel_configs:
           - source_labels: [__name__]
             regex: "up|http_requests_total|http_request_duration_seconds_.*|kube_pod_container_status_restarts_total|kube_pod_status_phase|kube_cronjob_status_last_successful_time|kube_cronjob_created|kube_deployment_status_replicas_available|node_cpu_seconds_total|node_memory_MemAvailable_bytes|node_memory_MemTotal_bytes"
             action: keep
   "@ | Set-Content -Path $out
   Write-Output "Wrote $out"
   ```

   Run it for each cloud: `.\scripts\vault-render-monitoring.ps1 -Cloud aws`, then `azure`, then `gcp`.

4. How the app's metrics get collected: the services expose `/metrics` (counter `http_requests_total` with labels `method`, `route`, `status`, and histogram `http_request_duration_seconds`). The chart's default scrape job `kubernetes-pods` collects pods that have the annotations `prometheus.io/scrape: "true"`, `prometheus.io/port` and `prometheus.io/path`. Niraj adds these annotations to the pods in the chart (25 Dec; port 8000 for the two services, 9100 for `order-worker`, whose metrics you may leave out). Until then, add a fallback scrape job to your values file:

   ```yaml
   extraScrapeConfigs: |
     - job_name: cloudcart-services
       metrics_path: /metrics
       static_configs:
         - targets:
             - catalog-service.cloudcart.svc:8000
             - orders-service.cloudcart.svc:8000
   ```

   Remove it when the annotations exist, or you will count everything twice.

5. Install, first on kind or on the cluster that is up. The two names at the top decide where it goes and under which label:

   ```powershell
   $context = "cloudcart-aws"      # or cloudcart-azure-admin, cloudcart-gcp
   $cloud = "aws"                  # or azure, gcp
   helm upgrade --install prometheus prometheus-community/prometheus -n monitoring --create-namespace --kube-context $context -f k8s/platform/monitoring/prometheus-values.yaml -f "prometheus-remote-write.$cloud.local.yaml"
   kubectl --context $context get pods -n monitoring
   ```

   Expected: the Prometheus server, `kube-state-metrics` and one node-exporter pod for each node, all `Running`. Look for errors:

   ```powershell
   kubectl --context $context logs -n monitoring deploy/prometheus-server -c prometheus-server --tail 20
   ```

   There must be no `401`/`403` from remote write.

6. In Grafana Cloud, Explore, choose the Prometheus data source and run:

   ```
   up{cloud="aws"}
   ```

   (use the label you set). You should see series within two minutes.

7. Install the same on EKS, AKS and GKE when each cluster is up (again after every restart of a cluster). Build the dashboard (Dashboards, New) with these panels:

   | Panel | Query |
   |---|---|
   | Which clouds report | `count by (cloud) (up)` |
   | Requests per second per cloud | `sum by (cloud) (rate(http_requests_total[5m]))` |
   | Error percentage | `100 * sum by (cloud) (rate(http_requests_total{status=~"5.."}[5m])) / sum by (cloud) (rate(http_requests_total[5m]))` |
   | Latency (95th percentile) | `histogram_quantile(0.95, sum by (le, cloud) (rate(http_request_duration_seconds_bucket[5m])))` (also keep the `_bucket` metric in the `keep` regex: it is covered by `http_request_duration_seconds_.*`) |
   | Pod restarts | `sum by (cloud, pod) (increase(kube_pod_container_status_restarts_total[1h]))` |
   | Age of last backup (seconds) | `time() - max(kube_cronjob_status_last_successful_time{cronjob="postgres-backup"})` |
   | Node memory used | `1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes` |

   Export the finished dashboard as JSON (Share, Export) and keep the file in `k8s/platform/monitoring/dashboard.json` if it contains no secrets. Dashboards are imported by hand, not created with Terraform. To see the error panel move, use the test of task 6.

8. Check your series count: Grafana Cloud, your stack, Usage (or the metrics usage dashboard). It must stay well below 10,000. If it climbs, tighten the `keep` rule.

### Check that it is done

One dashboard that shows data from **all three clouds** (screenshot), and the series count from the usage page.

### Common errors

| Message | Fix |
|---|---|
| Server pod `CrashLoopBackOff`, log: `field rule_files is not allowed in agent mode` | The `serverFiles` block of step 2 is missing |
| `CrashLoopBackOff` with another message about agent mode | Remove `defaultFlagsOverride` and `serverFiles`: a normal Prometheus sends to `remoteWrite` too, it only uses more memory |
| `401 Unauthorized` on remote write | Wrong instance ID or token; the token must have metrics write rights |
| `out of order sample` / duplicates | Two Prometheus servers send the same `cloud` label. Each cluster needs a different `cloud` value |
| Pods `Pending`, `Insufficient memory` | Nodes are small. Lower the requests, or disable `prometheus-node-exporter` |
| No `http_requests_total` | Scrape annotations or fallback job missing; check the targets: `kubectl --context CONTEXT -n monitoring port-forward deploy/prometheus-server 9090` and open http://localhost:9090/targets |
| Too many series | Tighten the `keep` rule |

### Cost and clean-up

Cost: free (Grafana Cloud free tier) apart from the memory on the cluster nodes (about 0.3 GB per cluster). Clean up: `helm uninstall prometheus -n monitoring --kube-context CONTEXT`, then the cluster owner destroys the cluster. Nothing creates disks or load balancers.

### Pull request checklist (`feat/monitoring`)

- [ ] `prometheus-values.yaml`, `vault-render-monitoring.ps1` and `dashboard.json` only; no `*.local.yaml`, token or URL in the diff
- [ ] Screenshot: dashboard with all three clouds; series usage
- [ ] How to run and uninstall written down
- [ ] Real cost so far

## 8. Task 6: Slack alerts as code

### Goal and why it matters

Four alerts tell the team when something is wrong. They are written as Terraform so they are reviewed and repeatable. You keep it small on purpose: **four alert rules and one Slack contact point**.

| Alert | Fires when |
|---|---|
| Site down | The outside check of `/api/products/categories` fails for 2 minutes |
| High error rate | More than 5% of requests are errors (5xx) for 5 minutes |
| Crash-looping pods | A pod in `cloudcart` restarted more than 3 times in 15 minutes |
| Backup older than 30 minutes | `postgres-backup` on AWS has not succeeded for 30 minutes |

Two design rules: all alerts treat "no data" as OK, and the backup alert is only for **AWS** (otherwise every end-of-session destroy sends alerts); and "site down" cannot be measured from inside a cluster that is gone, so it uses an outside check.

### Prerequisites

Task 5 done (data in Grafana Cloud). `infra/live/ops` from task 3A is on `main` and in your branch. A Slack workspace.

### Steps

1. Slack: create a channel `#cloudcart-alerts`. Open https://api.slack.com/apps, **Create New App**, From scratch, name `CloudCart alerts`, your workspace. Then **Incoming Webhooks**, switch it on, **Add New Webhook to Workspace**, choose the channel, **Allow**. Copy the webhook URL into `local/vault/secrets.json` under `monitoring.slack_webhook_url` (never into Git or chat) and run `.\scripts\vault-seed.ps1`.

2. "Site down" uses Grafana **Synthetic Monitoring** (in your stack: Testing & synthetics, Synthetics; it asks you to initialise it the first time). Add an HTTP check:

   - Job name `cloudcart-site` (the alert looks for this name).
   - Target `http://AWS_ADDRESS/api/products/categories`, the AWS load balancer address. Keep the AWS address even when the domain works: `app.YOUR_DOMAIN` moves to Azure within minutes, and the alert would miss that AWS is down. Update it after every EKS restart.
   - Frequency 1 minute, two probe locations.

   It produces the metric `probe_success`. This path is used because its answer comes straight from the database, so the check fails when the catalogue service **or** Postgres is down. Two other paths do not work: from outside, `/readyz` reaches the website, which always answers 200, and `/api/info` answers 200 even without a database.

   AWS is destroyed at the end of each session, and then this check fires. **Switch the check off** (Synthetics, the check, Disabled) **before** AWS goes down, and on again, with the new address, when it is up.

3. A Grafana service account token for Terraform: in your Grafana stack, Administration, Users and access, Service accounts, add one with the Admin role and create a token. (Menus in Grafana Cloud move now and then: if you do not see it, search for "service accounts".) You set the token only in the window you run Terraform in, not in a file (step 7). The Slack webhook ends up in the Terraform state, which is encrypted in the shared bucket; only your key and Niraj can read it. It is marked `sensitive` in the code.

4. Find the Prometheus data source UID: Grafana, Connections, Data sources, open the Prometheus one; the address ends with `/datasources/edit/UID`. Put it in `infra/live/ops/terraform.tfvars` (ignored by Git).

5. `infra/live/ops/alerts.tf` (the folder already has `main.tf` from task 3A with the backend and `required_providers`, including grafana; do **not** add another `terraform` block):

   ```hcl
   # Grafana Cloud alerts as code: four rules and one Slack contact point.

   # The address and the token come from GRAFANA_URL and GRAFANA_AUTH (environment variables).
   provider "grafana" {}

   variable "slack_webhook_url" {
     type      = string
     sensitive = true # never shown in plan output
   }

   variable "prometheus_datasource_uid" {
     type        = string
     description = "UID of the Prometheus data source in Grafana Cloud"
   }

   # ---------- the four alerts ----------
   locals {
     alerts = {
       site_down = {
         title  = "Site down"
         query  = "min(probe_success{job=\"cloudcart-site\"})" # 1 = up, 0 = down; the job name is the name of your check
         op     = "lt"
         limit  = 1
         wait   = "2m"
         nodata = "OK" # the check is switched off while AWS is down; a real outage still reports 0
       }
       high_error_rate = {
         title  = "High error rate"
         query  = "sum by (cloud) (rate(http_requests_total{status=~\"5..\"}[5m])) / sum by (cloud) (rate(http_requests_total[5m]))"
         op     = "gt"
         limit  = 0.05
         wait   = "5m"
         nodata = "OK" # a cloud that is switched off has no traffic
       }
       crash_loop = {
         title  = "Crash-looping pods"
         query  = "max by (cloud, pod) (increase(kube_pod_container_status_restarts_total{namespace=\"cloudcart\"}[15m]))"
         op     = "gt"
         limit  = 3
         wait   = "1m"
         nodata = "OK"
       }
       backup_old = {
         title = "Backup older than 30 minutes"
         # "or kube_cronjob_created": a job that has never succeeded counts from the moment it was created
         query  = "time() - max(kube_cronjob_status_last_successful_time{cronjob=\"postgres-backup\", cloud=\"aws\"} or kube_cronjob_created{cronjob=\"postgres-backup\", cloud=\"aws\"})"
         op     = "gt"
         limit  = 1800 # seconds
         wait   = "5m"
         nodata = "OK" # AWS is destroyed at the end of a work session: do not alert
       }
     }
   }

   resource "grafana_folder" "cloudcart" {
     title = "CloudCart alerts"
   }

   # Where alerts are sent.
   resource "grafana_contact_point" "slack" {
     name = "slack-cloudcart-alerts"
     slack {
       url   = var.slack_webhook_url
       title = "{{ .CommonLabels.alertname }} ({{ .Status }})"
       text  = "{{ range .Alerts }}{{ .Annotations.summary }}\n{{ end }}"
     }
   }

   # WARNING: this replaces the whole notification policy tree of the stack.
   resource "grafana_notification_policy" "default" {
     contact_point   = grafana_contact_point.slack.name
     group_by        = ["alertname", "cloud"]
     group_wait      = "30s"
     repeat_interval = "2h"
   }

   resource "grafana_rule_group" "cloudcart" {
     name             = "cloudcart"
     folder_uid       = grafana_folder.cloudcart.uid
     interval_seconds = 60 # evaluated every minute

     dynamic "rule" {
       for_each = local.alerts
       content {
         name           = rule.value.title
         condition      = "C"
         for            = rule.value.wait
         no_data_state  = rule.value.nodata
         exec_err_state = "Alerting"
         annotations    = { summary = rule.value.title }
         labels         = { project = "cloudcart", managed = "terraform" }

         # A: the metric query.
         data {
           ref_id         = "A"
           datasource_uid = var.prometheus_datasource_uid
           relative_time_range {
             from = 600
             to   = 0
           }
           model = jsonencode({
             refId   = "A"
             expr    = rule.value.query
             instant = true
           })
         }

         # B: reduce the result to one number.
         data {
           ref_id         = "B"
           datasource_uid = "-100" # "-100" is Grafana's built-in expression engine
           relative_time_range {
             from = 0
             to   = 0
           }
           model = jsonencode({
             refId      = "B"
             type       = "reduce"
             expression = "A"
             reducer    = "last"
           })
         }

         # C: the condition. True means "alert".
         data {
           ref_id         = "C"
           datasource_uid = "-100"
           relative_time_range {
             from = 0
             to   = 0
           }
           model = jsonencode({
             refId      = "C"
             type       = "threshold"
             expression = "B"
             conditions = [{ evaluator = { type = rule.value.op, params = [rule.value.limit] } }]
           })
         }
       }
     }
   }
   ```

   - The code passes `terraform validate`, but only a real Grafana can check the text inside `model`. **To verify** after the first apply: in Grafana, Alerting, Alert rules, all four rules must show `Normal` or `No data`, not `Error`. If one shows `Error`, make the same rule by hand in Grafana, use its menu More, Export, Terraform, and copy its `model` parts.
   - `terraform validate` warns that `grafana_contact_point` is deprecated. That is expected: it still works in provider 5.x, and its replacement needs a newer Grafana version.
   - `grafana_notification_policy` replaces the whole policy of your stack. That is fine in a stack that is only for this project.

6. `infra/live/ops/terraform.tfvars.example` (copy to `terraform.tfvars`, ignored):

   ```hcl
   prometheus_datasource_uid = "REPLACE_ME"
   # from task 3A (these three are also needed for every plan or apply in this folder):
   bucket_suffix         = "REPLACE_ME"
   azure_subscription_id = "REPLACE_ME"
   gcp_project_id        = "REPLACE_ME"
   ```


7. Init, check, plan, apply. From now on, run the first block in every new window before **any** Terraform command in this folder, because the buckets and the alerts share one state. You also need your `az` and `gcloud` logins (task 3A, step 1), and `vlt` (task 2, step 2):

   ```powershell
   $env:GRAFANA_URL = "https://YOUR_STACK.grafana.net"
   $env:GRAFANA_AUTH = "SERVICE_ACCOUNT_TOKEN"
   $env:TF_VAR_slack_webhook_url = (vlt kv get -mount=secret -field=slack_webhook_url cloudcart/monitoring)
   ```

   ```powershell
   terraform -chdir=infra/live/ops init "-backend-config=bucket=BUCKET_NAME" "-backend-config=profile=cloudcart-state"
   terraform fmt -recursive infra/live/ops
   terraform -chdir=infra/live/ops validate
   terraform -chdir=infra/live/ops plan
   terraform -chdir=infra/live/ops apply
   ```

   The plan adds 4 things: folder, contact point, policy, rule group (with four rules). It must not change the buckets.

8. **Fire each alert once on purpose** and screenshot the Slack messages (the alert, and the "resolved" message after it). Tell the team first: tests 1 and 2 also trigger Niraj's DNS failover, so do them together with the failover test.

   **Tests 1 and 2, "Site down" and "High error rate".** Stop the catalogue on AWS. The outside check fails, and every new order gets a `503` from the orders service, which counts as an error. Send orders for 10 minutes to the **load balancer address** (not the domain, which moves to Azure):

   ```powershell
   kubectl --context cloudcart-aws -n cloudcart scale deploy catalog-service --replicas=0
   $url = "http://AWS_ADDRESS/api/orders"
   $body = '{"customer_email":"alert-test@example.com","customer_name":"Alert Test","items":[{"product_id":1,"quantity":1}]}'
   $end = (Get-Date).AddMinutes(10)
   while ((Get-Date) -lt $end) {
       try { Invoke-RestMethod -Method Post -Uri $url -Headers @{ "Idempotency-Key" = [guid]::NewGuid().ToString() } -ContentType "application/json" -Body $body -TimeoutSec 15 | Out-Null } catch { Write-Output $_.Exception.Message }
       Start-Sleep -Seconds 2
   }
   kubectl --context cloudcart-aws -n cloudcart scale deploy catalog-service --replicas=2
   ```

   The loop prints `503` errors: that is the point. "Site down" arrives after about 4 minutes, "High error rate" after about 7.

   **Test 3, "Crash-looping pods".** Takes about 5 minutes:

   ```powershell
   kubectl --context cloudcart-aws -n cloudcart run crash --image=busybox --restart=Always -- sh -c "exit 1"
   ```

   After the Slack message: `kubectl --context cloudcart-aws -n cloudcart delete pod crash`.

   **Test 4, "Backup older than 30 minutes".** Pause the CronJob for about 40 minutes. Save `{"spec":{"suspend":true}}` as `suspend.json` in `$env:USERPROFILE\cloudcart-secrets`, then:

   ```powershell
   kubectl --context cloudcart-aws -n cloudcart patch cronjob postgres-backup --patch-file "$env:USERPROFILE\cloudcart-secrets\suspend.json"
   ```

   After the message, change `true` to `false` in the file and run the same command again.

### Check that it is done

Four Slack messages (one per alert) with screenshots, and `terraform plan` shows no changes afterwards.

### Common errors

| Message | Fix |
|---|---|
| "High error rate" never fires | Look at the loop: `422` means a wrong body, no answer means a wrong address. Check in Explore that `http_requests_total{status="503"}` grows |
| `401` / `unauthorized` | `GRAFANA_AUTH` token missing or the service account is not an admin |
| Rule shows `Error` state | The query model is wrong. Compare with an exported rule (step 5) |
| `datasource ... not found` | Wrong UID. Use the one from the data source page |
| Alert never fires | `for` time not reached; `no_data` setting; check the rule's state history in Grafana |
| Slack message not arriving | Test the contact point in Grafana (Contact points, Test). Webhook wrong or channel removed |
| Alerts every time AWS is destroyed | Check `nodata = "OK"` on those rules |
| `Error: ... overwrites` on policy | Someone changed the policy by hand; Terraform overwrites it: that is expected |

### Cost and clean-up

Free (Grafana free tier, Slack free). Clean up at the end, **before** you revoke the Grafana token (first run the variables block of step 7):

```powershell
terraform -chdir=infra/live/ops destroy "-target=grafana_rule_group.cloudcart" "-target=grafana_notification_policy.default" "-target=grafana_contact_point.slack" "-target=grafana_folder.cloudcart"
```

This removes the alerts; the buckets stay until the very end. Then delete the synthetic check. Revoke the service account token and the Slack webhook **after** the last `terraform destroy` in this folder.

### Pull request checklist

- [ ] `terraform fmt -check` and `validate` pass; no tokens, webhook or `terraform.tfvars` in the diff
- [ ] Four Slack screenshots
- [ ] How to run and destroy
- [ ] Real cost so far: 0

## 9. Disaster recovery: your part

| Phase | Your job |
|---|---|
| 1 Backup and restore (before 30 Dec) | Tasks 3A, 3 and 4. You deliver the buckets, the CronJob, the restore script (`dr-restore.ps1`), the tested restore and the runbook. You run the restore yourself on each standby cluster while its owner has it up |
| After 30 Dec (not part of the submission) | Active-passive replication, active-active and the failover strategy script move to after the deadline. When they start: the dumps **stay** (replication is not a backup: a deleted table is deleted on the replicas too); the CronJob's database host becomes a parameter (`PGHOST`) because CloudNativePG names its service `<cluster>-rw`; add a Grafana alert for replication lag |

Do not start anything for phases 2 and 3 before the submission.

## 10. What you need from others, and when

| Needed | From | By | If late |
|---|---|---|---|
| Chart on `main`, namespace `cloudcart`, secret `cloudcart-db`, service `postgres`, deployment names | Niraj | 22 Dec | Use Docker Compose (task 1) |
| `.gitignore` with `*.local.yaml`, `local/vault/secrets.json`, `*-key.json`, `local-backups/`, `rclone.conf`, `kubeconfig*` | Niraj | 21 Dec | Do not create real secret files before it |
| Key of `mueen-ops`, the policy `cloudcart-backup-boundary`, access to EKS | Niraj | 24 Dec | Test with the local mode |
| EKS cluster | Niraj | 24 Dec | Test on kind |
| Access to create a storage account in the resource group `cloudcart-azure-data` plus the cluster role | `sachindew077-byte` | 24 Dec | Test two clouds first |
| Access to create a bucket and a service account in the project, plus cluster access | `mahidev0` | 24 Dec | Same |
| Postgres as a StatefulSet (persistent volume), right after the catalog service | Niraj | 25-26 Dec | Restore tests are unreliable until then |
| Pod scrape annotations (`prometheus.io/*`) in the chart | Niraj | 25 Dec | Use the fallback scrape job |
| Public address / domain | Niraj | 25 Dec | Use the load balancer address |

## 11. Final day (30 December)

Follow the shared order in [README.md](README.md), "Final day". Your steps:

1. Save the evidence: dashboard, Slack alerts, restore numbers, the listing of the three buckets, the usage page of Grafana.
2. The cluster owners destroy their clusters; your CronJob, Prometheus and secrets disappear with them. Switch the synthetic check off first.
3. Destroy the alerts (task 6, clean-up).
4. Destroy the buckets, the backup users and their keys (task 3A, clean-up), and check that nothing is left. **The owners must not remove your access before this is done.**
5. Revoke the Grafana token, the metrics token and the Slack webhook. Tell `shaikhniraj`, `sachindew077-byte` and `mahidev0` that you are finished, so that they remove your access. Then delete your copies: `docker rm -f cloudcart-vault`, `local/vault/secrets.json`, all `*.local.yaml` files, the folder `$env:USERPROFILE\cloudcart-secrets`, and the profiles `cloudcart-ops` and `cloudcart-state` in `$env:USERPROFILE\.aws`.
6. Send your real total cost to `shaikhniraj` for `docs/cost.md`.
