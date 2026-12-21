# -----------------------------------------------------------------------------
# File:    services/order-worker/worker/logic.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Pure functions (no I/O) so they are easy to unit test."""

import json
import uuid


class BadEvent(ValueError):
    """The message can never be processed (broken JSON, missing ID). Retrying will not help."""


def parse_order_created(data: bytes) -> uuid.UUID:
    try:
        event = json.loads(data)
        kind = event.get("event")
        order_id = uuid.UUID(event["order_id"])
    except (ValueError, KeyError, TypeError, AttributeError) as exc:
        raise BadEvent(f"cannot parse event: {exc}") from exc
    if kind != "order.created":
        raise BadEvent(f"unexpected event type {kind!r}")
    return order_id


def retry_delay(delivered: int, cap: float = 30.0) -> float:
    """Exponential backoff between attempts: 1s, 2s, 4s, 8s ... up to `cap`."""
    return min(float(2 ** (delivered - 1)), cap)


def should_dead_letter(delivered: int, max_deliver: int) -> bool:
    return delivered >= max_deliver
