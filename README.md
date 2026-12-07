# CloudCart: multi-cloud Kubernetes platform

CloudCart is a small online store built as real microservices. The plan is to run it on AWS EKS, Azure AKS and Google GKE with Terraform; see [PROJECT_PLAN.md](PROJECT_PLAN.md).
This README covers **step 1: running the whole app on your laptop with Docker**.

```
Browser ──► Traefik :8080 ─┬─ /              ► web (React, nginx non-root)
                           ├─ /api/products  ► catalog-service (FastAPI) ──► Postgres (schema catalog) + Redis cache
                           └─ /api/orders    ► orders-service  (FastAPI) ──► Postgres (schema orders)
                                                     │  outbox table → NATS JetStream "orders.created"
                                                     ▼
                                               order-worker ──► confirms the order (retries, dead-letter queue)
All Python services ──► OpenTelemetry traces ──► Jaeger :16686
```

## Run it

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

## Things to try (and show in interviews)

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

## Run the unit tests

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
local/               Traefik routes and Postgres init script for docker-compose
scripts/smoke_test.py  end-to-end test (works against local or any cloud URL)
docker-compose.yml
```
