# -----------------------------------------------------------------------------
# File:    services/catalog-service/tests/test_catalog.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
from fastapi.testclient import TestClient

from app.cache import list_key, product_key
from app.main import app


def test_list_key_ignores_case_and_spaces():
    assert list_key(" Mug ", "Kitchen") == list_key("mug", "kitchen")


def test_list_key_separates_filters():
    assert list_key("mug", None) != list_key(None, "mug")


def test_product_key():
    assert product_key(7) == "catalog:v1:product:7"


def test_healthz_needs_no_dependencies():
    with TestClient(app) as client:
        response = client.get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
    assert "X-Request-ID" in response.headers


def test_request_id_is_passed_through():
    with TestClient(app) as client:
        response = client.get("/healthz", headers={"X-Request-ID": "abc123"})
    assert response.headers["X-Request-ID"] == "abc123"
