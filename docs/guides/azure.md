# Guide for `sachindew077-byte`: Azure (AKS, budget, app on AKS, standby restore)

You build the Azure side of CloudCart: a small Kubernetes cluster (AKS), a budget alert, the app running on the cluster, start and destroy scripts, and later a standby database restored from the backups. The backups themselves are not yours: `brainstorm8mueen` owns all three backup buckets (including the Azure Blob container) and the backup job. Your part is to give them controlled access to your Azure account and your cluster (task A, part 2). Read [team-plan.md](../team-plan.md) and [state-access.md](../state-access.md) first. This guide shows every command and the code to type. Type it yourself instead of pasting: you will understand it better, and you will be asked about it in the viva.

The code and commands were checked on 21 December against the official documentation; the Terraform passes `terraform validate`. Nothing was run in a real Azure account, so read every plan before you apply it. Where something depends on your own account, the guide gives a check. Tell `shaikhniraj` if the guide is wrong.

## 0. Overview

| Task | What | Branch | Done when |
|---|---|---|---|
| A | Account, tools, budget in code; give `brainstorm8mueen` access | `feat/azure-aks` | Budget exists; Mueen can create a storage account in `cloudcart-azure-data` |
| B | AKS cluster with Terraform (destroyed at the end of every session) | `feat/azure-aks` | `kubectl get nodes` shows nodes `Ready` |
| C | CloudCart on AKS | `feat/azure-aks` | Web page opens; the smoke test passes (after Niraj's routing is ready) |
| D | Start and destroy scripts | `feat/azure-aks` | `azure-down.ps1` leaves nothing running in the portal |
| E | Standby restore (disaster recovery phase 1), run with Mueen | `feat/azure-aks` | Row counts on AKS match the AWS database after a restore |

Use one branch and one pull request per task if you can (`feat/azure-aks` first; later tasks can use `feat/azure-aks-2` and so on). Small pull requests are reviewed faster.

### Where files go

```
infra/live/azure/             your Terraform: budget + the cluster module call   (state key azure/terraform.tfstate)
infra/modules/azure-aks/      the reusable cluster module
charts/cloudcart/values-azure.yaml
scripts/azure-up.ps1
scripts/azure-down.ps1
docs/runbooks/azure-standby-restore.md
```

You do **not** create a storage account or a backup container. `brainstorm8mueen` creates them in a resource group you prepare for them (task A, part 2). Your Terraform state is one file (`azure/terraform.tfstate`), holding the budget and the cluster. Because the budget must survive when you destroy the cluster at the end of a session, the destroy script removes only the cluster (`terraform destroy "-target=module.aks"`). Terraform warns that `-target` is for special cases; here it is deliberate.

### Rules you must keep (from the team plan)

- Destroy your cluster at the end of every working session.
- Your cloud account is yours. Never share a password.
- The repository is public. Never commit a key, token, password, subscription ID, the state bucket name, `*.tfvars`, kubeconfig files or `*.local.yaml` files. If you do by mistake, tell `shaikhniraj` at once: a leaked key must be deleted, not just removed from Git.
- If you are stuck for more than two hours, send a message.
- Run every command from the **root folder of the repository**, in PowerShell.
- Keep the quotes in `"-target=module.aks"` and `"-chdir=$tf"`. Without them PowerShell splits the first at the dot and passes the second as the literal text `$tf`.

## 1. Day-by-day timeline

| Date | You do | You need from others |
|---|---|---|
| 21-22 Dec | Task A: account, tools, budget, access for Mueen. Start task B: module and cluster code, `terraform plan` | State access key (state-access.md) from Niraj. Mueen's email address (privately) |
| 22 Dec | Chart merged to `main` (Niraj). Read it: `charts/cloudcart` | Chart on `main` |
| 23-24 Dec | Finish task B: `apply`, check nodes. Task C: deploy the chart | Nothing new: the chart's key names are fixed (task C) |
| 24 Dec | Mueen's access to your cluster works (`kubectl get nodes` from their laptop) | Mueen creates the Blob container (24 Dec) |
| 25-26 Dec | Public URL and smoke test passing. Task D scripts | Traefik with its load balancer, part of the chart (25 Dec); Postgres as a StatefulSet on a volume (Niraj, 25-26 Dec, right after the catalog service) |
| 26-27 Dec | Task E: standby restore with Mueen, runbook | `scripts/dr-restore.ps1` and dumps in Blob (Mueen) |
| 28 Dec | Everyone: failover and restore tests, write down the times | |
| 29 Dec | Documents, cost report, demo video | |
| 30 Dec | Submit, destroy the cluster, then remove Mueen's access (section 8) | |

### What to do while you wait

- Chart not merged yet: finish the Terraform and run `terraform plan` (costs nothing).
- Cluster not needed yet: write the scripts and `values-azure.yaml`.
- Waiting for the restore script: write the runbook skeleton and practise reading `kubectl describe` output.
- Read `docs/guides/operations.md` (the backup job and restore script), so you know what will be written into your cloud.

## 2. Task A: account, tools, budget in code, and access for operations

### Goal and why it matters

You need a safe place to work (an account with a budget alert in code) and you must let the operations owner, `brainstorm8mueen`, create the Azure Blob backup container and reach your cluster. The budget alert protects the free credit: it warns you, it does not stop spending. The access you give must be small, and you remove it after submission.

### Prerequisites

1. An Azure account. **Sign up on the day you start**, not earlier: the free credit (about $200, per `PROJECT_PLAN.md`) lasts only 30 days. Turn on MFA.
2. Tools. Open PowerShell and run each line (restart the window after installing):

   ```powershell
   winget install --id Hashicorp.Terraform -e
   winget install --id Microsoft.AzureCLI -e
   winget install --id Kubernetes.kubectl -e
   winget install --id Helm.Helm -e
   winget install --id Amazon.AWSCLI -e
   winget install --id Git.Git -e
   winget install --id Python.Python.3.12 -e
   ```

   Then allow PowerShell to run local scripts (Windows blocks them by default; this changes only your own user):

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
   ```

   If a package ID is not found, search with `winget search terraform`. Check the versions. Terraform must be 1.10 or newer:

   ```powershell
   terraform version
   az version
   kubectl version --client
   helm version
   aws --version
   ```

3. The project on your laptop (skip if you already have it):

   ```powershell
   git clone https://github.com/shaikhniraj/MultiCloudDeploymentManagementwithTerraform.git
   ```

   Then open PowerShell in that folder.
4. State access: follow Part 2 of [state-access.md](../state-access.md). You get an access key and the bucket name from `shaikhniraj` privately. In this guide the bucket name is written `BUCKET_NAME`. Never write it in a file you commit.

### Steps (part 1: budget)

1. Log in and check the subscription:

   ```powershell
   az login
   az account show --query "{name:name, state:state}" -o table
   ```

   You should see your subscription with state `Enabled`.

2. Let Terraform use the subscription. Keep the ID out of the code with an environment variable (it lasts for this PowerShell window only):

   ```powershell
   $env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)
   ```

   (Version 4 of the provider refuses to run without a subscription ID. Set this again in every new window.)

3. Register the Azure services you will use (a new account has some switched off; this can take a few minutes):

   ```powershell
   az provider register --namespace Microsoft.ContainerService
   az provider register --namespace Microsoft.Compute
   az provider register --namespace Microsoft.Network
   az provider register --namespace Microsoft.Storage
   az provider register --namespace Microsoft.Consumption
   az provider show --namespace Microsoft.ContainerService --query registrationState -o tsv
   ```

   Wait until it prints `Registered`. (`Microsoft.Storage` is needed for Mueen's backup storage account, `Microsoft.Consumption` for the budget. If a later step fails with `MissingSubscriptionRegistration`, the error names the provider to register.)

4. Create your branch (from an up-to-date `main`):

   ```powershell
   git switch main
   git pull
   git switch -c feat/azure-aks
   ```

5. Check the Git ignore rules (Niraj should have added them):

   ```powershell
   git check-ignore -v infra/live/azure/terraform.tfvars
   git check-ignore -v secrets.azure.local.yaml
   ```

   Both must print a rule. If the second prints nothing, Niraj's `.gitignore` change (21 Dec) is not on `main` yet: do not create the secrets file in task C before it is.

6. Create `infra/live/azure/main.tf`:

   ```hcl
   # Azure: the budget alert and (from task B) the AKS cluster.
   # The backup storage is NOT here: brainstorm8mueen owns it.

   terraform {
     required_version = ">= 1.10.0" # 1.10 added S3 state locking
     required_providers {
       azurerm = {
         source  = "hashicorp/azurerm"
         version = "~> 4.0" # any 4.x, not 5: see the note below
       }
     }

     # State lives in the shared S3 bucket. The bucket name is given at "terraform init".
     backend "s3" {
       key          = "azure/terraform.tfstate" # your own file only
       region       = "us-east-1"
       use_lockfile = true # stops two applies running at once
       encrypt      = true
     }
   }

   # How Terraform connects to Azure. It uses your "az login".
   # The subscription comes from the ARM_SUBSCRIPTION_ID environment variable.
   provider "azurerm" {
     features {} # required block, can stay empty
   }

   # ---------- inputs ----------
   variable "location" {
     type        = string
     description = "Azure region. Pick one that allows your VM size (see the problems table)."
     default     = "centralindia" # change if needed
   }

   variable "alert_email" {
     type        = string
     description = "Email address that receives budget alerts"
   }

   variable "budget_amount" {
     type        = number
     description = "Monthly budget in your billing currency"
     default     = 30
   }

   # ---------- budget ----------

   data "azurerm_subscription" "current" {}

   # Warns by email at about $10, $20 and $30 of a $30 budget (PROJECT_PLAN section 4.4),
   # and when the forecast says the month will pass the limit. It warns; it does not stop spending.
   resource "azurerm_consumption_budget_subscription" "monthly" {
     name            = "cloudcart-monthly"
     subscription_id = data.azurerm_subscription.current.id # "/subscriptions/<id>"
     amount          = var.budget_amount
     time_grain      = "Monthly"

     time_period {
       start_date = "2026-12-01T00:00:00Z" # must be the first day of a month
     }

     dynamic "notification" {
       for_each = [33, 66, 100] # percent of the budget: about $10, $20, $30
       content {
         enabled        = true
         threshold      = notification.value
         operator       = "GreaterThan"
         threshold_type = "Actual"
         contact_emails = [var.alert_email]
       }
     }

     notification {
       enabled        = true
       threshold      = 100
       operator       = "GreaterThan"
       threshold_type = "Forecasted"
       contact_emails = [var.alert_email]
     }

     # Azure rewrites the end date; do not fight it.
     lifecycle {
       ignore_changes = [time_period]
     }
   }
   ```

   Notes:
   - Azure has no "default tags" in the provider, so the module in task B adds `project` and `managed` tags to each resource it creates (the budget has no tags).
   - Version 5 of the provider exists, but this code was validated with 4.81. Keep `~> 4.0`, and commit the `.terraform.lock.hcl` file that `init` creates: it pins the exact version.
   - The budget uses your billing currency. If your account bills in INR, put `budget_amount = 2700` (about 30 USD; use today's rate) in `terraform.tfvars`.

7. Copy the example variables file and fill in your email (the copy is ignored by Git). Create `infra/live/azure/terraform.tfvars.example`:

   ```hcl
   # Copy to terraform.tfvars and edit. terraform.tfvars is ignored by Git.
   alert_email = "you@example.com"
   ```

   ```powershell
   Copy-Item infra/live/azure/terraform.tfvars.example infra/live/azure/terraform.tfvars
   notepad infra/live/azure/terraform.tfvars
   ```

8. Init, format, check, plan, apply (`BUCKET_NAME` is the state bucket you were sent):

   ```powershell
   terraform -chdir=infra/live/azure init -backend-config="bucket=BUCKET_NAME" -backend-config="profile=cloudcart-state"
   terraform -chdir=infra/live/azure fmt
   terraform -chdir=infra/live/azure validate
   terraform -chdir=infra/live/azure plan
   terraform -chdir=infra/live/azure apply
   ```

   `init` ends with "successfully initialized". The plan adds 1 resource (the budget). Type `yes` at `apply`.

### Steps (part 2: access for `brainstorm8mueen`, by 24 Dec)

Mueen creates the backup storage account and container in a resource group you prepare. They need only that group, plus access to your cluster later. Do not give them your password or the subscription Owner role. Everything is removed after submission (section 8).

1. Get Mueen's email address privately (not in GitHub or a pull request). In the portal: Microsoft Entra ID, Users, New user, **Invite external user**. Mueen accepts the invitation by email.

2. Create the resource group for the backups. This is created by hand because it has no Terraform of yours:

   ```powershell
   az group create --name cloudcart-azure-data --location centralindia --tags project=cloudcart managed=terraform-ops
   ```

3. Give Mueen the **Contributor** role on that group only. Find their object ID in the portal (Microsoft Entra ID, Users, their name, Object ID), then:

   ```powershell
   $sub = (az account show --query id -o tsv)
   az role assignment create --assignee-object-id MUEEN_OBJECT_ID --assignee-principal-type User --role Contributor --scope "/subscriptions/$sub/resourceGroups/cloudcart-azure-data"
   ```

   You should see JSON that contains `"roleDefinitionName": "Contributor"`. (A guest can need a few minutes before the role works.) Mueen logs in to your directory with `az login --tenant TENANT_ID`. Send them two values privately: `az account show --query tenantId -o tsv` (tenant) and `az account show --query id -o tsv` (subscription; they need it for Terraform).

4. Access to the cluster is added by Terraform in task B (variable `ops_user_object_id`). Put their object ID in your `terraform.tfvars` (ignored by Git) when you reach task B.

### Check that it is done

- Portal: Cost Management, Budgets shows `cloudcart-monthly`.
- `aws s3 ls s3://BUCKET_NAME/azure/ --profile cloudcart-state` lists `terraform.tfstate`.
- `az role assignment list --scope "/subscriptions/$sub/resourceGroups/cloudcart-azure-data" -o table` lists Mueen as Contributor. Ask Mueen to run `az group show --name cloudcart-azure-data` after logging in, to prove it works.
- Screenshots of the budget and the role list (hide IDs and email addresses).

