# -----------------------------------------------------------------------------
# File:    services/orders-service/app/db.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
import time

from sqlalchemy import text
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.config import settings

engine = create_async_engine(
    settings.database_url,
    pool_size=5,
    max_overflow=5,
    pool_pre_ping=True,
    # Fail fast instead of hanging when the database is unreachable or a query is stuck.
    connect_args={"connect_timeout": 5, "options": "-c statement_timeout=5000"},
)
SessionLocal = async_sessionmaker(engine, expire_on_commit=False)


class ReadOnlyGuard:
    """Checkout is disabled when the database is a read-only replica (standby cloud) or when forced by config.

    The answer is cached for a few seconds so we don't ask Postgres on every request.
    """

    def __init__(self, forced: bool, ttl_seconds: float = 5.0):
        self.forced = forced
        self.ttl = ttl_seconds
        self._value = False
        self._checked_at = float("-inf")

    async def is_read_only(self) -> bool:
        if self.forced:
            return True
        if time.monotonic() - self._checked_at > self.ttl:
            async with engine.connect() as conn:
                self._value = bool(await conn.scalar(text("SELECT pg_is_in_recovery()")))
            self._checked_at = time.monotonic()
        return self._value


read_only_guard = ReadOnlyGuard(settings.read_only)
