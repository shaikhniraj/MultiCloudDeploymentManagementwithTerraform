# -----------------------------------------------------------------------------
# File:    services/catalog-service/migrations/versions/0001_create_products.py
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
"""Create products table and seed the store

Revision ID: 0001
Revises:
Create Date: 2026-11-03
"""

import sqlalchemy as sa
from alembic import op

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None

SCHEMA = "catalog"

PRODUCTS = [
    ("MUG-001", "Cloud Mug", "Ceramic mug for long on-call nights. 350 ml.", "kitchen", 49900, "☕"),
    ("BTL-001", "Steel Bottle", "Insulated 750 ml bottle, keeps chai hot for 12 hours.", "kitchen", 89900, "🧴"),
    ("TEE-001", "Terraform Tee", "Cotton t-shirt: 'terraform apply -auto-approve' (don't).", "apparel", 79900, "👕"),
    ("HOD-001", "Kubernetes Hoodie", "Warm hoodie with a ship's wheel on the back.", "apparel", 189900, "🧥"),
    ("CAP-001", "Failover Cap", "Baseball cap. One size fits all regions.", "apparel", 59900, "🧢"),
    ("KEY-001", "Mechanical Keyboard", "Tenkeyless keyboard with tactile switches.", "desk", 549900, "⌨️"),
    ("MOU-001", "Wireless Mouse", "Quiet clicks, 6-month battery.", "desk", 129900, "🖱️"),
    ("LMP-001", "Desk Lamp", "LED lamp with warm and cool light.", "desk", 159900, "💡"),
    ("NTB-001", "Runbook Notebook", "A5 dotted notebook for writing incident timelines.", "stationery", 29900, "📓"),
    ("STK-001", "Sticker Pack", "20 cloud and DevOps laptop stickers.", "stationery", 19900, "🏷️"),
    ("PEN-001", "Gel Pen Set", "Set of 5 smooth gel pens.", "stationery", 14900, "🖊️"),
    ("HPH-001", "Noise-Cancelling Headphones", "Over-ear headphones for focus time.", "desk", 799900, "🎧"),
]


def upgrade() -> None:
    products = op.create_table(
        "products",
        sa.Column("id", sa.Integer, primary_key=True),
        sa.Column("sku", sa.String(32), nullable=False, unique=True),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("description", sa.Text, nullable=False),
        sa.Column("category", sa.String(40), nullable=False),
        sa.Column("price_minor", sa.Integer, nullable=False),
        sa.Column("currency", sa.String(3), nullable=False, server_default="INR"),
        sa.Column("emoji", sa.String(8), nullable=False),
        sa.Column("active", sa.Boolean, nullable=False, server_default=sa.true()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("price_minor > 0", name="price_positive"),
        schema=SCHEMA,
    )
    op.create_index("ix_products_category", "products", ["category"], schema=SCHEMA)
    op.bulk_insert(
        products,
        [
            {"sku": sku, "name": name, "description": desc, "category": cat, "price_minor": price, "emoji": emoji}
            for sku, name, desc, cat, price, emoji in PRODUCTS
        ],
    )


def downgrade() -> None:
    op.drop_table("products", schema=SCHEMA)
