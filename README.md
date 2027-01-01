# CloudCart: multi-cloud Kubernetes platform

CloudCart is a small online store built as microservices. It runs on **AWS (EKS), Azure (AKS) and
Google Cloud (GKE)**, all created with Terraform. If AWS fails, customers move to another cloud
automatically.

## How it works on three clouds

```mermaid
flowchart TD
    C[Customer] --> D[app.cloudcarts.shop<br/>Route 53 health checks]
    D -->|normal| A[AWS EKS<br/>takes orders]
    D -.->|AWS is down| Z[Azure AKS<br/>read-only standby]
    D -.->|AWS and Azure are down| G[Google Cloud GKE<br/>read-only standby]
```

- **AWS serves everyone.** Azure and Google Cloud stand by. Customers can browse there, but not order,
  until a person allows it.
- **Route 53 checks each cloud every 30 seconds.** After 3 failures it sends customers to the next one.
- **One Helm chart** installs the same app on every cloud. The website footer shows which cloud answers.
- **Clusters run only when needed.** Scripts create and delete them, to save money.

## Status on 29 December 2026

| Part | Status |
|---|---|
| App, Helm chart, and CI with tests and security scans | Done |
| AWS, Azure and Google Cloud clusters | Built and tested |
| Failover from AWS to Azure, and back | Passed on 23 December |
| Failover from AWS to Google Cloud, and back | Passed on 29 December |
| HTTPS | Built and tested in CI, not yet on a cloud cluster |
| Backups to three clouds, and a restore test | Not finished |
| Grafana dashboards and Slack alerts | Not finished |

Until the backups work, the standbys show their own sample products, not the data from AWS.

## Documents

| Document | What it covers |
|---|---|
| [Failover runbook](docs/runbooks/failover.md) | What to do when AWS is down, and the measured times |
| [Google Cloud runbook](docs/runbooks/gcp.md) | How to run the Google Cloud standby, and its test results |
| [HTTPS runbook](docs/runbooks/https.md) | How to turn on HTTPS |
| [Cost report](docs/cost.md) | What the project costs |
| [Progress](docs/progress.md) | What is done, and how to give the demo |
| Decisions | [Active-passive](docs/adr/0001-active-passive.md), [DNS failover](docs/adr/0002-route53-failover.md), [network and nodes](docs/adr/0003-public-subnets-spot-nodes.md), [database](docs/adr/0004-postgres-in-kubernetes.md) |
| [Team guides](docs/guides/README.md) | How each part was built |
| [Original plan](PROJECT_PLAN.md) | The first design; some details changed later |

## Team

| Area | Owner |
|---|---|
| Helm chart, CI/CD, AWS, DNS failover | `shaikhniraj` |
| Azure | `sachindew077-byte` |
| Google Cloud | `mahidev0` |
| Backups, monitoring | `brainstorm8mueen` |

## Run it on AWS

You need Terraform, the AWS CLI, `kubectl` and Helm, and access to the [Terraform state](docs/state-access.md).
The database passwords go in `secrets.aws.local.yaml`, which Git ignores. The
[AWS guide](docs/guides/niraj.md) explains the setup.

Create the cluster, install the app and update the DNS (about 20 minutes):

```powershell
.\scripts\aws-up.ps1
```

Check the app. This places a test order:

```powershell
python scripts/smoke_test.py http://app.cloudcarts.shop
```

**Always delete the cluster when you stop**, because it costs money every hour:

```powershell
.\scripts\aws-down.ps1
```

The other clouds have their own start and stop scripts: see the [Azure guide](docs/guides/azure.md) and
the [Google Cloud runbook](docs/runbooks/gcp.md).

## Run it on your laptop

This is the easiest way to try CloudCart. It uses Docker and costs nothing.

```
Browser ──► Traefik :8080 ─┬─ /              ► web (React, nginx non-root)
                           ├─ /api/products  ► catalog-service (FastAPI) ──► Postgres (schema catalog) + Redis cache
                           └─ /api/orders    ► orders-service  (FastAPI) ──► Postgres (schema orders)
                                                     │  outbox table → NATS JetStream "orders.created"
                                                     ▼
                                               order-worker ──► confirms the order (retries, dead-letter queue)
All Python services ──► OpenTelemetry traces ──► Jaeger :16686
```