### Common errors

| Message | Fix |
|---|---|
| `subscription ID could not be determined` | Run the `$env:ARM_SUBSCRIPTION_ID = ...` line again in this window |
| `MissingSubscriptionRegistration` | Register the namespace named in the error (step 3) and wait |
| `Access Denied` at `init` | The key must start with `azure/`; the profile must be `cloudcart-state` |
| Budget `start_date` error | It must be the first day of a month, not too far in the future |
| Budget: `not supported` or `not available for this offer` | Some trial offers have no budgets in the API. Send Niraj the message, and check Cost Management by hand every day |
| Budget created but no email | Check spam; budget emails go to `alert_email` only |
| Mueen cannot see your subscription after login | They must log in to your tenant: `az login --tenant TENANT_ID`; the role can take a few minutes |
| `PrincipalNotFound` when assigning the role | The guest invitation is not accepted yet, or the object ID is wrong |

### Cost and clean-up

- The budget, the resource group and the access cost nothing. Mueen's storage account costs cents; it is theirs to create and destroy.
- Remove everything after the project: section 8.

### Pull request checklist

- [ ] `terraform fmt -check -recursive infra/live/azure` has no output; `terraform validate` says "Success"; `.terraform.lock.hcl` is committed
- [ ] No secrets: no email, subscription ID, tenant ID, object ID, bucket name, `terraform.tfvars`
- [ ] Screenshot: budget in the portal; Mueen's role (IDs hidden)
- [ ] Note in the description: how to run (step 8) and how to destroy (section 8)
- [ ] Real cost so far (Cost Management in the portal)

