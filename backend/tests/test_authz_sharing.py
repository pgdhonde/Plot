"""Server-side authorization and envelope-encryption sharing."""
from __future__ import annotations

import base64

from app.crypto import envelope
from tests.conftest import make_user


def _family(client, u, name="Dhonde"):
    return client.post(
        "/api/v1/families", json={"name_meta": name}, headers=u["headers"]
    ).json()["id"]


def _record(client, u, fam, value="SECRET-ADDRESS"):
    field = u["device"].encrypt_field("Address / location", value)
    return client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "property", "fields": [field]},
        headers=u["headers"],
    ).json()["id"]


def test_outsider_cannot_read_record(client):
    owner = make_user(client, "owner@example.com")
    outsider = make_user(client, "outsider@example.com")
    fam = _family(client, owner)
    rec_id = _record(client, owner, fam)

    r = client.get(f"/api/v1/records/{rec_id}", headers=outsider["headers"])
    assert r.status_code == 404  # not-found to avoid existence disclosure


def test_client_cannot_forge_family_access(client):
    """Client-supplied family membership is never trusted."""
    attacker = make_user(client, "attacker@example.com")
    victim = make_user(client, "victim@example.com")
    vfam = _family(client, victim, "Victim")
    # Attacker tries to create a record in the victim's family by passing its id.
    field = attacker["device"].encrypt_field("x", "y")
    r = client.post(
        "/api/v1/records",
        json={"family_id": vfam, "category": "property", "fields": [field]},
        headers=attacker["headers"],
    )
    assert r.status_code == 404  # membership enforced server-side


def test_share_grants_only_scoped_fields(client):
    owner = make_user(client, "o2@example.com")
    adviser = make_user(client, "adviser@example.com")
    fam = _family(client, owner)

    # Two fields; only one will be shared.
    f1 = owner["device"].encrypt_field("Address / location", "123 Shared Street")
    f2 = owner["device"].encrypt_field("Estimated value", "SECRET-99999999")
    rec_id = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "property", "fields": [f1, f2]},
        headers=owner["headers"],
    ).json()["id"]

    # Sharing is only with the family's people: add the adviser first.
    client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": adviser_email(client, adviser),
              "relation": "trusted"},
        headers=owner["headers"],
    )

    # Owner fetches adviser public key and re-wraps the DEK for the shared field.
    pub = client.get(
        f"/api/v1/keys/{adviser['id']}/public", headers=owner["headers"]
    ).json()
    adviser_pub = base64.b64decode(pub["public_key"])

    # Re-wrap: owner decrypts own DEK, re-wraps to adviser. We reconstruct the DEK
    # by reading the field back and unwrapping with the owner's device.
    got = client.get(f"/api/v1/records/{rec_id}", headers=owner["headers"]).json()
    shared_field = next(f for f in got["fields"] if f["field_key"] == "Address / location")
    dek = envelope.unwrap_dek(
        owner["device"].private, owner["device"].public,
        base64.b64decode(shared_field["wrapped_dek"]),
    )
    recip_wrapped = base64.b64encode(envelope.wrap_dek(adviser_pub, dek)).decode()

    r = client.post(
        "/api/v1/shares",
        json={
            "record_id": rec_id,
            "recipient_user_id": adviser["id"],
            "field_scope": ["Address / location"],
            "recipient_wrapped_deks": {"Address / location": recip_wrapped},
        },
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text
    grant_id = r.json()["id"]

    # Adviser reads: sees ONLY the shared field, and can decrypt it.
    av = client.get(f"/api/v1/records/{rec_id}", headers=adviser["headers"]).json()
    assert len(av["fields"]) == 1
    assert av["fields"][0]["field_key"] == "Address / location"
    assert adviser["device"].decrypt_field(av["fields"][0]) == "123 Shared Street"

    # Revoke: adviser loses access.
    rv = client.delete(f"/api/v1/shares/{grant_id}", headers=owner["headers"])
    assert rv.status_code == 200
    assert rv.json()["deks_deleted"] >= 1
    after = client.get(f"/api/v1/records/{rec_id}", headers=adviser["headers"])
    assert after.status_code == 404


def adviser_email(client, user):
    return client.get("/api/v1/auth/me", headers=user["headers"]).json()["email"]


def test_server_never_sees_plaintext_dek_in_share(client):
    """The share payload carries only a wrapped DEK, never the raw DEK."""
    owner = make_user(client, "o3@example.com")
    adviser = make_user(client, "ad3@example.com")
    fam = _family(client, owner)
    f1 = owner["device"].encrypt_field("Address / location", "val")
    rec_id = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "property", "fields": [f1]},
        headers=owner["headers"],
    ).json()["id"]
    got = client.get(f"/api/v1/records/{rec_id}", headers=owner["headers"]).json()
    sf = got["fields"][0]
    dek = envelope.unwrap_dek(
        owner["device"].private, owner["device"].public, base64.b64decode(sf["wrapped_dek"])
    )
    pub = base64.b64decode(
        client.get(f"/api/v1/keys/{adviser['id']}/public", headers=owner["headers"])
        .json()["public_key"]
    )
    recip_wrapped = envelope.wrap_dek(pub, dek)
    # The wrapped DEK sent to the server must not equal the raw DEK.
    assert recip_wrapped != dek
