# Multi-Cloud Kubernetes Platform with Terraform — Project Plan

> **CloudCart** — a small online store built as real microservices — running on **AWS EKS, Azure AKS and Google GKE**, built entirely with Terraform.
> If one cloud fails, users are automatically sent to another. Data is backed up into all three clouds.
> Everything is monitored, alerts go to Slack, and cost is controlled from day one.

**Duration:** 15 working days (plus some free preparation before Day 1)
**Budget target:** about **$25–40 total** for the project, mostly covered by free credits
**Uses:** college submission (viva + demo), learning, and a portfolio project for job interviews

---

## 1. What makes this "industry standard" (and why an interviewer cares)

A hiring manager does not want "I created a VM with Terraform". They want to see that you think like an engineer on a real team. This project shows that by doing these things the way companies do them:

| Area | What we do | What it proves in an interview |
|---|---|---|
| Infrastructure as Code | Terraform **modules**, remote state with locking, pinned versions, separate state per cloud | You can work in a shared codebase safely |
| Application | 4 microservices + message queue + cache, OpenAPI docs, DB migrations, tests, tracing | You understand what you are deploying, not just the pipes |
| Containers | Multi-stage Dockerfile, non-root user, image scanned for vulnerabilities | You know container basics *and* security |
| Kubernetes | Helm chart, health probes, resource limits, autoscaling, self-healing | You can run real workloads, not just `kubectl run` |
| CI/CD | GitHub Actions: lint → test → scan → plan → **approval** → apply | You understand safe change management |
| Security | No passwords in code, Vault for secrets, **OIDC** (no long-lived cloud keys in CI), least-privilege IAM | You won't leak credentials |
| Reliability | DNS failover with health checks, measured **RTO / RPO**, a written runbook, a "game day" test | You understand availability, not just deployment |
| Observability | Prometheus metrics, Grafana dashboards, Slack alerts | You can tell when something breaks |
| Cost (FinOps) | Budgets as code, cost estimate on every pull request, auto-destroy at night, tagging | You respect company money |
| Documentation | README, architecture diagram, **ADRs** (decision records), runbooks | You can explain and hand over your work |

---

## 2. Architecture

```mermaid
flowchart TB
    user([Users]) --> dns["Route 53 DNS<br/>app.yourdomain.com<br/>health-checked failover"]

    dns -- "1st: primary" --> eksLB
    dns -- "2nd: if AWS is down" --> aksLB
    dns -- "3rd: if Azure is down too" --> gkeLB

    subgraph AWS["AWS"]
        eksLB[Load Balancer] --> eks["EKS cluster<br/>CloudCart services + Postgres (primary DB)"]
        s3[(S3 backups)]
    end
    subgraph AZ["Azure"]
        aksLB[Load Balancer] --> aks["AKS cluster<br/>CloudCart services + standby DB"]
        blob[(Blob backups)]
    end
    subgraph GCP["Google Cloud"]
        gkeLB[Load Balancer] --> gke["GKE cluster<br/>CloudCart services + standby DB"]
        gcs[(GCS backups)]
    end

    eks -- "backup every 15 min" --> s3 & blob & gcs
    blob -. "restore on failover" .-> aks
    gcs -. "restore on failover" .-> gke

    eks & aks & gke -- metrics --> graf["Grafana Cloud (free)<br/>dashboards + alerts"] --> slack[Slack]

    dev([You]) --> gh["GitHub<br/>code + Actions CI/CD"]
    gh -- "Terraform (OIDC, no stored keys)" --> AWS & AZ & GCP
    gh -- "Docker image" --> ghcr[(GitHub Container Registry)]
```

### How it works, in simple words

1. **The app** is **CloudCart**, a small online store made of 4 microservices, a message queue, a cache and a Postgres database (details in section 2A). The site footer shows *which cloud is serving you*, so failover is visible.
2. **Terraform** creates the network, the Kubernetes cluster, storage buckets and budgets in each cloud.
3. **Helm** installs the same app on all three clusters, with a small settings file for each cloud.
4. **Route 53** checks every 30 seconds whether each cloud is healthy. Normal traffic goes to AWS. If AWS fails, traffic goes to Azure. If Azure fails too, it goes to GCP.
5. **Backups:** every 15 minutes a Kubernetes CronJob dumps the database and copies it to **S3, Azure Blob and GCS** (using `rclone`, one tool that speaks to all three).
6. **Standby:** Azure and GCP regularly restore the latest backup, so they are ready with recent data if they have to take over.
7. **Monitoring:** each cluster sends metrics to Grafana Cloud (free tier). Alerts go to Slack.
8. **CI/CD:** every change goes through a pull request. GitHub Actions checks it, shows the cost impact, and applies it only after your approval.

