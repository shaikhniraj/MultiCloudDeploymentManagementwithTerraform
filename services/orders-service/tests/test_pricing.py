# -----------------------------------------------------------------------------
# File:    services/orders-service/tests/test_pricing.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
import pytest

from app.pricing import PricingError, build_lines, merge_quantities, request_hash
from app.schemas import OrderCreate

PRODUCTS = [
    {"id": 1, "name": "Cloud Mug", "price_minor": 49900, "currency": "INR"},
    {"id": 2, "name": "Sticker Pack", "price_minor": 19900, "currency": "INR"},
]


def order(items, email="a@example.com", name="Asha"):
    return OrderCreate(customer_email=email, customer_name=name, items=items)


def test_merge_quantities_adds_duplicate_lines():
    o = order([{"product_id": 1, "quantity": 1}, {"product_id": 1, "quantity": 2}])
    assert merge_quantities(o) == {1: 3}


def test_hash_ignores_item_order_and_email_case():
    a = order([{"product_id": 1, "quantity": 1}, {"product_id": 2, "quantity": 2}], email="A@Example.com")
    b = order([{"product_id": 2, "quantity": 2}, {"product_id": 1, "quantity": 1}], email="a@example.com")
    assert request_hash(a) == request_hash(b)


def test_hash_changes_when_quantity_changes():
    a = order([{"product_id": 1, "quantity": 1}])
    b = order([{"product_id": 1, "quantity": 2}])
    assert request_hash(a) != request_hash(b)


def test_build_lines_prices_from_catalog():
    lines, currency = build_lines({1: 2, 2: 1}, PRODUCTS)
    assert currency == "INR"
    assert [line.total_minor for line in lines] == [99800, 19900]
    assert sum(line.total_minor for line in lines) == 119700


def test_build_lines_rejects_unknown_product():
    with pytest.raises(PricingError, match="99"):
        build_lines({99: 1}, PRODUCTS)


def test_build_lines_rejects_mixed_currency():
    products = PRODUCTS + [{"id": 3, "name": "Import", "price_minor": 100, "currency": "USD"}]
    with pytest.raises(PricingError):
        build_lines({1: 1, 3: 1}, products)


def test_quantity_limits_are_validated():
    with pytest.raises(ValueError):
        order([{"product_id": 1, "quantity": 0}])
    with pytest.raises(ValueError):
        order([])
