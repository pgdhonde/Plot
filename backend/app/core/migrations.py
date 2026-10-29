"""Additive, idempotent schema upgrades for existing databases (ADR-001).

New tables come from ``Base.metadata.create_all``. Columns added to existing
tables are not created by ``create_all``, so ``upgrade`` adds any that are
missing. Every column is nullable or has a default, so older code keeps
working. ``downgrade`` removes them again.

This stands in for Alembic until that dependency is approved (see ADR-001).
"""
from __future__ import annotations

import re

from sqlalchemy import inspect, text
from sqlalchemy.engine import Engine

# table -> [(column, SQL type and default)]
ADDED_COLUMNS: dict[str, list[tuple[str, str]]] = {
    "activities": [
        ("instruction_id", "VARCHAR REFERENCES record_instructions(id)"),
        ("step_order", "INTEGER NOT NULL DEFAULT 0"),
        ("stage", "VARCHAR(16) NOT NULL DEFAULT 'planned'"),
        ("assignee_user_id", "VARCHAR REFERENCES users(id)"),
        ("helper_contact_id", "VARCHAR REFERENCES family_contacts(id)"),
        ("requires_meta", "JSON NOT NULL DEFAULT '[]'"),
        ("reviewed_meta", "JSON NOT NULL DEFAULT '[]'"),
        ("evidence_ciphertext", "BLOB"),
        ("evidence_crypto_id", "VARCHAR REFERENCES object_crypto(id)"),
        ("approved_by", "VARCHAR REFERENCES users(id)"),
        ("approved_at", "DATETIME"),
    ],
    "family_contacts": [
        ("details_ciphertext", "BLOB"),
        ("details_crypto_id", "VARCHAR REFERENCES object_crypto(id)"),
    ],
    "share_grants": [
        ("purpose", "VARCHAR(24) NOT NULL DEFAULT ''"),
    ],
    "link_sessions": [
        ("device_kind", "VARCHAR(24) NOT NULL DEFAULT 'app'"),
    ],
    "device_keys": [
        ("kind", "VARCHAR(24) NOT NULL DEFAULT 'app'"),
    ],
    "account_crypto_profiles": [
        ("signing_public_key", "BLOB"),
        ("encrypted_signing_private_key", "BLOB"),
        ("signing_private_key_nonce", "BLOB"),
    ],
}

ADDED_TABLES = [
    "checkin_answers",
    "record_instructions",
    "recovery_codes",
    "recovery_sessions",
    "device_lists",
    "link_sessions",
]


def _postgres_type(sql: str) -> str:
    return sql.replace("BLOB", "BYTEA").replace("DATETIME", "TIMESTAMP WITH TIME ZONE")


def _sqlite_type(sql: str) -> str:
    # SQLite won't drop a column that takes part in a foreign key, which
    # would make downgrade impossible; it doesn't enforce them by default
    # anyway. PostgreSQL keeps the references.
    return re.sub(r"\s*REFERENCES \w+\(\w+\)", "", sql)


def upgrade(engine: Engine) -> list[str]:
    """Add missing columns. Returns the ones added (for logging and tests)."""
    added: list[str] = []
    insp = inspect(engine)
    postgres = engine.dialect.name == "postgresql"
    with engine.begin() as conn:
        for table, columns in ADDED_COLUMNS.items():
            if not insp.has_table(table):
                continue  # create_all makes it with every column
            existing = {c["name"] for c in insp.get_columns(table)}
            for name, sql in columns:
                if name in existing:
                    continue
                kind = _postgres_type(sql) if postgres else _sqlite_type(sql)
                conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {name} {kind}"))
                added.append(f"{table}.{name}")
        # Existing tasks: done ones are in the "done" stage.
        if "activities.stage" in added:
            conn.execute(text("UPDATE activities SET stage = 'done' WHERE status = 'Done'"))
    return added


def downgrade(engine: Engine) -> None:
    """Remove the ADR-001 columns and tables (SQLite 3.35+ or PostgreSQL)."""
    insp = inspect(engine)
    with engine.begin() as conn:
        for table, columns in ADDED_COLUMNS.items():
            if not insp.has_table(table):
                continue
            existing = {c["name"] for c in insp.get_columns(table)}
            for name, _ in reversed(columns):
                if name in existing:
                    conn.execute(text(f"ALTER TABLE {table} DROP COLUMN {name}"))
        for table in ADDED_TABLES:
            conn.execute(text(f"DROP TABLE IF EXISTS {table}"))