### Design type: "Active–Passive"
Only one cloud (AWS) serves traffic and holds the main database at a time. The others are warm standbys.
This is the honest, realistic choice: **active–active across clouds needs a database that writes in several clouds at once**, which is very hard and expensive. Being able to explain this trade-off is worth more in an interview than pretending it is all active–active.

### Targets we will measure (and put on the CV)

| Metric | Meaning | Target |
|---|---|---|
| **RTO (web)** | How long until users are served again after a cloud fails | under 3 minutes (automatic) |
| **RPO** | How much data you can lose | at most 15 minutes (backup interval) |
| **RTO (full DR)** | Rebuild the whole primary cloud from code + backups | under 30 minutes |

---

## 2A. The application: CloudCart

A "hello world" page doesn't show you understand real systems. CloudCart is small enough to build in 2 days, but it has the same building blocks as a real company's product: several services, a database, a cache, a message queue, async work, and full observability.

### What it does
Users browse products, add them to a cart and place an order. The order is saved, a "order placed" event goes on a queue, and a background worker processes it (marks it confirmed, would send an email in real life).

### The services

```mermaid
flowchart LR
    browser([Browser]) --> traefik["Traefik<br/>(routing, rate limiting)"]
    traefik -- "/" --> web["web<br/>React frontend"]
    traefik -- "/api/products" --> catalog["catalog-service<br/>FastAPI"]
    traefik -- "/api/orders" --> orders["orders-service<br/>FastAPI"]
    catalog --> redis[(Redis cache)]
    catalog --> pg[(Postgres)]
    orders --> pg
    orders -- "order.created event" --> nats[[NATS JetStream queue]]
    nats --> worker["order-worker<br/>Python"]
    worker --> pg
```

| Component | What it does | Industry pattern it shows |
|---|---|---|
| **web** (React + Vite, served by unprivileged nginx) | Store front: products, cart, checkout, order history | Static frontend separated from APIs |
| **catalog-service** (FastAPI) | List/search products; caches results in Redis | Read-heavy service + caching |
| **orders-service** (FastAPI) | Create and list orders; publishes `order.created` | Write service, **idempotency keys** (no double orders on retry) |
| **order-worker** (Python) | Consumes events, confirms orders | **Async processing** with a queue, retries, dead-letter handling |
| **Postgres** | Data (separate schema per service) | Database per service, migrations with **Alembic** |
| **Redis** | Cache | Cache-aside pattern |
| **NATS JetStream** | Message queue | Event-driven architecture (lighter than Kafka/RabbitMQ — fits small nodes) |

### Engineering practices built into every service
- **12-factor config** — all settings from environment variables / Kubernetes Secrets, nothing hard-coded
- **Health endpoints** — `/healthz` (alive) and `/readyz` (DB and queue reachable) used by Kubernetes and Route 53
- **Prometheus metrics** — request count, errors, latency (`/metrics`), plus business metrics (orders per minute)
- **Structured JSON logs** with a **request ID** passed between services
- **Distributed tracing** with **OpenTelemetry** → Grafana Cloud (free) — you can follow one order across all services
- **OpenAPI docs** generated automatically by FastAPI (`/docs`)
- **Timeouts, retries and graceful shutdown**, so pods can be killed safely during deploys and failover
- **DB migrations as a Kubernetes Job** (Helm hook) before each release
- **Tests** — unit tests per service + an integration test with docker-compose in CI
- **Load testing with k6** — used to show autoscaling and measure performance
- **Semantic versioning** — images tagged with version + git SHA; SBOM generated in CI

### Why build our own instead of using a ready demo (like Google's Online Boutique)?
Ready-made demos are bigger (10+ services → more expensive nodes), and an interviewer will ask "which part did you write?". With CloudCart you can explain every line, and it is sized to run on the cheapest nodes. (Decision recorded as an ADR.)

> **Data during failover (be honest about this in interviews):** the database lives on AWS. When traffic fails over, Azure/GCP serve data from the latest backup (at most 15 minutes old). Orders placed in that gap could be lost — that *is* the RPO. Idempotency keys let clients safely retry orders.

---

## 2B. Database replication — 3 options (decision pending)

The schedule below currently assumes **Option A**. Pick one after reading; the tables show what changes.

### Quick comparison

