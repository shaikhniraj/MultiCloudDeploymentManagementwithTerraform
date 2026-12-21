# CloudCart team plan (21 to 30 December 2026)

This plan splits the remaining work between the four of us. It replaces the schedule in section 8 of `PROJECT_PLAN.md`. A step-by-step guide for each task will follow.

## Where we are (20 December)

- **Done:** the app runs locally with Docker Compose. CI tests, builds and scans the images. AWS has the Terraform state bucket, a budget and the network.
- **In progress:** the Helm chart (branch `feat/helm-chart`).
- **Not started:** the three Kubernetes clusters, failover, backups and monitoring.

## Who does what

| GitHub user | Area | Delivers | Branches |
|---|---|---|---|
| `shaikhniraj` | Core, AWS, failover | Helm chart (Postgres as a StatefulSet), CI/CD, EKS, Route 53, reviews. After 30 Dec: database replication and the DR strategy script | `feat/helm-chart`, `feat/aws-eks`, `feat/dns-failover` |
| `sachindew077-byte` | Azure | AKS, Azure budget, app on AKS, standby restore, start and destroy scripts | `feat/azure-aks` |
| `mahidev0` | Google Cloud | GKE, GCP budget, app on GKE, standby restore, start and destroy scripts | `feat/gcp-gke` |
| `brainstorm8mueen` | Operations | The three backup buckets (S3, Azure Blob, GCS), the backup job (dump every 15 minutes, copied to the buckets), restore script and test, Vault, Grafana, Slack alerts | `feat/backup-restore`, `feat/monitoring` |

## Disaster recovery: build in phases

Whoever deploys the platform picks a strategy, and one script sets it up (for example `scripts/dr.ps1 -Strategy passive`). AWS runs first; the script builds the Azure and Google Cloud side for the chosen strategy.

| Phase | Strategy | How data reaches the other clouds | Owner | When |
|---|---|---|---|---|
| 1 (base) | Backup and restore | A dump every 15 minutes to S3, Blob and GCS, restored on the standby clusters | `brainstorm8mueen`, with the Azure and Google Cloud owners | Clusters are up |
| 2 | Active-passive | Standby databases follow the AWS primary continuously (proposed: CloudNativePG replica clusters) | `shaikhniraj` | After 30 Dec, once the phase 1 restore test passes |
| 3 | Active-active | Needs writes in more than one cloud; method not yet decided | `shaikhniraj` | After phase 2 works |

**Before 30 December we build phase 1 only (backup and restore).** Phases 2 and 3 come after submission. Each phase must work on its own, so we always have something to demonstrate. Active-active is much harder than the other two.

Keep each cloud's setup in its own module, so the script can add a DR layer without rework.

## Timeline

| Dates | Core and AWS | Azure and Google Cloud | Operations | Checkpoint |
|---|---|---|---|---|
| 21-22 Dec | Finish Helm chart and kind test, merge | Account, budget, network and cluster code | Backup and restore scripts on Docker Compose | Chart is on `main` |
| 23-24 Dec | EKS and deploy | Deploy the chart to the cluster | Backup CronJob, Vault | AWS has a public URL |
| 25-26 Dec | Route 53 failover, Postgres as a StatefulSet | Public URL and smoke test passing | Copies to all three buckets, Grafana, Slack | All three clouds work |
| 27 Dec | Reviews and fixes | Standby restore, runbook | Restore test | Base merged and tested |
| 28 Dec | **Everyone:** failover and restore tests, record the times | | | |
| 29 Dec | **Everyone:** documents, cost report, demo video | | | |
| 30 Dec | Submit, then destroy all clusters | | | |

If we fall behind, we drop the extras (load test, cost comments on pull requests) and never failover or restore.

## Access for backup and restore

`brainstorm8mueen` owns the backup buckets, so he needs access in each cloud, given privately and never committed:

- **Azure:** `sachindew077-byte` gives Mueen permission to create the Blob storage in their Azure account, and access to the AKS cluster.
- **Google Cloud:** `mahidev0` gives Mueen permission to create the bucket in their Google Cloud project, and access to the GKE cluster.
- **AWS:** `shaikhniraj` gives Mueen permission to create the S3 bucket, and access to the EKS cluster.
- **Cluster access** lets Mueen reach Postgres, run the backup job and test the restore.
- **Limits:** access covers only what the backup work needs. The backup job gets keys that work for one bucket only, so a leak stays small.

Remove all of this access after submission.

## Decisions

- **Backup buckets (decided):** `brainstorm8mueen` owns the three backup buckets, so destroying a cluster never deletes backups. His buckets are created in separate Terraform folders with his own state file under `ops/`. This needs no change to the state policy.
- **No nightly auto-destroy (decided):** it would need Azure and Google credentials stored in a public repository. Each cloud owner destroys their own cluster at the end of every work session.
- Budgets: left as they are for now (AWS 5 USD) and can be changed later.

## How review works

1. Work on your own branch and open a pull request to `main`.
2. When CI is green, message `shaikhniraj`.
3. The pull request is reviewed and the findings are sent back to you.
4. Fix them, then it is squash-merged.

## When a task is done

The pull request has:

- passing `terraform fmt` and `terraform validate`, where it has Terraform
- no passwords, keys or tokens (this repository is public)
- a screenshot or command output showing that it works
- a short note on how to run it and how to destroy it
- the real cost so far

## Rules for everyone

- Destroy your cluster at the end of each working session.
- Use your own cloud account and never share its password.
- Pass backup access keys privately. Never commit them or post them in a pull request.
- Keep Azure code in `infra/live/azure` and Google Cloud code in `infra/live/gcp`, each with its own Helm values file, to avoid merge conflicts.
- Ask early. If you are stuck for more than two hours, send a message.

## To agree on 21 December

- [ ] Everyone has accepted the repository invitation.
- [ ] Azure and Google Cloud accounts are ready, with a budget alert.
- [ ] Terraform state: everyone uses one S3 bucket, with a separate key and file each ([how to set it up and use it](state-access.md)).
- [ ] Container images: make the GHCR packages public so all clusters can pull them (proposed).
- [ ] A domain name is bought (needed by 25 December).
