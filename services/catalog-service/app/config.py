# -----------------------------------------------------------------------------
# File:    services/catalog-service/app/config.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    """All settings come from environment variables (12-factor). Defaults are for local runs only."""

    service_name: str = "catalog-service"
    app_version: str = "0.1.0"
    log_level: str = "INFO"
    database_url: str = "postgresql+psycopg://catalog_svc:catalog_local_pw@localhost:5432/cloudcart"
    redis_url: str = "redis://localhost:6379/0"
    cache_ttl_seconds: int = 60
    # Tracing is switched on only when this is set (e.g. http://jaeger:4318).
    otel_exporter_otlp_endpoint: str | None = None


settings = Settings()