| | **A. Backup & restore** | **B. Warm standby** (log shipping) | **C. Hot standby** (live streaming) |
|---|---|---|---|
| How it works | `pg_dump` every 15 min → S3, Blob, GCS; standbys restore the latest dump | Primary on EKS ships its change log (WAL) to S3 at least every 60 s; read-only replicas on AKS/GKE replay it continuously | Primary streams every change live to replicas on AKS/GKE over a private network, plus option B as a fallback |
| Tool | Postgres StatefulSet + `rclone` CronJob | **CloudNativePG** replica clusters | CloudNativePG replica clusters + streaming over a private network |
| Data loss (RPO) | up to 15 min | about 1 min | a few seconds |
| Recovery (RTO) | 15–30 min | about 5 min | 2–5 min |
| Network between clouds | not needed | not needed (replicas only read from S3) | needed: **Tailscale** (free) or **site-to-site VPNs** |
| Extra cost | $0 | about $0 (S3 requests, tiny data transfer) | $0 with Tailscale; **+$0.15–0.20/hr** with VPNs (total ≈ $0.50/hr instead of ≈ $0.32/hr) |
| Extra build time | — | about +½ day | about +1–1½ days |
| Complexity | Low | Medium | High |
| Interview value | Basic — shows backups and a tested restore | Strong — log shipping, replica promotion, split-brain handling | Strongest — but you must explain the networking and cost trade-offs well |

All three options **keep the 15-minute `pg_dump` backups to all 3 clouds**. Replication is not a backup: if a table is deleted on the primary, the delete is copied to the replicas too. The dumps protect against that.

### What happens when AWS fails

| Step | A. Backup & restore | B. Warm standby | C. Hot standby |
|---|---|---|---|
| Web traffic | Route 53 moves users to Azure in ~2 min (automatic) | same | same |
| While waiting | Azure serves data from the last restored dump (up to ~30 min old) | Azure serves **read-only** data about 1 min old; checkout shows "temporarily unavailable" | Azure serves **read-only** data seconds old |
| Restoring writes | Run the restore script, then point the app at the new DB | Press a **"promote"** button (GitHub Actions): it shuts down the old AWS primary, then makes Azure's replica the writable primary | same as B |
| Afterwards | Rebuild AWS from code; restore data back to it | Rebuild AWS from code as a **new replica** of Azure (or switch back later) | same as B |

**Why promotion is a button, not automatic (B and C):** if AWS is only cut off from the network rather than really down, automatic promotion could leave two writable databases with different data ("split-brain"). Web traffic fails over automatically, but the database switch is one deliberate step — the same way real companies do it.

### What changes in the plan for each option

| | A | B | C |
|---|---|---|---|
| App | No change | Add a **read-only mode** (app detects the DB is a replica and disables checkout) | Same as B |
| Day 10 | Postgres StatefulSet + backup CronJob | CloudNativePG on all 3 clusters; EKS primary archives WAL to S3; AKS/GKE replica clusters; backup CronJob; read-only mode | Everything in B + private network (Tailscale operator or VPN modules in Terraform) + streaming replication |
| Day 11 | Restore test | Failover → promote → measure RPO/RTO → rebuild AWS as a replica | Same as B, plus measure replication lag |
| Time taken from | — | SHOULD list (the scheduled standby restore is no longer needed) | SHOULD list + some of Day 13 |
| Monitoring | Alert: backup older than 30 min | + replication lag panel, alert if lag > 2 min | + streaming lag, alert if lag > 30 s |
| Targets to report | RPO 15 min, RTO 15–30 min | RPO ~1 min, RTO ~5 min | RPO seconds, RTO 2–5 min |

### Suggested path (if you want one)
Build **B** during the 15 days. Add **C** with Tailscale after submission if you have time. That gives a reliable demo on schedule and a stronger story for interviews. This is a suggestion only — the choice is yours.

---

## 3. Tools and why each one

