# -----------------------------------------------------------------------------
# File:    services/catalog-service/migrations/env.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Alembic runs as a one-off job before the service starts (a compose service locally, a Helm hook Job in Kubernetes)."""

from alembic import context
from sqlalchemy import create_engine, pool

from app.config import settings
from app.models import SCHEMA, Base

if context.is_offline_mode():
    raise SystemExit("Offline migrations are not supported; run against a database.")

engine = create_engine(settings.database_url, poolclass=pool.NullPool)
with engine.connect() as connection:
    context.configure(
        connection=connection,
        target_metadata=Base.metadata,
        # Keep the version table inside this service's own schema.
        version_table_schema=SCHEMA,
        include_schemas=True,
    )
    with context.begin_transaction():
        context.run_migrations()
