# CloudCart - Google Cloud (GKE) Runbook

**Owner:** Mohini Kashyap (@mahidev0)
**Branch:** feat/gcp-gke
**Date:** 26 December 2026
**Environment:** Google Cloud Platform (GCP)

## 1. Overview

GCP hosts the CloudCart standby environment as part of the
multi-cloud disaster recovery architecture.

AWS is the primary environment. GCP serves the application
in read-only mode during normal standby operation.

Infrastructure is provisioned using Terraform, and the
application is deployed using Helm.

## 2. Infrastructure

| Component | Configuration |
|---|---|
| Cloud | Google Cloud Platform |
| Region | us-central1 |
| Zone | us-central1-a |
| Kubernetes | Google Kubernetes Engine |
| Cluster | cloudcart-gcp |
| Network | Custom VPC |
| Subnet | 10.30.0.0/24 |
| Node pool | Spot |
| Worker nodes | 2 |
| Machine type | e2-medium |
| Node disk | 30 GB pd-standard |
| Database | PostgreSQL StatefulSet |
| Database storage | 10 GiB standard-rwo |
| Load balancer | Traefik |
| Deployment | Helm |
| Namespace | cloudcart |
| Terraform state | Shared AWS S3 backend |
| Monthly budget | INR 2700 |
| Standby mode | Read-only |

## 3. Prerequisites

Install and configure:

- Terraform 1.10 or newer
- Google Cloud CLI
- GKE authentication plugin
- kubectl
- Helm
- AWS CLI
- Python 3.12 or compatible version
- Git
- GCP project with billing enabled
- Required Google Cloud APIs
- AWS access profile for shared Terraform state

The shared state access procedure is documented in
[State Access](../state-access.md).

The original GCP implementation guide is available
[here](../guides/gcp.md).

## 4. Local configuration

Run the commands from the repository root.

Authenticate to Google Cloud:

```powershell
gcloud.cmd auth login
gcloud.cmd config set project YOUR_GCP_PROJECT_ID
gcloud.cmd auth application-default login
```

Enable the required APIs:

```powershell
gcloud.cmd services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com container.googleapis.com compute.googleapis.com storage.googleapis.com iam.googleapis.com billingbudgets.googleapis.com cloudbilling.googleapis.com
```

Configure the AWS state profile:

```powershell
aws configure --profile cloudcart-state
```

Use the access credentials provided privately by the project
owner and set the default region to us-east-1.

Set the shared Terraform state bucket:

```powershell
$env:CLOUDCART_STATE_BUCKET = "YOUR_STATE_BUCKET_NAME"
```

Create the local Terraform configuration:

```powershell
Copy-Item infra/live/gcp/terraform.tfvars.example infra/live/gcp/terraform.tfvars
```

Update the local file with your own project ID, billing account,
region, zone, currency and budget.

Create a git-ignored `secrets.gcp.local.yaml` file containing
strong, unique database passwords.

```yaml
secrets:
  postgresPassword: "REPLACE_WITH_STRONG_PASSWORD"
  catalogDbPassword: "REPLACE_WITH_STRONG_PASSWORD"
  ordersDbPassword: "REPLACE_WITH_STRONG_PASSWORD"
```

Do not commit the actual secrets file or change passwords
without coordinating with an existing database.

## 5. Terraform initialization and validation

```powershell
terraform -chdir=infra/live/gcp init "-backend-config=bucket=$env:CLOUDCART_STATE_BUCKET" "-backend-config=profile=cloudcart-state"
```

```powershell
terraform fmt -recursive infra/modules/gcp-gke
terraform fmt -recursive infra/live/gcp
terraform -chdir=infra/live/gcp validate
terraform -chdir=infra/live/gcp plan
```

Review the plan before provisioning infrastructure.

Do not proceed if an unexpected replacement or deletion
is listed.

## 6. Start the environment

```powershell
.\scripts\gcp-up.ps1
```

The script performs the following operations:

1. Verifies project and zone configuration.
2. Initializes the shared Terraform backend.
3. Provisions GKE infrastructure.
4. Configures Kubernetes authentication.
5. Configures the cloudcart-gcp context.
6. Deploys CloudCart using Helm.
7. Enables read-only standby mode.
8. Returns the public LoadBalancer IP.

The final output line contains the public IP on success.

The script uses automatic Terraform approval. Review
the Terraform plan before executing it.

## 7. Verify the application

```powershell
kubectl --context cloudcart-gcp get nodes
kubectl --context cloudcart-gcp get pods -n cloudcart
kubectl --context cloudcart-gcp get svc -n cloudcart
kubectl --context cloudcart-gcp get pvc -n cloudcart
```

Open the public IP returned by Traefik in a browser.

Run the standby smoke test:

```powershell
py -3.12 scripts/smoke_test.py http://PUBLIC_IP
```

Expected results:

- Cloud identification: gcp
- Read-only mode: True
- Product listing: PASS
- Redis caching: PASS
- Product search: PASS
- Checkout: SKIP

## 8. Checkout functionality testing

Only perform this test on an isolated test environment
with team coordination. Do not enable writes on a live
disaster recovery standby during normal operation.