| Tool | Used for | Why this one |
|---|---|---|
| **Terraform** (≥ 1.10) | All infrastructure | Required by the brief, industry leader. 1.10+ can lock state in S3 without DynamoDB |
| **EKS / AKS / GKE** | Kubernetes in each cloud | Managed Kubernetes — what companies actually use |
| **FastAPI** (Python) + **React** | The CloudCart services and frontend | Popular, fast to build, auto-generated API docs |
| **NATS JetStream**, **Redis** | Message queue, cache | Lightweight versions of what companies run (Kafka/SQS, ElastiCache) |
| **OpenTelemetry** | Tracing across services | The vendor-neutral industry standard |
| **k6** | Load testing | Show autoscaling with real traffic |
| **Docker** | Package the services | Same images run on all 3 clouds |
| **kind** | Kubernetes on your laptop | Free practice before spending money |
| **Helm** | Install the app on clusters | Standard Kubernetes package manager |
| **Traefik** (Gateway API) | Traffic entry inside each cluster | Lightweight; uses the modern Gateway API. (ingress-nginx is being retired, so we avoid it) |
| **Route 53** | DNS failover between clouds | Health-checked failover routing; costs a few cents |
| **Postgres** (official image) | Database | Free, runs in the cluster, cheap compared to RDS/Cloud SQL |
| **rclone** | Copy backups to S3, Blob and GCS | One tool for all three clouds |
| **Vault** | Secrets (DB password, Slack webhook, tokens) | Required by the brief |
| **Prometheus** (agent mode) + **Grafana Cloud** free tier | Metrics, dashboards, alerts | Same Prometheus/Grafana skills, but no expensive servers to run |
| **Slack** | Alerts | Free |
| **GitHub Actions** + **GHCR** | CI/CD and image registry | Free for public repos |
| **tflint, Trivy, Checkov** | Lint and security scanning | Catch mistakes and security issues before they deploy |
| **Infracost** | Cost estimate on every pull request | Shows cost awareness |
| **OpenCost** | Cost per app/pod inside Kubernetes | Free FinOps tool |

---

## 4. Cost plan

> These prices are **estimates** based on public pricing. Check each cloud's pricing page before you start — prices change.

### 4.1 Hourly cost when everything is running

| Item | AWS (EKS) | Azure (AKS) | GCP (GKE) |
|---|---|---|---|
| Cluster control plane | $0.10/hr (no free tier) | Free (Free tier) | Free for 1 zonal cluster (monthly credit covers it) |
| Worker nodes | 2 × `t3.medium` **Spot** ≈ $0.03/hr | 1 × `B2s` system + 1 × `B2s` **Spot** user pool ≈ $0.05/hr | 2 × `e2-medium` **Spot** ≈ $0.02/hr |
| Load balancer | ≈ $0.025/hr | ≈ $0.025/hr | ≈ $0.025/hr |
| Public IPs, disks | ≈ $0.01/hr | ≈ $0.01/hr | ≈ $0.01/hr |
| **Subtotal** | **≈ $0.17/hr** | **≈ $0.09/hr** | **≈ $0.06/hr** |

**All three together ≈ $0.32 per hour.** CloudCart needs about 2–2.5 GB of memory per cluster (services, Postgres, Redis, NATS, Traefik, monitoring agent), which is why each cluster has 2 small nodes. Standby clusters (Azure, GCP) run 1 replica of each service; the primary (AWS) runs 2.

Small fixed costs: Route 53 hosted zone $0.50/month, health checks ≈ $2/month, a cheap domain ≈ $2–12/year, backups in buckets = a few cents.
Free: Grafana Cloud, Slack, GitHub, GHCR, Vault (on your laptop), kind.

### 4.2 Project total

| Scenario | Estimate |
|---|---|
| **Planned:** clusters up ~6 hrs/day on ~10 days, destroyed every night | **≈ $20–40** |
| Mistake: everything left on 24/7 for 15 days | ≈ $110+ |
| Mistake: left on for a full month | ≈ $220+ |
| **After the project** (for interviews): everything destroyed, only state bucket + DNS zone kept | **≈ $1/month** |
| One live demo for an interview (bring up → show → destroy) | **under $1** |

### 4.3 Free credits (new accounts)

| Cloud | Credit | Watch out for |
|---|---|---|
| GCP | $300 for 90 days | Free-trial quotas are small but enough |
| Azure | $200 for **30 days only** | **Sign up for Azure on Day 1, not earlier**, or the credit expires |
| AWS | New accounts get credits (up to about $200) | Some "free plan" accounts limit services — if EKS is blocked, upgrade to the paid plan; credits still apply |

### 4.4 Cost guardrails (these also earn the 10% "Cost Optimization" marks)

