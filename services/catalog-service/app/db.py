# -----------------------------------------------------------------------------
# File:    services/catalog-service/app/db.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.config import settings

engine = create_async_engine(
    settings.database_url,
    pool_size=5,
    max_overflow=5,
    pool_pre_ping=True,
    # Fail fast instead of hanging when the database is unreachable or a query is stuck.
    connect_args={"connect_timeout": 5, "options": "-c statement_timeout=5000"},
)
SessionLocal = async_sessionmaker(engine, expire_on_commit=False)
