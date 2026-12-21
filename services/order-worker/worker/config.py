# -----------------------------------------------------------------------------
# File:    services/order-worker/worker/config.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    """All settings come from environment variables (12-factor). Defaults are for local runs only."""

    service_name: str = "order-worker"
    app_version: str = "0.1.0"
    log_level: str = "INFO"
    database_url: str = "postgresql+psycopg://orders_svc:orders_local_pw@localhost:5432/cloudcart"
    nats_url: str = "nats://localhost:4222"
    metrics_port: int = 9100
    # How many times a message is tried before it goes to the dead-letter subject.
    max_deliver: int = 5
    # Pretend work (payment check, email...) so you can watch the order go PENDING -> CONFIRMED.
    work_seconds: float = 1.5
    # Chaos switch for demos: 0.3 means 30% of attempts fail, so you can see retries and the DLQ.
    fail_rate: float = 0.0
    otel_exporter_otlp_endpoint: str | None = None


settings = Settings()