1. **Budgets as code** — Terraform creates $10 / $20 / $30 budget alerts in all three clouds on Day 4.
2. **Destroy every night** — a scheduled GitHub Actions job runs `terraform destroy` at 11 pm, in case you forget.
3. **Spot nodes** on EKS and GKE (60–70% cheaper).
4. **No AWS NAT Gateway** (≈ $1+/day). Nodes go in public subnets, locked down with security groups.
5. **One load balancer per cluster** — Traefik handles all routing behind it.
6. **Free tools instead of paid ones** — GHCR not ECR/ACR, Grafana Cloud free not self-hosted Prometheus servers, Postgres in the cluster not RDS/Cloud SQL.
7. **Tags on everything** — `project`, `owner`, `env`, `managed-by=terraform`, so every cost can be traced.
8. **Infracost** comments the cost change on every pull request.
9. **Clean destroy order** — delete Kubernetes `LoadBalancer` services and volumes *before* `terraform destroy`. Otherwise the clouds keep orphaned load balancers and disks that Terraform doesn't know about and that keep billing (a classic real-world mistake — good to mention in interviews).
10. **Check after destroy** — look in each console for leftover load balancers, disks and IPs.

---

## 5. Repository structure

```
multicloud-k8s-platform/
├── services/
│   ├── web/                  # React frontend + Dockerfile
│   ├── catalog-service/      # FastAPI + tests + Dockerfile
│   ├── orders-service/       # FastAPI + Alembic migrations + tests + Dockerfile
│   └── order-worker/         # queue consumer + tests + Dockerfile
├── docker-compose.yml        # run the whole app locally
├── loadtest/                 # k6 scripts
├── charts/cloudcart/         # umbrella Helm chart (values-aws.yaml, values-azure.yaml, values-gcp.yaml)
├── infra/
│   ├── modules/
│   │   ├── aws-eks/          # VPC + EKS
│   │   ├── azure-aks/        # VNet + AKS
│   │   ├── gcp-gke/          # VPC + GKE
│   │   ├── backup-storage/   # S3 / Blob / GCS buckets with lifecycle rules
│   │   ├── dns-failover/     # Route 53 health checks + failover records
│   │   └── budgets/          # budgets in all 3 clouds
│   └── live/
│       ├── bootstrap/        # state bucket (run once)
│       ├── aws/              # each cloud has its OWN state file
│       ├── azure/            #   → smaller "blast radius" if something goes wrong
│       ├── gcp/
│       └── global/           # DNS + budgets
├── k8s/platform/             # Traefik, Prometheus agent, OpenCost, backup CronJob
├── scripts/                  # up.sh, down.sh, failover-test.sh, dr-restore.sh
├── .github/workflows/        # app-ci, infra-plan, infra-apply, nightly-destroy
├── docs/
│   ├── architecture.md
│   ├── adr/                  # decision records (why Route 53, why active–passive, ...)
│   ├── runbooks/             # failover.md, disaster-recovery.md, destroy.md
│   ├── cost.md               # real spend + savings
│   └── troubleshooting.md
├── .pre-commit-config.yaml   # fmt, tflint, trivy before every commit
└── README.md                 # pitch, diagram, demo GIF, how to run
```

---

## 6. Priorities (so the 15 days are safe)

- **MUST** (needed to pass and to demo): 3 clusters with Terraform, app on all 3, DNS failover, backups to 3 clouds + restore test, Grafana dashboards + Slack alerts, budgets, CI/CD, docs.
- **SHOULD** (do if on time): HTTPS with cert-manager, warm-standby automatic restore, Infracost + OpenCost, OIDC in CI, nightly auto-destroy, External Secrets.
- **COULD** (after submission, before interviews): second DNS provider (Azure DNS + Traffic Manager alongside Route 53, ~$2–3/month), Argo CD (GitOps), CloudNativePG with point-in-time recovery, keyless cross-cloud auth (workload identity federation), image signing with cosign, blog post.

If you fall behind, drop SHOULD items first. **Never drop failover or DR** — they are the heart of the project.

---

## 7. Preparation before Day 1 (free, at your own pace)

You said you are not starting yet — use that time to learn the basics for free, so the paid days go fast.

- [ ] **FastAPI:** official tutorial (a CRUD API with Postgres); basics of React if you've never used it
- [ ] **Docker:** build an image, run it, write a multi-stage Dockerfile, docker-compose with Postgres
- [ ] **Kubernetes on kind:** Pod, Deployment, Service, ConfigMap, Secret, probes, `kubectl logs/describe`
- [ ] **Helm:** create a chart, install it, override values
- [ ] **Terraform:** HashiCorp's official "Get Started" tutorials (do them with the Docker provider — free)
- [ ] **Git/GitHub:** branches, pull requests, a simple GitHub Actions workflow
- [ ] Buy a cheap domain (or plan which one)
- [ ] Create AWS and GCP accounts; **wait on Azure** until Day 1 (30-day credit)
- [ ] Turn on **MFA** on every cloud account. Never use the root account for daily work.

