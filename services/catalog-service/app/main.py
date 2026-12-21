# -----------------------------------------------------------------------------
# File:    services/catalog-service/app/main.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Query, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from sqlalchemy import or_, select, text

from app.cache import Cache, list_key, product_key
from app.config import settings
from app.db import SessionLocal, engine
from app.models import Product
from app.observability import RequestContextMiddleware, setup_logging, setup_tracing
from app.schemas import ProductOut

setup_logging(settings.service_name, settings.log_level)
log = logging.getLogger("catalog")
cache = Cache(settings.redis_url, settings.cache_ttl_seconds)


@asynccontextmanager
async def lifespan(_: FastAPI):
    log.info("starting", extra={"fields": {"version": settings.app_version}})
    yield
    # Graceful shutdown: close pools so Kubernetes can stop the pod cleanly.
    await cache.close()
    await engine.dispose()
    log.info("stopped")


app = FastAPI(
    title="CloudCart catalog-service",
    version=settings.app_version,
    lifespan=lifespan,
    docs_url="/api/products/docs",
    openapi_url="/api/products/openapi.json",
    redoc_url=None,
)
app.add_middleware(RequestContextMiddleware)
setup_tracing(app, settings.service_name, settings.otel_exporter_otlp_endpoint, engine)


@app.get("/healthz", include_in_schema=False)
async def healthz():
    return {"status": "ok"}


@app.get("/readyz", include_in_schema=False)
async def readyz():
    # The database is required; the cache is optional (we fall back to Postgres without it).
    try:
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
    except Exception as exc:
        log.warning("not ready", extra={"fields": {"error": str(exc)}})
        return JSONResponse({"status": "not ready", "database": "down"}, status_code=503)
    return {"status": "ready", "database": "ok", "cache": "ok" if await cache.ping() else "down"}


@app.get("/metrics", include_in_schema=False)
async def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/api/products", response_model=list[ProductOut])
async def list_products(
    response: Response,
    q: str | None = Query(None, max_length=50, description="Search in name and description"),
    category: str | None = Query(None, max_length=40),
):
    key = list_key(q, category)
    cached = await cache.get_json(key)
    if cached is not None:
        response.headers["X-Cache"] = "HIT"
        return cached

    stmt = select(Product).where(Product.active).order_by(Product.id)
    if category:
        stmt = stmt.where(Product.category == category.strip().lower())
    if q and q.strip():
        term = q.strip()
        stmt = stmt.where(
            or_(Product.name.icontains(term, autoescape=True),
                Product.description.icontains(term, autoescape=True))
        )
    async with SessionLocal() as session:
        rows = (await session.scalars(stmt)).all()

    data = [ProductOut.model_validate(row).model_dump() for row in rows]
    await cache.set_json(key, data)
    response.headers["X-Cache"] = "MISS"
    return data


@app.get("/api/products/categories", response_model=list[str])
async def list_categories():
    async with SessionLocal() as session:
        rows = await session.scalars(
            select(Product.category).where(Product.active).distinct().order_by(Product.category)
        )
        return list(rows)


@app.get("/api/products/lookup", response_model=list[ProductOut])
async def lookup_products(ids: list[int] = Query(..., max_length=50)):
    """Used by orders-service to get current prices. Never cached: prices must be fresh at checkout."""
    async with SessionLocal() as session:
        rows = await session.scalars(select(Product).where(Product.id.in_(ids), Product.active))
        return [ProductOut.model_validate(row) for row in rows]


@app.get("/api/products/{product_id}", response_model=ProductOut)
async def get_product(product_id: int, response: Response):
    key = product_key(product_id)
    cached = await cache.get_json(key)
    if cached is not None:
        response.headers["X-Cache"] = "HIT"
        return cached

    async with SessionLocal() as session:
        product = await session.get(Product, product_id)
    if product is None or not product.active:
        raise HTTPException(status_code=404, detail="Product not found")
    data = ProductOut.model_validate(product).model_dump()
    await cache.set_json(key, data)
    response.headers["X-Cache"] = "MISS"
    return data
