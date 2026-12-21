# -----------------------------------------------------------------------------
# File:    services/order-worker/tests/test_logic.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
import json
import uuid

import pytest

from worker.logic import BadEvent, parse_order_created, retry_delay, should_dead_letter


def test_parse_valid_event():
    order_id = uuid.uuid4()
    data = json.dumps({"event": "order.created", "order_id": str(order_id)}).encode()
    assert parse_order_created(data) == order_id


@pytest.mark.parametrize("data", [
    b"not json",
    b"[]",
    json.dumps({"event": "order.created"}).encode(),
    json.dumps({"event": "order.created", "order_id": "nope"}).encode(),
    json.dumps({"event": "order.deleted", "order_id": str(uuid.uuid4())}).encode(),
])
def test_parse_rejects_bad_events(data):
    with pytest.raises(BadEvent):
        parse_order_created(data)


def test_retry_delay_grows_and_is_capped():
    assert [retry_delay(n) for n in (1, 2, 3, 4)] == [1.0, 2.0, 4.0, 8.0]
    assert retry_delay(10) == 30.0


def test_dead_letter_after_max_attempts():
    assert not should_dead_letter(4, max_deliver=5)
    assert should_dead_letter(5, max_deliver=5)
