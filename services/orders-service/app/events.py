# -----------------------------------------------------------------------------
# File:    services/orders-service/app/events.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Outbox relay: moves saved events from the outbox table to NATS JetStream."""

import asyncio
import json
import logging
from datetime import datetime, timezone

import nats
from nats.js.api import StreamConfig
from nats.js.errors import NotFoundError
from prometheus_client import Counter, Gauge
from sqlalchemy import func, select

from app.db import SessionLocal
from app.models import OutboxEvent

STREAM = "ORDER_EVENTS"
SUBJECT_CREATED = "orders.created"

EVENTS_PUBLISHED = Counter("outbox_events_published_total", "Events published to NATS")
OUTBOX_BACKLOG = Gauge("outbox_backlog", "Events saved but not yet published")
log = logging.getLogger("outbox")


async def ensure_stream(js) -> None:
    """Create the stream once. Duplicate window lets JetStream drop events the relay sends twice."""
    try:
        await js.stream_info(STREAM)
    except NotFoundError:
        await js.add_stream(StreamConfig(
            name=STREAM,
            subjects=["orders.>"],
            duplicate_window=120.0,
            max_age=7 * 24 * 3600.0,
        ))
        log.info("created stream", extra={"fields": {"stream": STREAM}})


class OutboxRelay:
    def __init__(self, nats_url: str, batch_size: int = 50):
        self.nats_url = nats_url
        self.batch_size = batch_size
        self.nc = None
        self.js = None
        self._wake = asyncio.Event()
        self._task: asyncio.Task | None = None

    @property
    def connected(self) -> bool:
        return self.nc is not None and self.nc.is_connected

    def wake(self) -> None:
        """Called after an order is saved so the event goes out at once instead of on the next poll."""
        self._wake.set()

    def start(self) -> None:
        self._task = asyncio.create_task(self._run(), name="outbox-relay")

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
        if self.nc is not None:
            await self.nc.drain()

    async def _connect(self) -> None:
        nc = await nats.connect(
            self.nats_url, name="orders-service", max_reconnect_attempts=-1, reconnect_time_wait=2
        )
        try:
            js = nc.jetstream()
            await ensure_stream(js)
        except Exception:
            await nc.close()
            raise
        self.nc, self.js = nc, js
        log.info("connected to NATS")

    async def _run(self) -> None:
        while True:
            published = 0
            try:
                if self.nc is None:
                    await self._connect()
                published = await self.publish_batch()
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                # NATS or the database is down: keep the events in the outbox and try again later.
                log.warning("relay error", extra={"fields": {"error": repr(exc)}})
                await asyncio.sleep(2)
            if published < self.batch_size:
                self._wake.clear()
                try:
                    await asyncio.wait_for(self._wake.wait(), timeout=1.0)
                except TimeoutError:
                    pass

    async def publish_batch(self) -> int:
        async with SessionLocal() as session:
            # SKIP LOCKED lets several orders-service replicas share the work without double-sending.
            events = (await session.scalars(
                select(OutboxEvent)
                .where(OutboxEvent.published_at.is_(None))
                .order_by(OutboxEvent.created_at)
                .limit(self.batch_size)
                .with_for_update(skip_locked=True)
            )).all()
            for event in events:
                headers = {"Nats-Msg-Id": str(event.id), **event.headers}
                await self.js.publish(event.subject, json.dumps(event.payload).encode(), headers=headers)
                event.published_at = datetime.now(timezone.utc)
                EVENTS_PUBLISHED.inc()
            await session.commit()
            OUTBOX_BACKLOG.set(await session.scalar(
                select(func.count()).select_from(OutboxEvent).where(OutboxEvent.published_at.is_(None))
            ))
        return len(events)