### Start it

You need Docker Desktop (about 2 GB of free memory).

```bash
docker compose up --build -d
```

The first build takes a few minutes. After that:

| What | URL |
|---|---|
| The shop | http://localhost:8080 |
| API docs (catalog) | http://localhost:8080/api/products/docs |
| API docs (orders) | http://localhost:8080/api/orders/docs |
| Traefik dashboard | http://localhost:8081 |
| Traces (Jaeger) | http://localhost:16686 |

Check everything works end to end (11 checks):

```bash
python scripts/smoke_test.py
```

Stop the stack. The `-v` flag also deletes the database:

```bash
docker compose down -v
```

### Things to try

| Try this | What you'll see | Pattern |
|---|---|---|
| Load products twice; look at the `X-Cache` response header | `MISS` then `HIT` | Cache-aside with Redis |
| `docker compose stop redis`, then browse | Shop still works (slower); `/readyz` says `cache: down` | Graceful degradation |
| `docker compose stop order-worker`, place an order, then `docker compose start order-worker` | Order stays PENDING, then turns CONFIRMED | Queue absorbs outages |
| Send the same `POST /api/orders` twice with one `Idempotency-Key` | Same order returned, `Idempotent-Replayed: true` | Idempotency keys |
| `WORKER_FAIL_RATE=1 docker compose up -d order-worker`, place an order | Retries at 1s, 2s, 4s, 8s, then dead-lettered and order FAILED | Retries with backoff + DLQ |
| `READ_ONLY=true docker compose up -d orders-service` | Yellow banner, checkout paused, API returns 503 | Read-only mode used during DR |
| Open Jaeger, service `orders-service` | One trace across orders → catalog → NATS → worker | Distributed tracing |
| `docker compose logs orders-service order-worker` | JSON logs sharing one `request_id` and `trace_id` | Structured logging |

Set chaos options back with `docker compose up -d` (they default to off). You can also copy `.env.example` to `.env` to change them.

### Run the unit tests

Each service's tests run inside its Docker build:

```bash
docker build --target test services/catalog-service
```

```bash
docker build --target test services/orders-service
```

```bash
docker build --target test services/order-worker
```

To work on the UI with hot reload while the backend runs in Docker:

```bash
cd services/web && npm install && npm run dev
```

Then open http://localhost:5173.

## How it's built

- **Database per service.** One Postgres server, but each service has its own login and schema (`local/postgres-init.sh`). Migrations use Alembic and run as one-off jobs before the services start, the same way a Helm hook Job does in Kubernetes.
- **Transactional outbox.** The order and its `order.created` event are saved in one transaction. A relay then publishes the event to NATS. JetStream's duplicate window (via `Nats-Msg-Id`) drops repeats, so events are never lost and never doubled.
- **The server sets prices.** orders-service asks catalog-service for current prices (2-second timeout, 3 retries). The client only sends product IDs and quantities.
- **Operations-ready.** `/healthz` (alive) and `/readyz` (dependencies), Prometheus `/metrics` including business metrics (`orders_created_total`, `outbox_backlog`, `worker_events_total`), graceful shutdown, non-root multi-stage images, and all configuration from environment variables.
- **Money in minor units.** Prices are stored as integer paise (`49900` = ₹499.00), so there are no rounding errors.

## Layout

```
services/
  catalog-service/   FastAPI, Redis cache, Alembic migration with seed data, tests
  orders-service/    FastAPI, idempotency, outbox relay, read-only guard, tests
  order-worker/      NATS JetStream pull consumer, retries, DLQ, tests
  web/               React + Vite + TypeScript, served by nginx-unprivileged
charts/cloudcart/    Helm chart, used on all clouds
infra/live/          Terraform for each cloud, the DNS and the certificate
infra/modules/       reusable Terraform modules
docs/                runbooks, decisions, guides and reports
local/               Traefik routes and Postgres init script for docker-compose
scripts/             start, stop, DNS and HTTPS scripts
scripts/smoke_test.py  end-to-end test (works against local or any cloud URL)
docker-compose.yml
```
