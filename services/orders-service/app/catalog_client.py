# -----------------------------------------------------------------------------
# File:    services/orders-service/app/catalog_client.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Calls catalog-service for current prices, with timeouts and retries."""

import asyncio
import logging

import httpx

from app.observability import request_id_var

log = logging.getLogger("catalog-client")


class CatalogUnavailable(Exception):
    pass


class CatalogClient:
    def __init__(self, base_url: str, attempts: int = 3):
        self.attempts = attempts
        self.http = httpx.AsyncClient(base_url=base_url, timeout=httpx.Timeout(2.0))

    async def lookup(self, product_ids: list[int]) -> list[dict]:
        for attempt in range(1, self.attempts + 1):
            try:
                response = await self.http.get(
                    "/api/products/lookup",
                    params=[("ids", pid) for pid in product_ids],
                    headers={"X-Request-ID": request_id_var.get()},
                )
                if response.status_code < 500:
                    response.raise_for_status()
                    return response.json()
                error = f"HTTP {response.status_code}"
            except httpx.TransportError as exc:
                error = repr(exc)
            log.warning("catalog call failed", extra={"fields": {"attempt": attempt, "error": error}})
            if attempt < self.attempts:
                await asyncio.sleep(0.2 * 2 ** (attempt - 1))  # 0.2s, 0.4s
        raise CatalogUnavailable("catalog-service did not answer")

    async def close(self) -> None:
        await self.http.aclose()
