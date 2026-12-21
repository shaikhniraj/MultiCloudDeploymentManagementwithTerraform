# -----------------------------------------------------------------------------
# File:    services/orders-service/app/config.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    """All settings come from environment variables (12-factor). Defaults are for local runs only."""

    service_name: str = "orders-service"
    app_version: str = "0.1.0"
    log_level: str = "INFO"
    database_url: str = "postgresql+psycopg://orders_svc:orders_local_pw@localhost:5432/cloudcart"
    catalog_url: str = "http://localhost:8001"
    nats_url: str = "nats://localhost:4222"
    # Shown in the site footer so you can see which cloud is serving you during failover.
    cloud_name: str = "local"
    cloud_region: str = "docker"
    # Force read-only mode (e.g. during a DR drill). It also turns on by itself when Postgres is a replica.
    read_only: bool = False
    otel_exporter_otlp_endpoint: str | None = None


settings = Settings()