## 3. Task B: the AKS cluster

### Goal and why it matters

A managed Kubernetes cluster where CloudCart runs as a standby. It is one of the three clouds the project is about. It must be cheap and easy to destroy.

### Choices made for you

- Control plane: the **Free** tier (no charge).
- Network: **Azure CNI Overlay** (`network_plugin = "azure"`, `network_plugin_mode = "overlay"`), the setting Microsoft recommends for most clusters. It keeps the VNet small.
- Nodes: **2 regular `Standard_D2as_v5`** (2 vCPUs, 8 GB each). `PROJECT_PLAN.md` says `B2s`, but Microsoft Learn states that AKS **does not support B-series VMs for system node pools**, and that Azure Spot does not support B-series at all. `D2as_v5` is the cheapest supported size in `centralindia` (about $0.056 an hour each).
- Two nodes use 4 vCPUs. A free-trial subscription usually allows only 4 vCPUs in a region and cannot ask for more, so there is no room for a third node.
- No Spot pool by default: Spot is offered only on some subscription types (Pay-As-You-Go yes, free trial not listed), Spot nodes carry a taint, and the chart has no `tolerations`. The switch `spot_node_count` stays in the module for later.
- 32 GB node disks: the default is a 128 GB premium disk for each node, which costs more for nothing.
- No NAT gateway, no application gateway, no Log Analytics: they cost money. AKS creates a Standard load balancer and an outbound public IP together with the cluster, so they are charged (about $0.03 an hour together) from the moment the cluster exists, even before the app has a Service.

### Prerequisites

Task A finished, `az login` done and `$env:ARM_SUBSCRIPTION_ID` set in this window. Check that your subscription may use the VM size:

