# Team guides

One step-by-step guide per person. Each says what to build, the commands to run, the code to type, what you should see, how to prove it works, common errors, the cost and how to destroy everything cleanly. The plan they follow is [../team-plan.md](../team-plan.md); shared Terraform state is explained in [../state-access.md](../state-access.md).

| Guide | Person (GitHub) | Area | Branches |
|---|---|---|---|
| [niraj.md](niraj.md) | `shaikhniraj` | Lead: Helm chart, CI for chart and Terraform, EKS, access for operations, Route 53 failover, reviews | `feat/helm-chart`, `feat/chart-kind-ci`, `feat/aws-eks`, `feat/dns-failover` |
| [azure.md](azure.md) | `sachindew077-byte` | Azure budget, AKS, app on AKS, standby restore, access for operations | `feat/azure-aks` |
| [gcp.md](gcp.md) | `mahidev0` | GCP budget, GKE, app on GKE, standby restore, access for operations | `feat/gcp-gke` |
| [operations.md](operations.md) | `brainstorm8mueen` | Owns the three backup buckets; backups to three clouds, restore script and test, Vault, Grafana, Slack alerts | `feat/ops-buckets`, `feat/backup-restore`, `feat/monitoring` |

## Order of work

Before 30 December only **phase 1** (backup and restore) is built. Replication, active-active and the DR strategy script come after the submission.

| Step | Who | When | What |
|---|---|---|---|
| 1 | Niraj | 21 Dec | Unblock the team: state keys, `.gitignore` patterns, the container name in the chart (niraj.md section 1) |
| 2 | Everyone | 21 Dec | Install tools, get state access, start own guide. Azure and GCP: task A (budget) first |
| 3 | Operations | 21-22 Dec | Ask Niraj, `sachindew077-byte` and `mahidev0` for temporary access to create a bucket and use their cluster |
| 4 | Niraj | 22 Dec | Chart and CI merged to `main` |
| 5 | Azure, GCP, Niraj | by 24 Dec | **Give Mueen the access, privately** (commands in each guide). No one creates a bucket except Mueen |
| 6 | Azure, GCP, Operations | 21-24 Dec | Clusters (B), deploy chart (C); operations: local backup, Vault, then the three buckets in Terraform (task 3A) |
| 7 | Niraj | 23-25 Dec | EKS, public address, scrape annotations, domain |
| 8 | Niraj | 25-26 Dec | Postgres as a StatefulSet right after the catalog service; Route 53 failover |
| 9 | Operations | 25-26 Dec | Dumps to all three buckets; Prometheus on all clusters; Grafana and Slack |
| 10 | Operations with Azure and GCP | 26-27 Dec | Restore on each standby (Mueen runs the script, the owner brings the cluster up); runbooks |
| 11 | Everyone | 28 Dec | Game day: destroy AWS, restore on Azure, rebuild AWS (operations.md, task 4, step 5) and failover test; record the times |
| 12 | Everyone | 29 Dec | Documents, cost report, demo video |
| 13 | Everyone | 30 Dec | Submit, then the shared final day below |

After 30 December: active-passive replication, active-active and `dr.ps1` (niraj.md section 10).

## What the project must show, and where it is done

| Requirement | Guide and task | Done when |
|---|---|---|
| Kubernetes on AWS, Azure and Google with Terraform | niraj.md section 6b; azure.md tasks A and B; gcp.md tasks A and B | `kubectl get nodes` shows 2 `Ready` nodes on each cloud |
| The app runs on all three | niraj.md section 6b; azure.md and gcp.md task C | The smoke test passes on each address; the footer shows the cloud |
| DNS failover | niraj.md section 7 | `failover-test.ps1` prints `FAILOVER OK` with a time; the third cloud was tested once |
| Backups in all three clouds | operations.md tasks 3A and 3 | A dump less than 15 minutes old in S3, Blob and GCS |
| A **tested** restore | operations.md tasks 1 and 4; azure.md and gcp.md task E | `RESTORE OK` on Azure and Google, counts equal to AWS, RTO and RPO in the runbook |
| Dashboards | operations.md task 5 | One Grafana dashboard with data from all three clouds |
| Slack alerts | operations.md task 6 | A screenshot of each of the four alerts in Slack |
| Vault | operations.md task 2 | The database passwords, backup keys, Grafana token and Slack webhook come from Vault by script; none are in Git |
| CI/CD on GitHub | `app-ci` (exists); niraj.md section 5 | `app-ci`, `chart-kind` and `infra-ci` are green |
| Low cost, with budgets | azure.md and gcp.md task A (AWS: `infra/live/bootstrap`); niraj.md section 8 | A budget in code in each cloud; `docs/cost.md` with real costs |
| Nothing left running | the `*-down.ps1` scripts; "Final day" below | Leftover checks are empty; screenshots of the three consoles |
| Documentation | every task; niraj.md section 9 (29 Dec) | README, runbooks (backup-restore, failover, Azure and Google standby), ADRs, cost report, demo video |

## The Helm chart: what exists and when

The chart is on branch `feat/helm-chart` and is **not on `main` yet**. Every step that installs the chart depends on it. State on 21 Dec:

