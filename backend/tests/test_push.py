"""Push notifications: device tokens, FCM request shape, stale tokens, triggers."""
from __future__ import annotations

import io
import json

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import select

from app.core.db import get_db
from app.models import PushToken
from app.services import push
from tests.conftest import make_user

TOKEN = "fcm-device-token-abcdefghijklmnop"


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _register(client, u, token=TOKEN):
    return client.post(
        "/api/v1/me/push-tokens", json={"token": token, "platform": "android"},
        headers=u["headers"],
    )


class _Res(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


@pytest.fixture
def fcm(monkeypatch, tmp_path):
    """Fake Firebase: a service-account file and a recorded HTTP layer."""
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode()
    creds = tmp_path / "firebase.json"
    creds.write_text(json.dumps({
        "project_id": "tijori-test",
        "client_email": "push@tijori-test.iam.gserviceaccount.com",
        "private_key": pem,
    }))
    monkeypatch.setattr(push.get_settings(), "fcm_credentials_file", str(creds))
    push._access.update(token=None, expires=0.0)

    calls = {"sent": [], "fail_with": None}

    def fake_urlopen(req, timeout):
        url = req.full_url
        if url == push._TOKEN_URL:
            return _Res(json.dumps({"access_token": "ya29.test", "expires_in": 3600}).encode())
        if calls["fail_with"]:
            raise push.urllib.error.HTTPError(url, calls["fail_with"], "err", {}, None)
        calls["sent"].append((url, dict(req.headers), json.loads(req.data)))
        return _Res(b"{}")

    monkeypatch.setattr(push.urllib.request, "urlopen", fake_urlopen)
    yield calls
    push._access.update(token=None, expires=0.0)


def test_register_moves_token_to_latest_user_and_remove(client):
    a = make_user(client, "push.a@example.com")
    b = make_user(client, "push.b@example.com")
    assert _register(client, a).status_code == 204
    assert _register(client, b).status_code == 204  # same phone, new sign-in
    rows = _db(client).scalars(select(PushToken)).all()
    assert [r.user_id for r in rows] == [b["id"]]

    r = client.post(
        "/api/v1/me/push-tokens/remove", json={"token": TOKEN}, headers=b["headers"]
    )
    assert r.status_code == 204
    assert _db(client).scalars(select(PushToken)).all() == []


def test_fcm_message_is_generic(client, fcm):
    u = make_user(client, "push.c@example.com")
    _register(client, u)
    assert push.notify_user(_db(client), u["id"], "shared") == 1
    url, headers, body = fcm["sent"][0]
    assert url == "https://fcm.googleapis.com/v1/projects/tijori-test/messages:send"
    assert headers["Authorization"] == "Bearer ya29.test"
    assert body["message"]["token"] == TOKEN
    assert body["message"]["notification"] == {
        "title": "Tijori", "body": "Something was shared with you in Tijori",
    }
    assert body["message"]["data"] == {"kind": "shared"}


def test_stale_token_is_removed(client, fcm):
    u = make_user(client, "push.d@example.com")
    _register(client, u)
    fcm["fail_with"] = 404  # app uninstalled
    assert push.notify_user(_db(client), u["id"], "delivery") == 0
    assert _db(client).scalars(select(PushToken)).all() == []


def test_push_failure_never_breaks_caller(client, fcm):
    u = make_user(client, "push.e@example.com")
    _register(client, u)
    fcm["fail_with"] = 500
    assert push.notify_user(_db(client), u["id"], "shared") == 1  # logged, kept


def test_sharing_pushes_the_recipient(client, monkeypatch):
    import base64

    from app.crypto import envelope

    sent = []
    monkeypatch.setattr(
        "app.api.sharing.notify_user", lambda db, uid, kind, body=None: sent.append((uid, kind))
    )
    owner = make_user(client, "push.owner@example.com")
    friend = make_user(client, "push.friend@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "F"}, headers=owner["headers"]
    ).json()["id"]
    field = owner["device"].encrypt_field("Insurer", "HDFC Ergo")
    rec = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "insurance", "fields": [field]},
        headers=owner["headers"],
    ).json()["id"]
    client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": "push.friend@example.com", "relation": "family"},
        headers=owner["headers"],
    )
    found = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": "push.friend@example.com"},
        headers=owner["headers"],
    ).json()
    got = client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()["fields"][0]
    dek = envelope.unwrap_dek(
        owner["device"].private, owner["device"].public, base64.b64decode(got["wrapped_dek"])
    )
    wrapped = base64.b64encode(envelope.wrap_dek(base64.b64decode(found["public_key"]), dek))
    body = {"record_id": rec, "recipient_email": "push.friend@example.com",
            "field_scope": ["Insurer"], "recipient_wrapped_deks": {"Insurer": wrapped.decode()}}
    client.post("/api/v1/shares", json=body, headers=owner["headers"])
    client.post("/api/v1/shares", json=body, headers=owner["headers"])  # re-share: no 2nd push
    assert sent == [(friend["id"], "shared")]
