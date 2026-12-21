# -----------------------------------------------------------------------------
# File:    services/orders-service/app/pricing.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Pure functions (no I/O) so they are easy to unit test."""

import hashlib
import json
from dataclasses import dataclass

from app.schemas import OrderCreate


class PricingError(ValueError):
    pass


@dataclass(frozen=True)
class Line:
    product_id: int
    product_name: str
    unit_price_minor: int
    quantity: int

    @property
    def total_minor(self) -> int:
        return self.unit_price_minor * self.quantity


def merge_quantities(order: OrderCreate) -> dict[int, int]:
    """[{id 1, qty 1}, {id 1, qty 2}] -> {1: 3}."""
    merged: dict[int, int] = {}
    for item in order.items:
        merged[item.product_id] = merged.get(item.product_id, 0) + item.quantity
    return merged


def request_hash(order: OrderCreate) -> str:
    """Fingerprint of the request, used to spot an idempotency key being reused for a different order."""
    canonical = {
        "email": order.customer_email.lower(),
        "name": order.customer_name.strip(),
        "items": sorted(merge_quantities(order).items()),
    }
    return hashlib.sha256(json.dumps(canonical, sort_keys=True).encode()).hexdigest()


def build_lines(quantities: dict[int, int], products: list[dict]) -> tuple[list[Line], str]:
    """Price each line from the catalog's current prices. Returns the lines and the currency."""
    by_id = {p["id"]: p for p in products}
    missing = sorted(set(quantities) - set(by_id))
    if missing:
        raise PricingError(f"Unknown or inactive products: {missing}")
    currencies = {by_id[pid]["currency"] for pid in quantities}
    if len(currencies) != 1:
        raise PricingError("All items in one order must use the same currency")
    lines = [
        Line(pid, by_id[pid]["name"], by_id[pid]["price_minor"], qty)
        for pid, qty in sorted(quantities.items())
    ]
    return lines, currencies.pop()