```powershell
az vm list-skus --location centralindia --size Standard_D2as_v5 --resource-type virtualMachines --query "[].{size:name, blocked:restrictions[0].reasonCode}" -o table
az vm list-usage --location centralindia --query "[?contains(name.value, 'cores') || contains(name.value, 'DASv5')].{name:name.localizedValue, used:currentValue, limit:limit}" -o table
```

`blocked` must be empty, and the regional limit must be at least 4. If not, repeat both commands for another region (for example `southindia` or `eastus`) or size (`Standard_D2as_v4`, `Standard_D2s_v5`), then set `location` in `terraform.tfvars` and `system_vm_size` in the module call.

### Steps

1. Create the module `infra/modules/azure-aks/variables.tf`:

   ```hcl
   variable "name" {
     type        = string
     description = "Name prefix for the cluster and its network"
     default     = "cloudcart-azure"
   }

   variable "location" {
     type        = string
     description = "Azure region"
   }

   variable "system_vm_size" {
     type        = string
     description = "VM size of the nodes (2 vCPUs, 8 GB). AKS does not support B-series for system nodes."
     default     = "Standard_D2as_v5"
   }

   variable "system_node_count" {
     type        = number
     description = "Number of regular nodes"
     default     = 2
   }

   variable "spot_node_count" {
     type        = number
     description = "Number of Spot nodes. 0 means no Spot pool."
     default     = 0
   }

   variable "tags" {
     type        = map(string)
     description = "Tags added to every resource"
   }

   variable "ops_user_object_id" {
     type        = string
     description = "Object ID of the operations user who may use kubectl on this cluster (empty = nobody)"
     default     = ""
   }
   ```

2. `infra/modules/azure-aks/main.tf`:

   ```hcl
   terraform {
     required_providers {
       azurerm = {
         source  = "hashicorp/azurerm"
         version = "~> 4.0"
       }
     }
   }

   # Resource group: one folder in Azure that holds everything of this cluster.
   # Deleting it deletes everything inside, which is our safety net at the end.
   resource "azurerm_resource_group" "this" {
     name     = "${var.name}-rg"
     location = var.location
     tags     = var.tags
   }

   # Private network. Nodes get addresses from this subnet; pods use the overlay range.
   resource "azurerm_virtual_network" "this" {
     name                = "${var.name}-vnet"
     location            = azurerm_resource_group.this.location
     resource_group_name = azurerm_resource_group.this.name
     address_space       = ["10.20.0.0/16"]
     tags                = var.tags
   }

   resource "azurerm_subnet" "nodes" {
     name                 = "nodes"
     resource_group_name  = azurerm_resource_group.this.name
     virtual_network_name = azurerm_virtual_network.this.name
     address_prefixes     = ["10.20.1.0/24"]
   }

   resource "azurerm_kubernetes_cluster" "this" {
     name                = var.name
     location            = azurerm_resource_group.this.location
     resource_group_name = azurerm_resource_group.this.name
     dns_prefix          = var.name # used in the API server address
     sku_tier            = "Free"   # no charge for the control plane
     tags                = var.tags

     # The first node pool. It must be a regular (not Spot) pool.
     default_node_pool {
       name            = "system"
       vm_size         = var.system_vm_size
       node_count      = var.system_node_count
       vnet_subnet_id  = azurerm_subnet.nodes.id
       os_disk_size_gb = 32 # the default is a 128 GB premium disk for each node

       # Azure sets this value itself. Written here so that the next plan shows no change.
       upgrade_settings {
         max_surge = "10%"
       }
     }

     # The cluster gets its own identity; no passwords to look after.
     identity {
       type = "SystemAssigned"
     }

     network_profile {
       network_plugin      = "azure"
       network_plugin_mode = "overlay"
       load_balancer_sku   = "standard"
     }
   }

   # Optional Spot pool: 60-90% cheaper, but Azure can take the node back at any time.
   resource "azurerm_kubernetes_cluster_node_pool" "spot" {
     count                 = var.spot_node_count > 0 ? 1 : 0
     name                  = "spot"
     kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
     vm_size               = var.system_vm_size
     node_count            = var.spot_node_count
     vnet_subnet_id        = azurerm_subnet.nodes.id
     mode                  = "User"
     priority              = "Spot"
     eviction_policy       = "Delete"
     spot_max_price        = -1 # pay up to the normal price, never more
     tags                  = var.tags
   }

   # Lets brainstorm8mueen run kubectl on this cluster (monitoring, restore). It disappears with the cluster.
   resource "azurerm_role_assignment" "ops_cluster_admin" {
     count                = var.ops_user_object_id != "" ? 1 : 0
     scope                = azurerm_kubernetes_cluster.this.id
     role_definition_name = "Azure Kubernetes Service Cluster Admin Role"
     principal_id         = var.ops_user_object_id
   }
   ```

   AKS adds the Spot label and the taint `kubernetes.azure.com/scalesetpriority=spot:NoSchedule` itself (Microsoft Learn, Spot node pools). Azure reserves labels that start with `kubernetes.azure.com`, so do not set them in Terraform.

3. `infra/modules/azure-aks/outputs.tf`:

   ```hcl
   output "resource_group_name" {
     value = azurerm_resource_group.this.name
   }

   output "cluster_name" {
     value = azurerm_kubernetes_cluster.this.name
   }
   ```

4. Add the cluster to the same file you made in task A, `infra/live/azure/main.tf` (append at the end; the `terraform`, `provider`, `location` and budget parts stay as they are):

   ```hcl
   # ---------- the cluster: created when you start work, destroyed when you stop ----------
   variable "spot_node_count" {
     type    = number
     default = 0 # see "Choices made for you"
   }

   variable "system_node_count" {
     type    = number
     default = 2
   }

   variable "ops_user_object_id" {
     type        = string
     description = "Object ID of brainstorm8mueen (set it in terraform.tfvars, which Git ignores)"
     default     = ""
   }

   module "aks" {
     source             = "../../modules/azure-aks"
     location           = var.location
     spot_node_count    = var.spot_node_count
     system_node_count  = var.system_node_count
     ops_user_object_id = var.ops_user_object_id
     tags = {
       project = "cloudcart"
       managed = "terraform"
       cloud   = "azure"
     }
   }

   output "resource_group_name" {
     value = module.aks.resource_group_name
   }

   output "cluster_name" {
     value = module.aks.cluster_name
   }
   ```

   Add `ops_user_object_id = "..."` to your `terraform.tfvars`. The budget and the cluster share one state file, so the destroy script uses `"-target=module.aks"` (task D).

