# CloudCart: Multi-Cloud Deployment and Management with Terraform

Progress review, 29 December 2026.

## 1. The project in one minute

CloudCart is a small online store built as microservices. The goal is to run it on
**AWS (EKS), Azure (AKS) and Google Cloud (GKE)**, all created with Terraform.
If one cloud fails, users are sent to another. Data is backed up to all three.

## 2. The plan

```mermaid
flowchart LR
    A[1. Foundation<br/>CI, state, budget] --> B[2. Kubernetes<br/>Helm on a local cluster]
    B --> C[3. Three clusters<br/>GKE, AKS, EKS]
    C --> D[4. Failover and<br/>disaster recovery]
    D --> E[5. Monitoring, cost,<br/>documentation]
```

## 3. Where we are

| Area | Status |
|---|---|
| Application (web, catalog, orders, worker) | Done, runs locally with Docker Compose |
| CI: tests and web build | Done |
| CI: Docker image build | Done |
| CI: security scan (Trivy) and SBOM | Done |
| CI: Terraform format and syntax check | Done, 22 Dec |
| Publish images to GitHub registry | Done, all 4 images |
| AWS admin user with MFA | Done |
| Terraform remote state (S3) | Done |
| AWS budget alert (5 USD) | Done |
| AWS network (VPC, 2 public subnets) | Done |
| Helm chart (tested on k3s and in CI with a smoke test) | Done, 21 Dec |
| EKS cluster with a permanent Postgres disk | Done, 21 Dec: 11 smoke-test checks passed, destroyed clean |
| AKS cluster (Azure) | Done, 28 Dec: ran as the read-only standby in the 23 Dec failover test |
| GKE cluster (Google Cloud) | Done, 29 Dec: ran as the read-only standby in the failover test |
| DNS failover (Route 53) | Done: AWS to Azure and back passed on 23 Dec, AWS to Google Cloud and back on 29 Dec |
| Backups to three clouds and restore test | To do |
| Grafana dashboards and Slack alerts | To do |
| Runbooks | DNS failover done, others to do |
| Architecture decisions | First four done |

In short: the foundation, the Helm chart, the three clusters and the DNS failover between them
are done. Backups and monitoring are still ahead.

## 4. How it works today

1. I create a branch and make a change.
2. I open a pull request. GitHub Actions runs 9 checks:
   3 Python test jobs, 1 web build, 4 image build and scan jobs, and 1 Helm install
   with a smoke test. Changes in `infra` also get a Terraform check.
3. Only when the checks pass do I squash-merge into `main`.
4. After the merge, the images are published, tagged with the commit ID.

Infrastructure:

- `infra/live/bootstrap`: state bucket (versioned, encrypted, not public) and budget.
- `infra/live/aws`: the VPC and the EKS cluster.
- `infra/live/azure`: the network, the AKS cluster and the budget.
- `infra/live/gcp`: the network, the GKE cluster and the budget.
- `infra/live/dns`: the `cloudcarts.shop` zone, the health checks and the failover records.
  See the [failover runbook](runbooks/failover.md).

The state of `aws`, `azure`, `gcp` and `dns` is stored in the bucket, with locking. `scripts/aws-up.ps1`
creates the cluster, installs the app and updates the DNS. `scripts/aws-down.ps1` removes
the cluster. The `azure` and `gcp` scripts do the same for the other clouds, but
the DNS is updated separately with `scripts/dns-update.ps1`.

## 5. Demo steps

Before the review: start Docker Desktop.

1. Start the app: `docker compose up -d`, then open http://localhost:8080 and place an order.
2. Check it end to end: `python scripts/smoke_test.py`
3. GitHub: show the Actions run with 9 green checks and the SBOM files.
4. GitHub: show the merged pull requests.
5. AWS console (us-east-1): the state bucket, the budget and the `cloudcart-aws` VPC.

## 6. A problem we solved

The security scan blocked the web image because its base image had critical
vulnerabilities. I first moved to a newer base image. The image still pinned an old
nginx, so I removed unused modules and upgraded nginx in our own build. The scan
then passed. I did not turn off or weaken the scan.

## 7. Cost decisions

- No NAT gateway, which saves about 1 USD a day.
- Spot worker nodes for the AWS cluster.
- The AWS cluster is destroyed after each session. The DNS zone and health check stay on,
  for about 1 USD a month.
- A budget alert from the start.

## 8. Likely questions

**Why remote state?** So the state is not lost with my laptop, can be shared, and is
locked so two changes cannot run at once.

**Why public subnets?** To avoid the NAT gateway cost. In production I would use
private subnets.

**Why scan images?** To stop known vulnerabilities before they are deployed.

**What is an SBOM?** A list of every package inside an image.

**Has failover been tested?** Yes, on 23 December. We stopped a service on AWS, the site moved
to Azure, and it went back to AWS after the repair. On 29 December we did the same with Google
Cloud, while Azure was off.

**What is next?** Backups with a restore test, then monitoring.
