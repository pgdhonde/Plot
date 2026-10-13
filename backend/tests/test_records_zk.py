"""Zero-knowledge records: server stores ciphertext, client decrypts; 26 categories."""
from __future__ import annotations

from tests.conftest import make_user


def _family(client, u):
    r = client.post("/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"])
    assert r.status_code == 201
    return r.json()["id"]


def test_34_categories_served(client):
    u = make_user(client, "cat@example.com")
    r = client.get("/api/v1/categories", headers=u["headers"])
    assert r.status_code == 200
    body = r.json()
    assert body["count"] == 34
    ids = {c["id"] for c in body["categories"]}
    expected = {
        "property", "insurance", "vehicles", "investments", "bank", "savings", "loans",
        "crypto", "jewellery", "collectibles", "companies", "legal", "evidence", "wills",
        "contacts", "relatives", "friends", "caution", "providers", "health", "history",
        "emergency", "pets", "secrets", "digital", "recipes",
        "tax", "ids", "vault", "education", "career", "utilities", "traditions", "memories",
    }
    assert ids == expected


def test_create_record_roundtrip_decrypt(client):
    u = make_user(client, "rec@example.com")
    fam = _family(client, u)
    dev = u["device"]
    secret_value = "Parel, Mumbai · 24,000,000 INR"
    field = dev.encrypt_field("Address / location", secret_value)
    r = client.post(
        "/api/v1/records",
        json={
            "family_id": fam,
            "category": "property",
            "subtype_meta": "House",
            "title_meta": "Mumbai residence",
            "fields": [field],
        },
        headers=u["headers"],
    )
    assert r.status_code == 201, r.text
    out = r.json()
    # Client can decrypt the field it owns.
    decrypted = dev.decrypt_field(out["fields"][0])
    assert decrypted == secret_value


def test_server_never_stores_plaintext_field(client):
    u = make_user(client, "zk@example.com")
    fam = _family(client, u)
    dev = u["device"]
    secret_value = "TOP-SECRET-NEEDLE-42"
    field = dev.encrypt_field("Policy reference", secret_value)
    r = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "insurance", "fields": [field]},
        headers=u["headers"],
    )
    assert r.status_code == 201
    rec_id = r.json()["id"]

    # Whatever the server returns for this field is ciphertext, not the secret.
    got = client.get(f"/api/v1/records/{rec_id}", headers=u["headers"]).json()
    import base64

    stored_ct = base64.b64decode(got["fields"][0]["ciphertext"])
    assert b"TOP-SECRET-NEEDLE-42" not in stored_ct
    # And the client can still recover it locally.
    assert dev.decrypt_field(got["fields"][0]) == secret_value


def test_unknown_category_rejected(client):
    u = make_user(client, "bad@example.com")
    fam = _family(client, u)
    r = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "not-a-category", "fields": []},
        headers=u["headers"],
    )
    assert r.status_code == 422


def test_links_bidirectional(client):
    u = make_user(client, "link@example.com")
    fam = _family(client, u)
    a = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "property"}, headers=u["headers"]
    ).json()["id"]
    b = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "loans"}, headers=u["headers"]
    ).json()["id"]
    r = client.post(
        f"/api/v1/records/{a}/links", json={"to_record": b, "relationship": "mortgage"},
        headers=u["headers"],
    )
    assert r.status_code == 201
    la = client.get(f"/api/v1/records/{a}/links", headers=u["headers"]).json()
    lb = client.get(f"/api/v1/records/{b}/links", headers=u["headers"]).json()
    assert any(x["to_record"] == b for x in la)
    # Links are directional but visible from both ends.
    assert any(x["from_record"] == a and x["to_record"] == b for x in lb)