| Chart piece | State on 21 Dec | Needed by | Guides that depend on it |
|---|---|---|---|
| web, catalog-service, orders-service, order-worker, postgres, redis, nats, secrets, migration Jobs | on the branch, not merged | 22 Dec | Azure C, GCP C, Operations 3 |
| Container name of orders-service | **wrong (`-service`): every install fails until it is fixed** | 21 Dec | all |
| Traefik (`templates/traefik.yaml`): routes `/` and `/api/*`, Service `traefik` with the only public address | written, to be committed (niraj.md section 4) | 25 Dec | smoke tests, C and D, Route 53, site check |
| `chart-kind` and `infra-ci` workflows | to come (niraj.md section 5) | 22 Dec | reviews |
| Pod annotations for Prometheus | to come (niraj.md section 4) | 25 Dec | Operations 5 |
| Postgres as a StatefulSet on a volume (today `emptyDir`) | to come (niraj.md section 4) | 25-26 Dec | every restore test |
| `values-azure.yaml`, `values-gcp.yaml` | each owner writes their own | 24 Dec | Azure C, GCP C |

Values keys in the chart: `registry`, `tag`, `logLevel`, `web.replicas`, `catalog.replicas`, `catalog.cacheTtlSeconds`, `orders.replicas`, `orders.readOnly`, `worker.replicas`, `worker.failRate`, `cloud.name`, `cloud.region`, `traefik.replicas`, `traefik.serviceType`, and the passwords `secrets.postgresPassword`, `secrets.catalogDbPassword`, `secrets.ordersDbPassword` (given at install time in a git-ignored file). Images are `ghcr.io/shaikhniraj/cloudcart-<service>:<commit sha>` and are public. When a step fails because a piece above does not exist yet, use the "if late" column in the guide's dependency table and tell Niraj.

## After every restart of a cluster

A new cluster has an empty database and a new public address. Always in this order:

1. The owner runs the `*-up.ps1` script.
2. Mueen connects `kubectl` again (operations.md, task 3A, step 11) and restores a dump. **On AWS before the backup CronJob is started**, otherwise the empty database overwrites the newest backup.
3. On AWS: the backup CronJob. On all clouds: Prometheus.
4. Niraj puts the new address in `infra/live/dns` and applies.

## Rules that apply to all guides

- This repository is **public**: never commit keys, tokens, passwords, SAS URLs, webhook URLs, account or project IDs, the state bucket name, `*.tfvars`, `*-key.json`, `*.local.yaml` or kubeconfig files. Access for Mueen is granted privately and removed after the submission.
- Destroy your own cluster at the end of every session (there is no automatic destroy). Order: Helm release and volumes and load balancers first, then `terraform destroy`, then look in the console for leftovers.
- A pull request is done when it has: `terraform fmt` and `validate` passing (where there is Terraform), no secrets, a screenshot or output as proof, how to run and destroy, and the real cost so far.
- Stuck for more than two hours: send a message.
- Screenshots and pasted output must not show account IDs, project IDs, bucket names that contain them, or kubectl context names that contain them. Hide or crop them.
- The few items marked **to verify** need a real account to check. niraj.md section 12 lists them.
- Restore and failover tests need more than one cluster at a time: agree on the hours, so that nobody's cluster runs for nothing.

## Who needs what from whom

| From | To | What | By |
|---|---|---|---|
| Niraj | Everyone | State access key and bucket name (private) | 21 Dec |
| Niraj | Azure, GCP | Chart on `main`; values key names; routing and persistence | 22-26 Dec |
| Niraj | Operations | Key of the IAM user `mueen-ops`; EKS access entry; scrape annotations | 24-25 Dec |
| Azure | Operations | Guest access, tenant and subscription ID, Contributor on the resource group `cloudcart-azure-data`, a cluster role on AKS | 24 Dec |
| GCP | Operations | Roles on the project (bucket, service account and key, GKE), private | 24 Dec |
| Operations | Everyone | Bucket-only keys stay in Operations' Vault; nothing is handed to the cluster owners | 24 Dec |
| Operations | Azure, GCP | Runs `scripts/dr-restore.ps1` on their standby cluster; backup runbook | 26-27 Dec |
| Operations | Azure, GCP, Niraj | "My destroy is finished": only then is Mueen's access removed | 30 Dec |

## Final day (30 December)

The order matters: Mueen's Terraform needs the access in all three clouds, and everybody's Terraform needs the state bucket.

| Step | Who | What | Wait for |
|---|---|---|---|
| 1 | Everyone | Submit. Save screenshots, outputs and cost pages | |
| 2 | Operations | Switch the synthetic check off | 1 |
| 3 | Niraj, Azure, GCP | Destroy DNS and the clusters: `infra/live/dns`, then `aws-down.ps1`, `azure-down.ps1`, `gcp-down.ps1` | 2 |
| 4 | Operations | Destroy the alerts, then the buckets, the backup users and their keys. Tell the others | 3 |
| 5 | Azure, GCP, Niraj | Remove Mueen's access; delete the resource group `cloudcart-azure-data`; destroy the budgets and the VPC | 4 |
| 6 | Niraj | Delete the three state keys | 5, all three finished |
| 7 | Everyone | Check the three consoles together; check the cost pages again two days later | 6 |

The state bucket stays until the project has been graded (niraj.md, "Final day").

## Costs (estimates; AWS and Google from `PROJECT_PLAN.md` section 4.1, Azure from the price list of 21 Dec)

| Cloud | About per hour with the app running |
|---|---|
| AWS (EKS, 2 Spot `t3.medium`) | $0.17 |
| Azure (AKS, 2 regular `D2as_v5`) | $0.16 |
| Google (GKE, one zone, 2 Spot nodes) | $0.06 |
| Total | about $0.39 |

All three clusters for 6 hours cost about $2.40. `PROJECT_PLAN.md` says $0.32 an hour, with cheaper Azure nodes that AKS does not support.
