# CloudCart - Google Cloud (GKE) Runbook

**Owner:** Mohini Kashyap (@mahidev0)
**Branch:** feat/gcp-gke
**Created:** 26 December 2026
**Last updated:** 29 December 2026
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

Coordinated AWS-GCP DNS failover and failback were successfully tested on 29 December 2026. Cross-cloud database backup and restore testing remains pending with the Operations team.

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
5. Waits up to 60 seconds for application disk cleanup, subject to API response time.
6. Destroys the GKE Terraform module.
7. Checks remaining clusters, compute instances, disks, forwarding rules and reserved IP addresses.
8. Returns exit code 1 if any checked resources remain.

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

Historical validation results as of 26 December 2026. See section 18 for subsequent results.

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

## 18. Follow-up validation - 28 and 29 December 2026

### 18.1 Peer review improvements

The GCP lifecycle scripts were updated following team review:

- Wait for application persistent disk deletion before Terraform destroy.
- Check remaining compute instances and other deployment resources.
- Return a non-zero exit code when checked resources remain.
- Read the deployment region from terraform.tfvars and pass it to Helm.
- Integrate the latest main branch and updated application images.

Review fixes commit: ce14422.

### 18.2 Fresh deployment validation - 28 December

| Test | Result |
|---|---|
| Fresh automated GKE provisioning | PASS - 6 resources added |
| Helm installation | PASS |
| Standby smoke test | 4/4 PASS |
| Checkout in standby mode | SKIP - expected |
| Updated cleanup script | PASS - 6 resources destroyed |
| Checked deployment resources remaining | 0 |
| Billing budget preservation | PASS |

### 18.3 Coordinated disaster recovery test - 29 December

AWS EKS was the primary environment in us-east-1.
GCP GKE was the read-only standby environment in us-central1.

A fresh GCP environment was provisioned using the automated start script.
All four standby smoke checks passed.

The AWS owner simulated a product service failure by scaling down
the service. DNS resolution subsequently switched to GCP.
The common application URL was retained.

After AWS service restoration, DNS resolution and HTTP requests
returned to AWS. Browser validation confirmed product catalogue
recovery on the primary environment.

| Observation time (IST) | Event |
|---|---|
| 19:27 | AWS application baseline verified |
| 19:31 | GCP DNS registration confirmed |
| 19:34 | AWS product service HTTP 503 observed |
| 19:37 | GCP frontend reached; product recovery still pending |
| 19:39 | GCP product catalogue recovery confirmed |
| 19:52 | AWS product catalogue recovery confirmed in Chrome |

### 18.4 Disaster recovery results

| Validation | Result |
|---|---|
| AWS to GCP DNS failover | PASS |
| Same application domain retained | PASS |
| GCP cloud and region identification | PASS |
| GCP read-only standby mode | PASS |
| GCP product catalogue recovery | PASS |
| GCP to AWS DNS failback | PASS |
| HTTP 200 from AWS endpoint | PASS |
| AWS product catalogue recovery | PASS |
| Cross-cloud database backup and restore | Pending |

Approximately five minutes elapsed between the first observed
AWS product failure and confirmed GCP catalogue recovery.

This is an observed client-side recovery interval, not a formally
measured RTO. Exact failure and restoration timestamps must be
correlated with the AWS owner's records.

Temporary HTTP 503 responses and differences between DNS,
HTTP and browser observations were recorded during testing.
Zero downtime is not claimed.

RPO remains unverified until database backup and restore testing
is completed.

### 18.5 Interrupted Terraform destruction recovery

An unexpected laptop shutdown interrupted the final GCP cleanup.

Manual cloud resource checks confirmed zero remaining GKE clusters,
compute instances, disks, forwarding rules and reserved IP addresses.

Terraform state still contained GKE module entries, and an existing
remote state lock prevented a new execution plan.

Recovery procedure:

1. Verify that no local Terraform process is running.
2. Confirm that no teammate is operating on the same remote state.
3. Identify the stale lock from the interrupted operation.
4. Remove only the confirmed stale lock using Terraform force-unlock.
5. Generate a targeted destroy plan with state locking enabled.
6. Review and destroy the four remaining resources: custom VPC,
   subnet, node IAM binding and node service account.
7. Verify the final Terraform state.

Final state:

```text
data.google_project.this
google_billing_budget.monthly
```

All GKE module state entries were removed.
The billing budget remained in Terraform state.

Never force-unlock an active state lock or disable locking as a
workaround for concurrent Terraform operations.

### 18.6 Current status

- GCP infrastructure and lifecycle automation: validated.
- Basic AWS-GCP failover and failback: validated.
- GCP infrastructure cleanup and state recovery: complete.
- Cross-cloud backup restoration and RPO validation: pending.
- Final integration and remaining project enhancements: pending.
