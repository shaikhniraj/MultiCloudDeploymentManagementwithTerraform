# -----------------------------------------------------------------------------
# File:    services/catalog-service/app/cache.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Cache-aside helper. If Redis is down the service keeps working and simply reads from Postgres."""

import json
import logging
from typing import Any

import redis.asyncio as redis
from prometheus_client import Counter
from redis.exceptions import RedisError

CACHE_REQUESTS = Counter("cache_requests_total", "Cache lookups", ["result"])
log = logging.getLogger("cache")

KEY_PREFIX = "catalog:v1"


def list_key(q: str | None, category: str | None) -> str:
    """Same search, same key: 'Mug ' and 'mug' share one cache entry."""
    q_part = (q or "").strip().lower()
    cat_part = (category or "").strip().lower()
    return f"{KEY_PREFIX}:list:{cat_part}:{q_part}"


def product_key(product_id: int) -> str:
    return f"{KEY_PREFIX}:product:{product_id}"


class Cache:
    def __init__(self, url: str, ttl_seconds: int):
        self.ttl = ttl_seconds
        self.client = redis.from_url(
            url, decode_responses=True, socket_timeout=0.5, socket_connect_timeout=0.5
        )

    async def get_json(self, key: str) -> Any | None:
        try:
            raw = await self.client.get(key)
        except RedisError as exc:
            CACHE_REQUESTS.labels("error").inc()
            log.warning("cache read failed", extra={"fields": {"error": str(exc)}})
            return None
        CACHE_REQUESTS.labels("hit" if raw is not None else "miss").inc()
        return json.loads(raw) if raw is not None else None

    async def set_json(self, key: str, value: Any) -> None:
        try:
            await self.client.set(key, json.dumps(value), ex=self.ttl)
        except RedisError as exc:
            log.warning("cache write failed", extra={"fields": {"error": str(exc)}})

    async def ping(self) -> bool:
        try:
            return bool(await self.client.ping())
        except RedisError:
            return False

    async def close(self) -> None:
        await self.client.aclose()
