# -----------------------------------------------------------------------------
# File:    services/order-worker/worker/main.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""order-worker: takes order.created events from NATS JetStream and confirms the orders.

- Pull consumer with a durable name, so events wait in the queue while the worker is down.
- Failed attempts are retried with exponential backoff (NAK with delay).
- After MAX_DELIVER attempts the event goes to the dead-letter subject and the order is marked FAILED.
- The UPDATE only touches PENDING orders, so processing the same event twice is harmless (idempotent).
"""

import asyncio
import logging
import random
import signal
import uuid

import nats
from nats.errors import TimeoutError as NatsTimeout
from nats.js.api import ConsumerConfig, StreamConfig
from nats.js.errors import NotFoundError
from opentelemetry import trace
from opentelemetry.propagate import extract
from prometheus_client import Counter, Histogram, start_http_server
from sqlalchemy import text
from sqlalchemy.ext.asyncio import create_async_engine

from worker.config import settings
from worker.logic import BadEvent, parse_order_created, retry_delay, should_dead_letter
from worker.observability import request_id_var, setup_logging, setup_tracing, shutdown_tracing

STREAM = "ORDER_EVENTS"
SUBJECT = "orders.created"
DLQ_SUBJECT = "orders.dlq"
DURABLE = "order-worker"

PROCESSED = Counter("worker_events_total", "Events handled", ["result"])
DURATION = Histogram("worker_event_duration_seconds", "Time to process one event")

setup_logging(settings.service_name, settings.log_level)
log = logging.getLogger("worker")
tracer = trace.get_tracer("order-worker")
engine = create_async_engine(
    settings.database_url, pool_size=3, pool_pre_ping=True,
    connect_args={"connect_timeout": 5, "options": "-c statement_timeout=5000"},
)


class SimulatedFailure(Exception):
    pass


async def confirm_order(order_id: uuid.UUID) -> bool:
    await asyncio.sleep(settings.work_seconds)
    if random.random() < settings.fail_rate:
        raise SimulatedFailure("chaos: simulated failure (FAIL_RATE)")
    async with engine.begin() as conn:
        result = await conn.execute(
            text("UPDATE orders.orders SET status = 'CONFIRMED', confirmed_at = now(), updated_at = now() "
                 "WHERE id = :id AND status = 'PENDING'"),
            {"id": order_id},
        )
    return result.rowcount == 1


async def mark_failed(order_id: uuid.UUID) -> None:
    async with engine.begin() as conn:
        await conn.execute(
            text("UPDATE orders.orders SET status = 'FAILED', updated_at = now() "
                 "WHERE id = :id AND status = 'PENDING'"),
            {"id": order_id},
        )


async def dead_letter(js, msg, reason: str, order_id: uuid.UUID | None) -> None:
    headers = dict(msg.headers or {})
    headers["X-DLQ-Reason"] = reason[:200]
    headers.pop("Nats-Msg-Id", None)
    await js.publish(DLQ_SUBJECT, msg.data, headers=headers)
    if order_id is not None:
        await mark_failed(order_id)
    await msg.term()  # stop JetStream from redelivering it
    PROCESSED.labels("dead_lettered").inc()
    log.error("event dead-lettered", extra={"fields": {"order_id": str(order_id), "reason": reason}})


async def handle(js, msg) -> None:
    headers = msg.headers or {}
    token = request_id_var.set(headers.get("X-Request-ID", "-"))
    delivered = msg.metadata.num_delivered
    order_id = None
    with tracer.start_as_current_span(
        "process orders.created", context=extract(headers), kind=trace.SpanKind.CONSUMER
    ), DURATION.time():
        try:
            order_id = parse_order_created(msg.data)
            changed = await confirm_order(order_id)
            await msg.ack()
            PROCESSED.labels("confirmed" if changed else "already_done").inc()
            log.info("order confirmed" if changed else "order already processed",
                     extra={"fields": {"order_id": str(order_id), "attempt": delivered}})
        except BadEvent as exc:
            await dead_letter(js, msg, str(exc), None)
        except Exception as exc:
            if should_dead_letter(delivered, settings.max_deliver):
                await dead_letter(js, msg, repr(exc), order_id)
            else:
                delay = retry_delay(delivered)
                await msg.nak(delay=delay)
                PROCESSED.labels("retried").inc()
                log.warning("processing failed, will retry", extra={"fields": {
                    "order_id": str(order_id), "attempt": delivered, "retry_in_s": delay, "error": repr(exc)}})
        finally:
            request_id_var.reset(token)


async def ensure_stream(js) -> None:
    try:
        await js.stream_info(STREAM)
    except NotFoundError:
        await js.add_stream(StreamConfig(name=STREAM, subjects=["orders.>"],
                                         duplicate_window=120.0, max_age=7 * 24 * 3600.0))


async def run() -> None:
    setup_tracing(settings.service_name, settings.otel_exporter_otlp_endpoint, engine)
    start_http_server(settings.metrics_port)

    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(sig, stop.set)

    nc = await nats.connect(settings.nats_url, name="order-worker",
                            max_reconnect_attempts=-1, reconnect_time_wait=2)
    js = nc.jetstream()
    await ensure_stream(js)
    sub = await js.pull_subscribe(
        SUBJECT, durable=DURABLE, stream=STREAM,
        config=ConsumerConfig(ack_wait=30.0, max_deliver=settings.max_deliver, max_ack_pending=100),
    )
    log.info("worker started", extra={"fields": {"version": settings.app_version, "max_deliver": settings.max_deliver}})

    while not stop.is_set():
        try:
            messages = await sub.fetch(batch=10, timeout=2)
        except NatsTimeout:
            continue  # nothing to do right now
        except Exception as exc:
            log.warning("fetch failed", extra={"fields": {"error": repr(exc)}})
            await asyncio.sleep(1)
            continue
        for msg in messages:
            try:
                await handle(js, msg)
            except Exception as exc:
                # e.g. the database is down while dead-lettering; JetStream redelivers after ack_wait.
                log.exception("unexpected error handling event", extra={"fields": {"error": repr(exc)}})

    # Graceful shutdown: in-flight messages were finished above; unacked ones will be redelivered.
    log.info("shutting down")
    await nc.drain()
    await engine.dispose()
    shutdown_tracing()


if __name__ == "__main__":
    asyncio.run(run())