---

## 8. The 15-day schedule

Each day lists **what you build**, **what you learn**, and **done when** (a clear check).

### Phase 1 — Foundations and the app (Days 1–4)

**Day 1 — Accounts, safety, repo**
- Build: Azure account; admin users (not root) in all clouds; manual budget alerts as a safety net; GitHub repo with branch protection, pre-commit hooks, README skeleton; ADR-001 "Why active–passive multi-cloud".
- Learn: IAM basics in 3 clouds, why root accounts are dangerous.
- Done when: CLIs logged in to all 3 clouds, repo protected, budget emails working.

**Day 2 — CloudCart backend**
- Build: `catalog-service` and `orders-service` (FastAPI) with Postgres + Alembic migrations, Redis caching, idempotency keys; `/healthz`, `/readyz`, `/metrics`; JSON logs; pytest tests; docker-compose for the whole stack.
- Learn: microservice boundaries, database migrations, caching, 12-factor config.
- Done when: `docker compose up` gives working product and order APIs with tests passing.

**Day 3 — Frontend, queue, worker, app CI**
- Build: React `web` frontend; NATS JetStream + `order-worker` (with retries); OpenTelemetry tracing; multi-stage non-root Dockerfiles; GitHub Actions: test each service → integration test with docker-compose → Trivy scan + SBOM → push images to GHCR (version + git SHA).
- Learn: event-driven design, async processing, image security, CI for many services.
- Done when: you can place an order in the browser locally, and a push to `main` produces 4 scanned images in GHCR.

**Day 4 — Helm, Vault, Terraform bootstrap**
- Build: umbrella Helm chart for CloudCart (probes, requests/limits, HPA, PodDisruptionBudgets, non-root, migration Job as a Helm hook); test everything on kind; Vault in Docker holding secrets; Terraform `bootstrap` (state bucket with versioning + encryption + locking); `budgets` module for all 3 clouds; tagging standard.
- Learn: Helm templating, Terraform state and locking, secrets management.
- Done when: CloudCart runs on kind via Helm; `terraform apply` creates the state bucket and 3 budgets.

### Phase 2 — Three clusters (Days 5–7)

**Day 5 — GKE and AKS**
- Build: `gcp-gke` and `azure-aks` modules (network + cluster + Spot/small nodes); deploy CloudCart with Helm; destroy.
- Learn: VPC/VNet basics, managed Kubernetes differences.
- Done when: CloudCart opens on GKE and AKS, footer shows the right cloud.

**Day 6 — EKS**
- Build: `aws-eks` module using the official `terraform-aws-modules/eks` module; public subnets, no NAT, Spot nodes; deploy CloudCart; destroy.
- Learn: AWS VPC, IAM roles for EKS, why EKS is the most complex of the three.
- Done when: CloudCart opens on EKS and an order goes through end to end.

**Day 7 — One command + infra pipeline**
- Build: `scripts/up.sh` / `down.sh` (correct destroy order!); `backup-storage` module; GitHub Actions infra pipeline: `fmt` → `validate` → `tflint` → Trivy/Checkov → `plan` posted as a PR comment → Infracost comment → `apply` after manual approval; **OIDC** login to all 3 clouds (no keys stored in GitHub).
- Learn: plan/apply workflow, OIDC, policy scanning.
- Done when: a pull request shows plan + cost, and merging deploys after approval.

### Phase 3 — Traffic and failover (Days 8–9)

**Day 8 — Load balancing and DNS failover**
- Build: Traefik in each cluster (one LB each; path routing `/` → web, `/api/*` → services; rate limiting); Route 53 hosted zone; health checks on `/readyz` of all 3; failover chain AWS → Azure → GCP (Route 53 failover allows only primary/secondary, so the secondary points to a second failover record — a "routing tree"); TTL 60s. **DNS resilience (decided: accept and reduce the risk):** domain auto-renew + registrar lock, Slack alerts on Route 53 health-check status changes, and **ADR "DNS is a single provider (Route 53)"** explaining the accepted risk, why it's acceptable (100% SLA, failover runs on Route 53's lookup side, not its change side) and the upgrade path (second DNS provider). SHOULD: HTTPS with cert-manager + Let's Encrypt (DNS-01).
- Learn: L4 vs L7 load balancing, DNS TTL, health checks, Gateway API.
- Done when: `shop.yourdomain.com` loads from AWS.

