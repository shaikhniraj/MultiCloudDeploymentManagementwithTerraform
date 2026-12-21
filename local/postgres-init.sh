#!/bin/sh
# -----------------------------------------------------------------------------
# File:    local/postgres-init.sh
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
# Runs once, the first time the Postgres volume is created.
# Database per service: each service gets its own login and its own schema, and cannot touch the other's.
set -eu

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v catalog_pw="$CATALOG_DB_PASSWORD" -v orders_pw="$ORDERS_DB_PASSWORD" <<'SQL'
CREATE ROLE catalog_svc LOGIN PASSWORD :'catalog_pw';
CREATE ROLE orders_svc  LOGIN PASSWORD :'orders_pw';

CREATE SCHEMA catalog AUTHORIZATION catalog_svc;
CREATE SCHEMA orders  AUTHORIZATION orders_svc;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
SQL
