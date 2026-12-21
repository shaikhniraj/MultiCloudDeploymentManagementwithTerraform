# -----------------------------------------------------------------------------
# File:    scripts/smoke_test.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""End-to-end check of a running CloudCart (local docker-compose or any cloud).

    python scripts/smoke_test.py                       # http://localhost:8080
    python scripts/smoke_test.py https://shop.example.com

Uses only the Python standard library, so it runs anywhere (CI, laptop, cloud shell).
"""

import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

BASE = (sys.argv[1] if len(sys.argv) > 1 else "http://localhost:8080").rstrip("/")


def call(method: str, path: str, body: dict | None = None, headers: dict | None = None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method,
                                 headers={"Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, dict(resp.headers), json.loads(resp.read() or b"null")
    except urllib.error.HTTPError as err:
        return err.code, dict(err.headers), json.loads(err.read() or b"null")


def check(name: str, condition: bool, detail: str = "") -> None:
    print(f"  {'PASS' if condition else 'FAIL'}  {name}{f'  ({detail})' if detail else ''}")
    if not condition:
        sys.exit(1)


def main() -> None:
    print(f"Smoke test against {BASE}")

    status, _, info = call("GET", "/api/info")
    check("info endpoint", status == 200, f"cloud={info.get('cloud')} read_only={info.get('read_only')}")

    status, headers, products = call("GET", "/api/products")
    check("list products", status == 200 and len(products) > 0, f"{len(products)} products")
    _, headers2, _ = call("GET", "/api/products")
    check("second call served from Redis cache", headers2.get("X-Cache") == "HIT", headers2.get("X-Cache", "?"))

    status, _, found = call("GET", "/api/products?q=mug")
    check("search", status == 200 and all("mug" in (p["name"] + p["description"]).lower() for p in found),
          f"{len(found)} results for 'mug'")

    if info.get("read_only"):
        print("  SKIP  checkout tests (site is in read-only mode)")
        return

    email = f"smoke+{uuid.uuid4().hex[:8]}@example.com"
    order_body = {"customer_email": email, "customer_name": "Smoke Test",
                  "items": [{"product_id": products[0]["id"], "quantity": 2},
                            {"product_id": products[1]["id"], "quantity": 1}]}
    key = str(uuid.uuid4())

    status, _, order = call("POST", "/api/orders", order_body, {"Idempotency-Key": key})
    expected_total = products[0]["price_minor"] * 2 + products[1]["price_minor"]
    check("place order", status == 201 and order["status"] == "PENDING", f"id={order.get('id')}")
    check("total priced by the server", order["total_minor"] == expected_total, str(order["total_minor"]))

    status, headers, replay = call("POST", "/api/orders", order_body, {"Idempotency-Key": key})
    check("retry with same Idempotency-Key returns the same order",
          status == 200 and replay["id"] == order["id"] and headers.get("Idempotent-Replayed") == "true")

    changed = {**order_body, "items": [{"product_id": products[0]["id"], "quantity": 5}]}
    status, _, _ = call("POST", "/api/orders", changed, {"Idempotency-Key": key})
    check("same key with a different order is rejected", status == 409, str(status))

    status, _, _ = call("POST", "/api/orders", order_body)
    check("missing Idempotency-Key is rejected", status == 422, str(status))

    deadline = time.time() + 20
    while time.time() < deadline:
        _, _, current = call("GET", f"/api/orders/{order['id']}")
        if current["status"] != "PENDING":
            break
        time.sleep(0.5)
    waited = 20 - (deadline - time.time())
    check("worker confirmed the order via NATS", current["status"] == "CONFIRMED",
          f"{current['status']} after {waited:.1f}s")

    status, _, history = call("GET", f"/api/orders?email={urllib.parse.quote(email)}")
    check("order history", status == 200 and len(history) == 1, f"{len(history)} order(s)")

    print("All checks passed.")


if __name__ == "__main__":
    main()