**Day 9 — Failover game day + self-healing**
- Build: `failover-test.sh` (break AWS, measure seconds until Azure answers); then fail Azure too → GCP; delete pods and watch Kubernetes restart them; **k6 load test** to trigger HPA autoscaling; write `runbooks/failover.md`.
- Learn: how to *test* reliability, not just hope.
- Done when: **screen recording** of failover with the measured RTO, and a graph of autoscaling under load.

### Phase 4 — Disaster recovery (Days 10–11)

> Written for **Option A**. If you choose B or C, see the "What changes" table in section 2B.

**Day 10 — Database in the cloud + backups to all 3 clouds**
- Build: Postgres StatefulSet with a persistent volume on EKS (password from Vault); CronJob every 15 min: `pg_dump` → compress → `rclone` to S3, Blob and GCS; bucket lifecycle rules (delete after 7 days) and versioning in Terraform. SHOULD: warm-standby job on AKS/GKE that restores the newest backup every 30 min.
- Learn: StatefulSets, persistent volumes, backup strategy, cross-cloud access with least privilege.
- Done when: data survives deleting the Postgres pod, and new backups appear in all three buckets.

**Day 11 — DR game day**
- Build: destroy the whole AWS side; restore the DB on Azure from Blob; check row counts/checksums match; measure RPO and RTO; write `runbooks/disaster-recovery.md`; rebuild AWS from code.
- Learn: the difference between backups and a *tested* recovery.
- Done when: data restored in another cloud, numbers written down.

### Phase 5 — Monitoring, alerts, cost (Days 12–13)

**Day 12 — Monitoring and alerts**
- Build: Prometheus (agent mode) in each cluster → Grafana Cloud; traces from OpenTelemetry → Grafana Cloud; dashboards: multi-cloud overview (up/down per cloud, which cloud is serving), per-service "RED" metrics (rate, errors, duration), **business metrics** (orders per minute, queue backlog), node CPU/memory, pod restarts, **age of last backup**; alerts to Slack: site down, high error rate, crash-looping pods, queue backlog growing, backup older than 30 min, CPU > 80%.
- Learn: PromQL basics, tracing, good vs noisy alerts.
- Done when: stopping a cloud sends a Slack alert within ~2 minutes.

**Day 13 — Cost management**
- Build: OpenCost in clusters + Grafana cost panel; budget alerts into Slack; nightly auto-destroy workflow; `docs/cost.md` with **real spend** from billing pages and savings (Spot vs on-demand, no NAT, etc.). SHOULD: small Python "cost exporter" that pulls daily spend from the 3 billing APIs into Grafana.
- Learn: FinOps basics — show, then reduce, then guard cost.
- Done when: Grafana shows cost per cloud; the nightly destroy has run once.

### Phase 6 — Finish and ship (Days 14–15)

