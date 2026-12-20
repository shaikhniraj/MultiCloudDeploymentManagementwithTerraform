# CloudCart team plan (21 to 30 December 2026)

This plan splits the remaining work between the four of us. It replaces the schedule in section 8 of `PROJECT_PLAN.md`. A step-by-step guide for each task will follow.

## Where we are (20 December)

- **Done:** the app runs locally with Docker Compose. CI tests, builds and scans the images. AWS has the Terraform state bucket, a budget and the network.
- **In progress:** the Helm chart (branch `feat/helm-chart`).
- **Not started:** the three Kubernetes clusters, failover, backups and monitoring.

## Who does what

| GitHub user | Area | Delivers | Branches |
|---|---|---|---|
| `shaikhniraj` | Core, AWS, failover | Helm chart, kind test in CI, EKS, S3, Route 53, reviews | `feat/helm-chart`, `feat/aws-eks`, `feat/dns-failover` |
| `sachindew077-byte` | Azure | AKS, Blob storage, Azure budget, app running on AKS | `feat/azure-aks` |
| `mahidev0` | Google Cloud | GKE, storage bucket, GCP budget, app running on GKE | `feat/gcp-gke` |
| `brainstorm8mueen` | Operations | Backup and tested restore, Vault, Grafana, Slack alerts | `feat/backup-restore`, `feat/monitoring` |

## Timeline

| Dates | Core and AWS | Azure and Google Cloud | Operations | Checkpoint |
|---|---|---|---|---|
| 21-22 Dec | Finish Helm chart and kind test, merge | Account, budget, network and cluster code | Backup and restore scripts on Docker Compose | Chart is on `main` |
| 23-24 Dec | EKS and deploy | Deploy the chart to the cluster | Backup CronJob, Vault | AWS has a public URL |
| 25-26 Dec | Route 53 failover | Public URL and smoke test passing | Copies to all three buckets, Grafana, Slack | All three clouds work |
| 27 Dec | Reviews and fixes | Runbook | Restore test | Everything merged |
| 28 Dec | **Everyone:** failover and restore tests, record the times | | | |
| 29 Dec | **Everyone:** documents, cost report, demo video | | | |
| 30 Dec | Submit, then destroy all clusters | | | |

If we fall behind, we drop the extras (load test, cost comments on pull requests) and never failover or restore.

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
