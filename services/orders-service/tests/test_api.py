# -----------------------------------------------------------------------------
# File:    services/orders-service/tests/test_api.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
import pytest
from fastapi.testclient import TestClient

from app.main import app, relay


@pytest.fixture
def client(monkeypatch):
    # The outbox relay needs NATS; these tests only cover request validation, so don't start it.
    monkeypatch.setattr(relay, "start", lambda: None)
    with TestClient(app) as c:
        yield c


def test_healthz(client):
    assert client.get("/healthz").json() == {"status": "ok"}


def test_create_order_requires_idempotency_key(client):
    response = client.post("/api/orders", json={
        "customer_email": "a@example.com", "customer_name": "Asha",
        "items": [{"product_id": 1, "quantity": 1}],
    })
    assert response.status_code == 422


def test_create_order_rejects_bad_email(client):
    response = client.post(
        "/api/orders",
        headers={"Idempotency-Key": "test-key-0001"},
        json={"customer_email": "not-an-email", "customer_name": "Asha",
              "items": [{"product_id": 1, "quantity": 1}]},
    )
    assert response.status_code == 422
