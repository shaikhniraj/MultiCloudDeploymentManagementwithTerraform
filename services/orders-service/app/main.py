# -----------------------------------------------------------------------------
# File:    services/orders-service/app/main.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
import logging
import uuid
from contextlib import asynccontextmanager

from fastapi import FastAPI, Header, HTTPException, Query, Response
from fastapi.responses import JSONResponse
from opentelemetry.propagate import inject
from prometheus_client import CONTENT_TYPE_LATEST, Counter, generate_latest
from sqlalchemy import select, text
from sqlalchemy.exc import IntegrityError

from app.catalog_client import CatalogClient, CatalogUnavailable
from app.config import settings
from app.db import SessionLocal, engine, read_only_guard
from app.events import SUBJECT_CREATED, OutboxRelay
from app.models import Order, OrderItem, OutboxEvent
from app.observability import RequestContextMiddleware, request_id_var, setup_logging, setup_tracing
from app.pricing import PricingError, build_lines, merge_quantities, request_hash
from app.schemas import InfoOut, OrderCreate, OrderOut

setup_logging(settings.service_name, settings.log_level)
log = logging.getLogger("orders")

ORDERS_CREATED = Counter("orders_created_total", "Orders created (business metric)")
ORDER_REVENUE = Counter("orders_revenue_minor_total", "Order value in minor units", ["currency"])
IDEMPOTENT_REPLAYS = Counter("orders_idempotent_replays_total", "Retries answered from an earlier result")

catalog = CatalogClient(settings.catalog_url)
relay = OutboxRelay(settings.nats_url)


@asynccontextmanager
async def lifespan(_: FastAPI):
    log.info("starting", extra={"fields": {"version": settings.app_version, "cloud": settings.cloud_name}})
    relay.start()
    yield
    # Graceful shutdown: finish the relay loop and close connections so no event is half-sent.
    await relay.stop()
    await catalog.close()
    await engine.dispose()
    log.info("stopped")


app = FastAPI(
    title="CloudCart orders-service",
    version=settings.app_version,
    lifespan=lifespan,
    docs_url="/api/orders/docs",
    openapi_url="/api/orders/openapi.json",
    redoc_url=None,
)
app.add_middleware(RequestContextMiddleware)
setup_tracing(app, settings.service_name, settings.otel_exporter_otlp_endpoint, engine)


@app.get("/healthz", include_in_schema=False)
async def healthz():
    return {"status": "ok"}


@app.get("/readyz", include_in_schema=False)
async def readyz():
    checks = {"database": "ok", "queue": "ok" if relay.connected else "down"}
    try:
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
    except Exception:
        checks["database"] = "down"
    ready = all(v == "ok" for v in checks.values())
    return JSONResponse({"status": "ready" if ready else "not ready", **checks}, status_code=200 if ready else 503)


@app.get("/metrics", include_in_schema=False)
async def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/api/info", response_model=InfoOut)
async def info():
    """Which cloud is serving this request, and whether checkout is open. Shown in the site footer."""
    try:
        read_only = await read_only_guard.is_read_only()
    except Exception:
        read_only = True
    return InfoOut(cloud=settings.cloud_name, region=settings.cloud_region,
                   version=settings.app_version, read_only=read_only)


async def _find_by_key(session, key: str) -> Order | None:
    return await session.scalar(select(Order).where(Order.idempotency_key == key))


def _replay(order: Order, body_hash: str, response: Response) -> Order:
    if order.request_hash != body_hash:
        raise HTTPException(409, "This Idempotency-Key was already used for a different order")
    IDEMPOTENT_REPLAYS.inc()
    response.status_code = 200
    response.headers["Idempotent-Replayed"] = "true"
    return order


@app.post("/api/orders", response_model=OrderOut, status_code=201)
async def create_order(
    body: OrderCreate,
    response: Response,
    idempotency_key: str = Header(..., alias="Idempotency-Key", min_length=8, max_length=64),
):
    """Place an order. Sending the same Idempotency-Key again returns the first order instead of a duplicate."""
    try:
        read_only = await read_only_guard.is_read_only()
    except Exception:
        raise HTTPException(503, "Database unavailable")
    if read_only:
        raise HTTPException(503, "Checkout is temporarily unavailable (read-only mode). Please try again soon.")

    body_hash = request_hash(body)
    async with SessionLocal() as session:
        existing = await _find_by_key(session, idempotency_key)
        if existing:
            return _replay(existing, body_hash, response)

        quantities = merge_quantities(body)
        try:
            products = await catalog.lookup(list(quantities))
            lines, currency = build_lines(quantities, products)
        except CatalogUnavailable:
            raise HTTPException(503, "Product catalog is unavailable, please retry")
        except PricingError as exc:
            raise HTTPException(422, str(exc))

        order = Order(
            id=uuid.uuid4(),
            customer_email=body.customer_email.lower(),
            customer_name=body.customer_name.strip(),
            total_minor=sum(line.total_minor for line in lines),
            currency=currency,
            idempotency_key=idempotency_key,
            request_hash=body_hash,
            items=[
                OrderItem(product_id=line.product_id, product_name=line.product_name,
                          unit_price_minor=line.unit_price_minor, quantity=line.quantity,
                          line_total_minor=line.total_minor)
                for line in lines
            ],
        )
        # Trace context + request ID travel with the event, so one order can be followed across services.
        headers = {"X-Request-ID": request_id_var.get()}
        inject(headers)
        session.add(order)
        session.add(OutboxEvent(
            subject=SUBJECT_CREATED,
            payload={"event": "order.created", "order_id": str(order.id),
                     "total_minor": order.total_minor, "currency": currency},
            headers=headers,
        ))
        try:
            await session.commit()
        except IntegrityError:
            # Two identical retries arrived at the same moment; the other one won.
            await session.rollback()
            existing = await _find_by_key(session, idempotency_key)
            if existing is None:
                raise
            return _replay(existing, body_hash, response)
        await session.refresh(order)  # load database-generated values such as created_at

    ORDERS_CREATED.inc()
    ORDER_REVENUE.labels(currency).inc(order.total_minor)
    log.info("order created", extra={"fields": {"order_id": str(order.id), "total_minor": order.total_minor}})
    relay.wake()
    return order


@app.get("/api/orders", response_model=list[OrderOut])
async def list_orders(email: str = Query(..., min_length=3, max_length=254), limit: int = Query(20, ge=1, le=100)):
    async with SessionLocal() as session:
        rows = await session.scalars(
            select(Order).where(Order.customer_email == email.lower())
            .order_by(Order.created_at.desc()).limit(limit)
        )
        return list(rows)


@app.get("/api/orders/{order_id}", response_model=OrderOut)
async def get_order(order_id: uuid.UUID):
    async with SessionLocal() as session:
        order = await session.get(Order, order_id)
    if order is None:
        raise HTTPException(404, "Order not found")
    return order