**Day 14 — Full end-to-end test + demo video**
- Build: from zero, deploy everything through the pipeline only; run failover test, DR test, alert test; fix scan findings; **record a 5–7 minute demo video** (your most important interview asset — clusters won't be running during interviews).
- Done when: everything works from a clean start, video saved.

**Day 15 — Documentation and presentation**
- Build: README (pitch, diagram, demo GIF, quick start), `architecture.md`, ADRs, runbooks, troubleshooting, lessons learned; slides; destroy and confirm **$0 running** in all 3 consoles.
- Done when: a stranger could clone the repo and run it from the README.

---

## 9. Demo script (viva and interviews, about 7 minutes)

1. **The problem** (30 s): one cloud is a single point of failure.
2. **Architecture diagram** (1 min): walk through the picture above.
3. **Code tour** (1 min): modules, separate states, pipeline, PR with plan + cost comment.
4. **Live or video** (3 min): the site served from AWS → break AWS → Slack alert → site served from Azure, with the timer showing RTO → Grafana shows the switch.
5. **DR** (1 min): backups in 3 buckets, restore proof, RPO/RTO numbers.
6. **Cost** (30 s): total spend, guardrails, nightly destroy.
7. **What I'd do at a bigger company** (30 s): see section 10.

---

## 10. Interview preparation

### 60-second pitch
"I built a multi-cloud platform where CloudCart, a microservices store I wrote (FastAPI services, React, Postgres, Redis, NATS queue), runs on EKS, AKS and GKE, all provisioned with Terraform modules through a GitHub Actions pipeline with OIDC and approval gates. Route 53 health checks fail traffic over between clouds in under X minutes, and the database is backed up every 15 minutes to all three clouds — I tested a full regional loss and restored in Y minutes. Everything is monitored in Grafana with Slack alerts, and with Spot nodes, budgets-as-code and nightly auto-destroy the whole project cost about $Z."

### CV bullet points (fill in your real numbers)
- Built CloudCart, an event-driven microservices app (4 services, Postgres, Redis, NATS) with OpenTelemetry tracing, Prometheus metrics and automated tests, packaged with Helm.
- Provisioned EKS, AKS and GKE with reusable Terraform modules and per-cloud remote state; deployed via GitHub Actions with OIDC, policy scanning and manual approval gates.
- Implemented cross-cloud DNS failover (Route 53 health checks) achieving **< X min RTO**, validated through scripted failover tests.
- Designed cross-cloud backups (S3/Blob/GCS) with **≤ 15 min RPO** and a tested DR runbook restoring service in **Y min**.
- Built Prometheus/Grafana observability with Slack alerting; reduced project cost by **~N%** using Spot nodes, NAT-less networking and automated teardown.

### Questions you will be asked — make sure you can answer
- Why multi-cloud at all? (Resilience, avoiding lock-in, regulation — and the honest downsides: complexity, cost, data transfer fees.)
- Why active–passive and not active–active? (The database.)
- How does Terraform state work? What happens if two people apply at once? (Locking.)
- Why separate state files per cloud? (Blast radius, speed.)
- How do you handle secrets? Why OIDC instead of access keys?
- What are the limits of DNS failover? (TTL, clients that cache DNS.)
- "You're multi-cloud, but DNS is only on AWS — isn't that a single point of failure?" (Yes, accepted on purpose: 100% SLA, failover uses Route 53's lookup side not its change side — "static stability" — documented in an ADR; next step is a second DNS provider.)
- What is RTO vs RPO? What were yours and how did you measure them?
- How would you handle configuration drift? (`terraform plan` on a schedule.)
- What would you change for a real company? → Managed DBs with cross-region replicas, Terragrunt or Atlantis/Spacelift for Terraform at scale, Argo CD for GitOps, Thanos/Mimir for long-term metrics, a service mesh, private networking/VPN between clouds.
- What went wrong while building it? (Keep a **"lessons learned" log every day** — real stories are what interviewers remember.)

### Make it visible
- Public GitHub repo with a strong README and a demo GIF at the top.
- Demo video on YouTube (unlisted) or LinkedIn.
- A short write-up on LinkedIn / Medium / dev.to: "What I learned running one app on three clouds for under $40".

---

## 11. How this matches the brief and the grading

| Brief goal / deliverable | Where it's covered |
|---|---|
| Multi-cloud deployment on AWS, Azure, GCP with Terraform | Phase 2 |
| Modular, scalable automation | Terraform modules, Helm, CI/CD (Days 4–7) |
| Load balancing + failover | Phase 3 |
| Disaster recovery + data replication | Phase 4 |
| Monitoring, alerts, cost | Phase 5 |
| Vault for credentials | Day 4, Day 10 |
| GitHub CI/CD | Days 3 and 7 |
| Industry-standard application | CloudCart microservices (Days 2–3) |
| Documentation | Day 15 + ADRs and runbooks written along the way |

| Grading | Weight | How we score high |
|---|---|---|
| Implementation | 75% | Everything works from one pipeline; live failover + DR demo |
| Documentation | 15% | README, diagram, ADRs, runbooks, troubleshooting |
| Cost Optimization | 10% | Guardrails list, real spend vs estimate, Infracost, nightly destroy |

---

## 12. Risks and how we handle them

| Risk | What we do |
|---|---|
| Surprise cloud bill | Budgets on Day 1, nightly auto-destroy, check consoles after destroy |
| Azure credit expires (30 days) | Sign up for Azure on Day 1 |
| Account approval or quota delays | Create AWS/GCP accounts during prep; request quota early |
| EKS takes ~15 min to create | Start it first thing; work on other parts while it builds |
| Kubernetes is new to you | Prep on kind before Day 1 — the most important learning step |
| Falling behind schedule | Drop SHOULD items, never failover/DR. If the app runs late, ship the backend + worker first and keep the frontend very plain |
| Orphaned load balancers/disks after destroy | Destroy script deletes K8s services and volumes first |
| Secrets leaked to GitHub | Vault, pre-commit secret scanning, `.gitignore` for `*.tfvars` and kubeconfigs |
| Demo fails live | Pre-recorded video as backup |
| Route 53 (DNS) fails — single provider | Accepted risk (ADR): 100% SLA, failover needs no DNS changes during an outage; auto-renew + registrar lock on the domain; health-check alerts. Upgrade path: second DNS provider |