Temporarily enable checkout:

```powershell
helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-gcp --reuse-values --set orders.readOnly=false --wait
```

Execute the full smoke test:

```powershell
py -3.12 scripts/smoke_test.py http://PUBLIC_IP
```

Restore standby mode immediately after testing:

```powershell
helm upgrade cloudcart charts/cloudcart -n cloudcart --kube-context cloudcart-gcp --reuse-values --set orders.readOnly=true --wait
```

Repeat the standby smoke test.

## 9. Backup and disaster recovery

The Operations team owns the GCS backup bucket and
cross-cloud backup and restore workflow.

The GCP owner must coordinate with Operations to provide
the minimum required bucket and Kubernetes permissions.

Backups must be managed separately from the GKE module.

Before destroying an environment containing important data,
verify that the required backup exists and can be restored.

Cross-cloud database restore and coordinated DNS failover
testing are pending and must not be considered complete
until tested with the team.

## 10. Stop and destroy the environment

WARNING: This operation deletes the application and its
local PostgreSQL persistent storage.

Coordinate with the team and verify backups before
destroying an environment containing required data.

```powershell
.\scripts\gcp-down.ps1
```

Review the project and zone shown in the confirmation prompt.

Enter DESTROY to proceed.

The script:

1. Verifies the selected GCP project.
2. Removes the application LoadBalancer.
3. Uninstalls the Helm release.
4. Deletes application namespace PVCs.
5. Destroys the GKE Terraform module.
6. Lists remaining clusters, disks, forwarding rules
   and reserved IP addresses.

The budget alert and separately managed backup storage
are preserved.

Targeted destruction is used for this implementation
to preserve the budget resource. Terraform may display
a resource targeting warning.

Review remaining infrastructure before ending the session.

## 11. Post-destroy verification

```powershell
terraform -chdir=infra/live/gcp state list
```

Expected remaining Terraform references:

```text
data.google_project.this
google_billing_budget.monthly
```

Verify Google Cloud resources:

```powershell
gcloud.cmd container clusters list
gcloud.cmd compute instances list
gcloud.cmd compute disks list
gcloud.cmd compute forwarding-rules list
gcloud.cmd compute addresses list
```

Check the billing console for actual usage charges.
Do not assume that an empty resource list means the
total historical cost is zero.

## 12. Troubleshooting

### Google Cloud CLI PowerShell error

Use `gcloud.cmd` when the PowerShell wrapper fails.

### Unexpected GKE cluster replacement

Terraform detected a difference between the temporary
default node configuration and the separately managed
Spot node pool.

The following lifecycle configuration was added to the
GKE cluster resource:

```hcl
lifecycle {
  ignore_changes = [node_config]
}
```

The subsequent Terraform plan reported no changes.

### Invalid Terraform target in PowerShell

An unquoted Terraform module target produced an
argument parsing error.

The target was corrected to:

```powershell
"-target=module.gke"
```

The destroy script was successfully retried.

## 13. Security considerations

Never commit:

- AWS access keys
- GCP credentials
- Database passwords
- Actual terraform.tfvars
- Terraform state files
- Local kubeconfig files
- Shared S3 bucket name
- Private cloud account identifiers

Commit the Terraform dependency lock file and
placeholder-based configuration examples.

Use least-privilege permissions and remove temporary
team access after project submission.

## 14. Cost and resource management

Monthly budget: INR 2700.

The budget is an alerting mechanism, not an automatic
spending limit.

Cost-saving measures include:

- Zonal GKE cluster
- Spot worker nodes
- Small worker machine types
- Reduced application replica counts
- Destruction after each working session

Actual billed cost: pending billing report verification.

## 15. Validation results

Test date: 26 December 2026.

| Test | Result |
|---|---|
| Terraform formatting | PASS |
| Terraform validation | PASS |
| Initial manual GKE provisioning | PASS |
| GKE worker node readiness | PASS |
| Helm deployment | PASS |
| Standby smoke test | PASS |
| Full checkout smoke test | 11/11 PASS |
| Read-only mode restoration | PASS |
| Start script syntax validation | PASS |
| Start script on existing infrastructure | PASS |
| Fresh deployment using start script | Pending |
| Destroy script syntax validation | PASS |
| Destroy script execution after correction | PASS |
| Infrastructure destruction | 6 resources destroyed |
| Remaining Compute Engine instances | 0 |
| Remaining disks | 0 |
| Remaining forwarding rules | 0 |
| Remaining reserved IPs | 0 |
| Budget Terraform state preservation | PASS |
| Cross-cloud backup restoration | Pending |
| Coordinated DNS failover | Pending |

## 16. Current environment status

GKE infrastructure has been destroyed after successful
deployment and application testing.

The GCP project, billing budget and shared Terraform
backend remain available for the next deployment and
disaster recovery test.

## 17. References

- [GCP implementation guide](../guides/gcp.md)
- [Shared Terraform state access](../state-access.md)
- [Team project plan](../team-plan.md)
- [DNS failover runbook](failover.md)
- [Terraform GKE guidance](https://registry.terraform.io/providers/hashicorp/google/latest/docs/guides/using_gke_with_terraform)
