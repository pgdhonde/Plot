"""Activities: sealed content, validation, family roll-up, update, delete, authz."""
from __future__ import annotations

import base64
import json

from sqlalchemy import select

from app.core.db import get_db
from app.crypto import envelope
from app.models import Activity
from tests.conftest import make_user


def _family(client, u):
    return client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]


def _record(client, u, fam, category="insurance"):
    return client.post(
        "/api/v1/records", json={"family_id": fam, "category": category}, headers=u["headers"]
    ).json()["id"]


def _seal(device, payload: dict) -> dict:
    dek = envelope.generate_dek()
    nonce, blob = envelope.aes_like_encrypt(dek, json.dumps(payload).encode())
    return {
        "ciphertext": base64.b64encode(blob).decode(),
        "nonce": base64.b64encode(nonce).decode(),
        "wrapped_dek": base64.b64encode(envelope.wrap_dek(device.public, dek)).decode(),
    }


def _open(device, sealed: dict) -> dict:
    dek = envelope.unwrap_dek(device.private, device.public, base64.b64decode(sealed["wrapped_dek"]))
    plain = envelope.aes_like_decrypt(
        dek, base64.b64decode(sealed["nonce"]), base64.b64decode(sealed["ciphertext"])
    )
    return json.loads(plain)


def _add(client, u, rec, **extra):
    body = {
        "kind": "Task",
        "priority": "High",
        "due": "2026-11-15",
        "content": _seal(u["device"], {"title": "Renew HDFC Ergo policy", "notes": "Call agent"}),
        **extra,
    }
    return client.post(f"/api/v1/records/{rec}/activities", json=body, headers=u["headers"])


def test_create_list_and_decrypt(client):
    u = make_user(client, "act@example.com")
    fam = _family(client, u)
    rec = _record(client, u, fam)
    r = _add(client, u, rec)
    assert r.status_code == 201, r.text
    act = r.json()
    assert act["due"] == "2026-11-15" and act["status"] == "Open"
    assert _open(u["device"], act["content"])["title"] == "Renew HDFC Ergo policy"

    family_list = client.get(f"/api/v1/families/{fam}/activities", headers=u["headers"]).json()
    assert [a["id"] for a in family_list] == [act["id"]]

    stored = next(client.app.dependency_overrides[get_db]()).scalars(select(Activity)).one()
    assert b"HDFC" not in stored.ciphertext
    assert stored.title_meta == ""


def test_validation_rejects_bad_values(client):
    u = make_user(client, "val@example.com")
    rec = _record(client, u, _family(client, u))
    assert _add(client, u, rec, kind="Party").status_code == 422
    assert _add(client, u, rec, priority="Urgent").status_code == 422
    assert _add(client, u, rec, due="15/11/2026").status_code == 422


def test_complete_edit_and_delete(client):
    u = make_user(client, "upd@example.com")
    fam = _family(client, u)
    act = _add(client, u, _record(client, u, fam)).json()

    r = client.patch(
        f"/api/v1/activities/{act['id']}", json={"status": "Done"}, headers=u["headers"]
    )
    assert r.json()["status"] == "Done"
    open_only = client.get(
        f"/api/v1/families/{fam}/activities?status=Open", headers=u["headers"]
    ).json()
    assert open_only == []

    r = client.patch(
        f"/api/v1/activities/{act['id']}",
        json={
            "clear_due": True,
            "content": _seal(u["device"], {"title": "Renew policy", "notes": ""}),
        },
        headers=u["headers"],
    )
    assert r.json()["due"] is None
    assert _open(u["device"], r.json()["content"])["title"] == "Renew policy"

    assert client.delete(f"/api/v1/activities/{act['id']}", headers=u["headers"]).status_code == 204
    assert client.get(f"/api/v1/families/{fam}/activities", headers=u["headers"]).json() == []


def test_outsiders_cannot_see_or_change(client):
    owner = make_user(client, "own@example.com")
    outsider = make_user(client, "out@example.com")
    fam = _family(client, owner)
    act = _add(client, owner, _record(client, owner, fam)).json()

    assert client.get(
        f"/api/v1/families/{fam}/activities", headers=outsider["headers"]
    ).status_code == 404
    assert client.patch(
        f"/api/v1/activities/{act['id']}", json={"status": "Done"}, headers=outsider["headers"]
    ).status_code == 404
    assert client.delete(
        f"/api/v1/activities/{act['id']}", headers=outsider["headers"]
    ).status_code == 404
