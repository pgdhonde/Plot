"""Deleting an account on an emailed request (python -m app.cli delete-account)."""
from __future__ import annotations

from sqlalchemy import select

from app.cli import delete_account_by_email
from app.core.db import get_db
from app.models import AuditEvent, Record, User
from tests.conftest import make_user


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _family_with_record(client, u):
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]
    client.post(
        "/api/v1/records", json={"family_id": fam, "category": "property"},
        headers=u["headers"],
    )


def test_deletes_the_account_like_the_app_does(client):
    u = make_user(client, "asha.delete@example.com")
    keep = make_user(client, "someone.else@example.com")
    _family_with_record(client, u)
    _family_with_record(client, keep)
    db = _db(client)

    ok, message = delete_account_by_email(
        db, "Asha.Delete@example.com", "asha.delete@example.com"
    )
    assert ok, message
    assert "1 records" in message
    db.expire_all()
    emails = [x.email for x in db.scalars(select(User)).all()]
    assert "asha.delete@example.com" not in emails
    assert "someone.else@example.com" in emails
    assert len(db.scalars(select(Record)).all()) == 1  # only the other person's
    types = [e.type for e in db.scalars(select(AuditEvent)).all()]
    assert "account.deleted_on_request" in types
    # Signed out everywhere: their token no longer works.
    assert client.get("/api/v1/auth/me", headers=u["headers"]).status_code == 401


def test_refuses_a_mismatched_confirmation_or_unknown_email(client):
    make_user(client, "asha.keep@example.com")
    db = _db(client)

    ok, message = delete_account_by_email(db, "asha.keep@example.com", "asha@example.com")
    assert not ok and "nothing deleted" in message
    ok, message = delete_account_by_email(db, "nobody@example.com", "nobody@example.com")
    assert not ok and "no account" in message
    db.expire_all()
    assert db.scalars(select(User).where(User.email == "asha.keep@example.com")).first()