5. Init, check, plan:

   ```powershell
   terraform -chdir=infra/live/azure init -backend-config="bucket=BUCKET_NAME" -backend-config="profile=cloudcart-state"
   terraform fmt -recursive infra/live/azure
   terraform fmt -recursive infra/modules/azure-aks
   terraform -chdir=infra/live/azure validate
   terraform -chdir=infra/live/azure plan
   ```

   The plan should add 5 resources (resource group, network, subnet, cluster and Mueen's role assignment; 4 if you left the ID empty).

6. Apply. Start your timer: the cluster takes 5-10 minutes.

   ```powershell
   terraform -chdir=infra/live/azure apply
   ```

7. Connect `kubectl` to the cluster. This writes to your own `~/.kube/config` (not to the repository):

   ```powershell
   az aks get-credentials --resource-group cloudcart-azure-rg --name cloudcart-azure --overwrite-existing
   kubectl get nodes
   ```

   You should see 2 nodes with status `Ready`. The kubectl context is called `cloudcart-azure`. (Mueen uses `--admin` with this command, because their role gives the admin credentials; their context is then `cloudcart-azure-admin`.)

### Check that it is done

- `kubectl get nodes -o wide` shows the nodes `Ready`, and `kubectl get pods -A` shows system pods `Running`.
- `az resource list --resource-group cloudcart-azure-rg -o table` shows the VNet and the cluster; each has tags `project=cloudcart`. Check one: `az aks show -g cloudcart-azure-rg -n cloudcart-azure --query tags`.
- Screenshot of both for the pull request.

### Common errors

| Message | Fix |
|---|---|
| `QuotaExceeded` / `not enough cores` | Region quota too small: use another region (prerequisites). As a last resort `system_node_count = 1`; Microsoft asks for two system nodes, so tell Niraj |
| VM size `not available in your subscription/region` | Run the two check commands of the prerequisites and pick a size that is not blocked. Do not pick a `B` size |
| Spot pool: `not allowed` | Keep `spot_node_count = 0` |
| `kubectl` hangs or says unauthorised | Run `az aks get-credentials ... --overwrite-existing` again; check `kubectl config current-context` |
| Error about `node_provisioning_profile` or `node_count` | You installed provider 5.x. Keep `~> 4.0` |
| Plan wants to replace the cluster again | Something changed that forces a new cluster (name, network plugin, dns prefix). Read the plan line with `# forces replacement` before you apply |

### Cost and clean-up

- About **$0.16 an hour**: 2 × $0.056 for the nodes (Azure price list, `centralindia`, 21 Dec), about $0.03 for the load balancer and IP, about $0.02 for the disks. Six hours a day for six days is roughly $6, covered by the free credit.
- Destroy order is always: **(1)** remove Kubernetes things that create cloud resources (Helm release, volumes, load balancers), **(2)** `terraform destroy`, **(3)** look in the portal for leftovers. Task D automates this. Manual version:

  ```powershell
  helm uninstall cloudcart -n cloudcart --kube-context cloudcart-azure
  kubectl --context cloudcart-azure delete pvc --all -n cloudcart
  kubectl --context cloudcart-azure get svc -A | Select-String LoadBalancer
  terraform -chdir=infra/live/azure destroy "-target=module.aks"
  az group list --tag project=cloudcart -o table
  ```

  After the destroy, `az group list` must show only `cloudcart-azure-data` (Mueen's backup group). If `MC_...` (node resource group) or `cloudcart-azure-rg` is still there, delete it: `az group delete --name NAME --yes --no-wait`. Then open the portal, All resources, and look for load balancers, public IPs and disks with no owner.

### Pull request checklist

- [ ] `terraform fmt -check -recursive` is quiet for `infra/live/azure` and `infra/modules/azure-aks`; `terraform validate` passes
- [ ] No secrets or bucket name in the diff
- [ ] Screenshot: nodes `Ready`, tags visible
- [ ] How to run (steps 5-7) and destroy (above) written in the description
- [ ] Real cost so far

## 4. Task C: deploy CloudCart to AKS

### Goal and why it matters

The same Helm chart that runs on AWS runs here, with a small per-cloud settings file. This proves the app is portable.

### Prerequisites

- Task B done. The chart is merged on `main` (`git pull`). Read `charts/cloudcart/values.yaml`.
- The images `ghcr.io/shaikhniraj/cloudcart-<service>:<commit sha>` can be pulled without a login (checked on 21 Dec: all four are public).

### Steps

1. Create the settings file for your cloud, `charts/cloudcart/values-azure.yaml`. The key names are those of the chart. Copy them exactly: Helm says nothing about a key it does not know, so a wrong name (for example a top-level `readOnly`) is silently ignored and the standby would accept orders.

   ```yaml
   # Settings that differ on Azure. Everything else comes from values.yaml.
   web:
     replicas: 1          # a standby runs one copy of each service (PROJECT_PLAN section 4.1)
   catalog:
     replicas: 1
   orders:
     replicas: 1
     readOnly: true       # standby: checkout is blocked until this cloud takes over
   worker:
     replicas: 1

   # Shown in the page footer, so everybody sees which cloud answers.
   cloud:
     name: azure
     region: centralindia
   ```

   Check what Helm makes of it (run this after step 2, because it needs the secrets file):

   ```powershell
   helm template cloudcart charts/cloudcart -f charts/cloudcart/values-azure.yaml -f secrets.azure.local.yaml | Select-String -Context 0,1 "READ_ONLY|CLOUD_NAME"
   ```

   It must show `READ_ONLY` with `"true"` and `CLOUD_NAME` with `"azure"`.

2. Create database passwords locally. Never type passwords into a file you commit. The chart needs `secrets.postgresPassword`, `secrets.catalogDbPassword` and `secrets.ordersDbPassword`. This creates a **git-ignored** file with random values:

   ```powershell
   function New-Password { -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ }) }
   @"
   secrets:
     postgresPassword: "$(New-Password)"
     catalogDbPassword: "$(New-Password)"
     ordersDbPassword: "$(New-Password)"
   "@ | Set-Content -Path secrets.azure.local.yaml
   git check-ignore -v secrets.azure.local.yaml
   ```

   The last command must print a rule that ignores the file. If it prints nothing, **stop** and tell Niraj: the file would be committed. When `brainstorm8mueen`'s Vault scripts are on `main` ([operations.md](operations.md), task 2), use them to make this file for your next new cluster: start Vault, `vault-seed.ps1`, then `vault-render-values.ps1 -Cloud azure`. Postgres takes its passwords only on its **first** start, so change to a new file only together with a fresh cluster (or `helm uninstall` plus `kubectl delete pvc --all -n cloudcart`), never on a running one. Do not pass passwords with `--set`: they stay in your shell history.

3. Install the chart:

   ```powershell
   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace -f charts/cloudcart/values-azure.yaml -f secrets.azure.local.yaml
   ```

   All guides use the release name `cloudcart` and the namespace `cloudcart`.

4. Watch it start:

   ```powershell
   kubectl get pods -n cloudcart -w
   ```

   Press Ctrl+C when everything is `Running` (the migration Jobs show `Completed`). It takes 2-5 minutes (images are downloaded).

5. Open the page. Until Traefik is in the chart on `main` (due 25 Dec), use a tunnel:

   ```powershell
   kubectl get svc -n cloudcart
   kubectl port-forward -n cloudcart svc/web 8080:80
   ```

   Leave it running and open http://localhost:8080 (Ctrl+C stops it). Products do not load yet: the tunnel reaches only the web page, not `/api`. When Niraj's routing is on `main`, update `main`, run step 3 again and find the public address:

   ```powershell
   kubectl get svc -A | Select-String LoadBalancer
   ```

   Open `http://EXTERNAL-IP`. The footer should say you are on **azure**.

6. Run the smoke test against the public address:

   ```powershell
   python scripts/smoke_test.py http://EXTERNAL-IP
   ```

   The standby is read-only, so the script tests the information, product and search pages (`PASS`) and then prints `SKIP  checkout tests (site is in read-only mode)`. That is the correct result. For one fully green run, switch read-only off, test, and switch it back:

   ```powershell
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-azure --reuse-values --set orders.readOnly=false --wait
   python scripts/smoke_test.py http://EXTERNAL-IP
   helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-azure --reuse-values --set orders.readOnly=true --wait
   ```

   The first of these three commands is also the **takeover** command for the runbook (task E).

### Check that it is done

- Every pod `Running` or `Completed`; screenshot of `kubectl get pods -n cloudcart`.
- The browser shows the shop and the footer says azure; screenshot.
- The smoke test output: once with `SKIP` (read-only) and once with `All checks passed.` (paste both into the pull request).

### Common errors

| Message | Fix |
|---|---|
| `ImagePullBackOff` | `kubectl describe pod NAME -n cloudcart`. `not found` means the chart's `tag` has no image: ask Niraj |
| `Invalid value: "-service"` at install | A known typo in the chart's orders-service container name; Niraj fixes it before the merge (niraj.md section 1, step 3). Update `main` |
| Pods `Pending` with `Insufficient cpu/memory` | Look at the events in `kubectl describe pod NAME -n cloudcart` and at `kubectl top nodes`; send both to Niraj |
| Pods `Pending`, `untolerated taint` | You turned on the Spot pool, but the chart has no tolerations. Set `spot_node_count = 0` and apply |
| `Error: secrets.postgresPassword` required | The `-f secrets.azure.local.yaml` file is missing or empty |
| Migration Job `Error` | `kubectl logs job/catalog-migrate -n cloudcart`. Most often the database was not ready; re-run `helm upgrade` |
| Data disappears after a pod restart | The chart currently stores Postgres on a temporary `emptyDir`. The StatefulSet with a volume comes on 25-26 Dec (Niraj). A running installation cannot be upgraded to it: run `helm uninstall cloudcart -n cloudcart --kube-context cloudcart-azure` and install again, otherwise the shop starts on an empty database without tables |
| External IP stays `<pending>` | Wait 2-3 minutes; then `kubectl describe svc NAME` and read the events |

### Cost and clean-up

Same as task B. Always uninstall before destroying (task D).

### Pull request checklist

- [ ] `values-azure.yaml` only (no chart edits), and no secrets (`git status` shows no `*.local.yaml`)
- [ ] Screenshots: pods, browser footer; smoke test output
- [ ] How to run: steps 2 to 4; how to destroy: task D
- [ ] Real cost so far

## 5. Task D: start and destroy scripts

### Goal and why it matters

You will create and destroy the cluster many times. A script makes it fast and, more importantly, **safe**: if the load balancers and disks created by Kubernetes are not removed first, Azure keeps them, they keep billing, and Terraform does not know about them. Niraj's `up.ps1` (and after submission `dr.ps1`) will call your scripts, so keep the interface exactly as below (exit code 0 means success; the last line printed by `azure-up.ps1` is the public address or the word `none`).

### Steps

1. `scripts/azure-up.ps1`:

   ```powershell
   # Creates the AKS cluster and installs CloudCart. Usage: .\scripts\azure-up.ps1
   # Exit code 0 = success. The LAST line printed is the public address (or "none").
   param(
       [string]$SecretsFile = "secrets.azure.local.yaml",   # git-ignored file with the database passwords
       [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,       # state bucket name, set in YOUR window only
       [string]$Context = "cloudcart-azure"
   )
   $ErrorActionPreference = "Stop"   # stop at the first error

   if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first (the bucket name you were sent)." }
   if (-not (Test-Path $SecretsFile)) { throw "$SecretsFile not found. Create it first (task C, step 2)." }
   $env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)

   $tf = "infra/live/azure"
   terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket" "-backend-config=profile=cloudcart-state"
   if ($LASTEXITCODE -ne 0) { exit 1 }
   terraform "-chdir=$tf" apply -input=false -auto-approve
   if ($LASTEXITCODE -ne 0) { exit 1 }

   az aks get-credentials --resource-group cloudcart-azure-rg --name cloudcart-azure --overwrite-existing
   if ($LASTEXITCODE -ne 0) { exit 1 }

   # The context is named every time, so the script can never touch another cluster.
   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace --kube-context $Context `
       -f charts/cloudcart/values-azure.yaml -f $SecretsFile --wait --timeout 10m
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

   Run it: `$env:CLOUDCART_STATE_BUCKET = "BUCKET_NAME"` then `.\scripts\azure-up.ps1`. (If the chart does not expose a LoadBalancer yet, the last line is `none`: that is fine.)

2. `scripts/azure-down.ps1`. The order matters:

   ```powershell
   # Safe destroy: Kubernetes things first, then Terraform, then check for leftovers.
   param(
       [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
       [string]$Context = "cloudcart-azure"
   )
   $ErrorActionPreference = "Continue"   # keep going so that we always reach the checks
   if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }
   $env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)

   # 1. Remove everything that makes Azure resources (load balancers, disks).
   #    Only if we can log in to THIS cluster: otherwise the commands would hit whatever cluster kubectl used last.
   az aks get-credentials --resource-group cloudcart-azure-rg --name cloudcart-azure --overwrite-existing
   if ($LASTEXITCODE -eq 0) {
       helm uninstall cloudcart -n cloudcart --kube-context $Context --wait
       kubectl --context $Context delete pvc --all -n cloudcart --wait=true --timeout=120s
       # Delete any LoadBalancer service that is left (for example one created by hand).
       kubectl --context $Context get svc -A -o json | ConvertFrom-Json | ForEach-Object { $_.items } |
           Where-Object { $_.spec.type -eq "LoadBalancer" } |
           ForEach-Object { kubectl --context $Context delete svc $_.metadata.name -n $_.metadata.namespace }
       Start-Sleep -Seconds 60   # give Azure time to remove the load balancer rules and IPs
   } else {
       Write-Warning "No cluster login: is the cluster already gone? Skipping the Kubernetes clean-up."
   }

   # 2. Destroy the cluster, the network and the resource group.
   $tf = "infra/live/azure"
   terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket" "-backend-config=profile=cloudcart-state"
   # -target keeps the budget: only the cluster module is destroyed. The quotes are needed (PowerShell splits at the dot).
   terraform "-chdir=$tf" destroy "-target=module.aks" -input=false -auto-approve
   if ($LASTEXITCODE -ne 0) { Write-Warning "terraform destroy failed. Do NOT walk away: read the error."; exit 1 }

   # 3. Check for leftovers. Only the long-lived data group should be listed.
   Write-Output "Resource groups with the cloudcart tag (expect only cloudcart-azure-data):"
   az group list --tag project=cloudcart -o table
   Write-Output "Node resource groups still present (expect none):"
   az group list --query "[?starts_with(name, 'MC_')].name" -o tsv
   Write-Output "Now check the portal: All resources, filter by Type. No load balancers, public IPs or disks."
   ```

3. Test both scripts once: up, check, down. Note the real times.

### Check that it is done

- After `azure-down.ps1`: `az group list --tag project=cloudcart -o table` shows only `cloudcart-azure-data`, and the portal shows no public IPs, load balancers or disks outside it. Screenshot of both.

### Common errors

| Message | Fix |
|---|---|
| `destroy` fails: `PublicIPAddressCannotBeDeleted` or `InUseSubnetCannotBeDeleted` | A Kubernetes load balancer is still there. Run `helm uninstall`, delete all `LoadBalancer` services, wait 2 minutes, run destroy again |
| `destroy` fails with `LoadBalancerInUseByVirtualMachineScaleSet` | Same cause; remove the public IPs on the load balancer, then retry |
| `MC_...` group remains | First check that the name contains `cloudcart-azure`. Then `az group delete --name MC_... --yes --no-wait` |
| Cluster stuck deleting, `DNCCleanupServiceError` | Never delete the VNet or `MC_` group by hand while the cluster still exists. Wait; if still stuck after 30 minutes, ask Niraj |
| `running scripts is disabled on this system` | Run the `Set-ExecutionPolicy` command of task A, prerequisites, step 2 |

### Cost and clean-up

Scripts cost nothing. A cluster left running overnight (12 hours) costs about $2 (see task B): always run `azure-down.ps1` when you stop.

### Pull request checklist

- [ ] Both scripts run without errors; output of one `up` and one `down` pasted
- [ ] No secrets in the scripts (the bucket name is read from an environment variable)
- [ ] Screenshot: portal after destroy shows nothing running
- [ ] Time taken for `up` and `down` noted
- [ ] Real cost so far

## 6. Task E: disaster recovery, phase 1: standby restore

### Goal and why it matters

If AWS fails, Route 53 sends users to a standby. The standby must have recent data. In phase 1 the AWS cluster dumps the database every 15 minutes into the Blob container that `brainstorm8mueen` created (data at most 15 minutes old: the "RPO"). The restore is run by Mueen with the script `scripts/dr-restore.ps1`, because Mueen holds the bucket credentials. You bring the cluster up, watch, check the result, and write the runbook with the real times.

### Prerequisites

- Task C done (the app runs on AKS) and Mueen can run `kubectl` on your cluster (the access from task B).
- Mueen has created the Blob container and the backup job on AWS has written dumps (25-26 Dec), and `dr-restore.ps1` is ready (26 Dec).
- Postgres runs as a StatefulSet on a volume (Niraj, 25-26 Dec). Before that, a restore is lost when the pod restarts. Check: `kubectl --context cloudcart-azure get statefulset,pvc -n cloudcart` shows `postgres` and a volume claim that is `Bound`.

### Steps

1. Bring the cluster up and check the app (`.\scripts\azure-up.ps1`; task C).
2. Tell Mueen the cluster is up. They log in (`az login --tenant TENANT_ID`), get the credentials (`az aks get-credentials --resource-group cloudcart-azure-rg --name cloudcart-azure --admin --overwrite-existing`) and check `kubectl --context cloudcart-azure-admin get nodes`. This is needed again every time the cluster was recreated.
3. Mueen runs the restore (from [operations.md](operations.md), task 4):

   ```powershell
   .\scripts\dr-restore.ps1 -Cloud azure -Context cloudcart-azure-admin
   ```

   Start a stopwatch when they start; the script prints `RESTORE OK in NN s` at the end. The script stops the app, downloads `latest.dump` from Blob, restores it with `pg_restore --clean --if-exists`, and starts the app again.
4. Compare row counts between AWS and Azure. Run this on your cluster; Mueen runs the same line with `--context cloudcart-aws`:

   ```powershell
   $pod = kubectl --context cloudcart-azure -n cloudcart get pod -l app=postgres -o name | Select-Object -First 1
   kubectl --context cloudcart-azure -n cloudcart exec $pod -- psql -U postgres -d cloudcart -c "select (select count(*) from catalog.products) as products, (select count(*) from orders.orders) as orders, (select count(*) from orders.order_items) as items;"
   ```

   The numbers must match AWS at the time of the last dump (a small difference is only orders placed in the last 15 minutes). If AWS is already destroyed, compare with the numbers Mueen saved.
5. Run the smoke test against Azure: `python scripts/smoke_test.py http://EXTERNAL-IP`. Expect `PASS` lines and then `SKIP  checkout tests`. Then practise the takeover once: run the takeover command of task C, step 6, run the smoke test again (`All checks passed.`), and switch read-only back on.
6. Write `docs/runbooks/azure-standby-restore.md`: when to use it, the exact commands, the real times, what to check, the takeover command (`orders.readOnly=false`), and what to do if it fails. Also write the limit of phase 1: orders placed here after a takeover are **not** copied back to AWS.

### Check that it is done

Row counts from both clouds, the restore time, the two smoke tests (read-only with `SKIP`, and after takeover all `PASS`), and the runbook, all in the pull request.

### Common errors

| Message | Fix |
|---|---|
| Mueen: `kubectl` forbidden or no credentials | Check the role assignment (task B, `ops_user_object_id`); the cluster was recreated, so the role must be re-applied: it is in the Terraform, so `azure-up.ps1` restores it |
| `pg_restore: error: role "catalog_svc" does not exist` | Postgres was created without the init script. Reinstall the chart so that the ConfigMap `postgres-init` runs on first start |
| Many `already exists` errors | The restore must use `--clean --if-exists` (the script has it) |
| Counts do not match | Check which dump `latest.dump` is and the time of the last AWS backup (Mueen can list the container) |
| Data gone after pod restart | Postgres is still on `emptyDir`: wait for Niraj's StatefulSet |

### Cost and clean-up

The restore costs only cluster time. Clean up with `azure-down.ps1`; Mueen removes the restore job and secrets from the cluster (they disappear with the cluster anyway).

### What happens after 30 December

Replication (active-passive) and active-active are planned **after submission** (owner `shaikhniraj`): the standby database will follow AWS continuously. Nothing for you before 30 Dec except keeping the cluster module separate from the app code, as in this guide.

### Pull request checklist

- [ ] Runbook added; no secrets (no SAS token, no keys)
- [ ] Output: row counts on both clouds, restore time, smoke test
- [ ] How to run and destroy written down
- [ ] Real cost so far

## 7. What you need from others, and when

| Needed | From | By | If late |
|---|---|---|---|
| State access key and bucket name | Niraj | 21 Dec | You cannot run `terraform init`: ask at once |
| Chart on `main` | Niraj | 22 Dec | Write the cluster code first |
| Routing (Traefik with a public address) in the chart | Niraj | 25 Dec | Use `kubectl port-forward` |
| Postgres as a StatefulSet on a volume | Niraj | 25-26 Dec | Restore tests are unreliable until then |
| Blob container and the backup job | `brainstorm8mueen` | 24-26 Dec | Task E waits |
| `scripts/dr-restore.ps1` | `brainstorm8mueen` | 26 Dec | Write the runbook skeleton |

## 8. Final day (30 December)

Follow the shared order in [README.md](README.md), "Final day". Your steps:

1. Save the evidence (screenshots, outputs, cost page).
2. `.\scripts\azure-down.ps1`, then check the portal.
3. **Wait for Mueen's message** that their storage is destroyed. Their Terraform needs the resource group and the access until then.
4. Remove what you granted, the backup group and the budget:

   ```powershell
   $env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)
   $sub = $env:ARM_SUBSCRIPTION_ID
   az role assignment delete --assignee MUEEN_OBJECT_ID --role Contributor --scope "/subscriptions/$sub/resourceGroups/cloudcart-azure-data"
   az resource list --resource-group cloudcart-azure-data -o table
   az group delete --name cloudcart-azure-data --yes
   terraform -chdir=infra/live/azure destroy
   az group list -o table
   ```

   `az resource list` must print nothing before you delete the group. `terraform destroy` without `-target` also removes the budget. The last command must show no `cloudcart` and no `MC_` group. Then remove Mueen's guest user in Microsoft Entra ID, Users.
5. Tell Niraj that you are finished, so that they delete your AWS state key (only after your last `terraform destroy`). Send your real total cost to `shaikhniraj` for `docs/cost.md`.
