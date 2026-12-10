"""Reference partner client: seal fields and files on the partner side and
deliver them (ADR-017 slice 1).

    pip install cryptography httpx
    export TIJORI_PARTNER_KEY=tpk_...

    # Ask the customer to connect (they accept in Tijori → Partners)
    python tools/partner_send.py connect https://staging.tijori.in TJ-ABCDE-12345

    # List the category and sub-type codes you may use (ADR-021)
    python tools/partner_send.py categories https://staging.tijori.in

    # Send details and files (codes: Income tax → Income Tax Return)
    python tools/partner_send.py send https://staging.tijori.in TJ-ABCDE-12345 0019 \
        0019-00001 "ITR FY 2025-26" \
        "Assessment year=2026-27" "Acknowledgement no.=123456789012345" \
        --file itr-v.pdf --file computation.pdf

Envelope v2 (must match the app's CryptoService exactly):
  per value (a field, a file name, a file content):
    dek          = 32 random bytes
    content      = AES-256-GCM(dek, nonce12, data, aad="tijori-v2|data|<context>")
                   -> ct || tag
    eph          = fresh X25519 key pair (the partner has no registered key)
    kek          = HKDF-SHA256(X25519(eph, recipient), salt=b"tijori",
                               info=b"tijori-dek-wrap-v2", 32)
    wrapped_dek  = 0x02 || eph_public(32) || wnonce(12) ||
                   AES-256-GCM(kek, wnonce, dek,
                     aad="tijori-v2|wrap|<context>|from:<eph b64>|to:<recipient b64>")
  contexts (each part URI-encoded):
    field        dlv:<delivery id>|fld:<field key>
    file name    dlv:<delivery id>|file:<file id>|name
    file content dlv:<delivery id>|file:<file id>|content
  ids are 32 lower-case hex characters chosen by the partner. All values
  base64 (standard alphabet, padded). Fields carry key_version 2.

The plaintext never leaves the partner's process unencrypted.
"""
from __future__ import annotations

import base64
import mimetypes
import os
import sys
import uuid
from pathlib import Path
from urllib.parse import quote

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _e(part: str) -> str:
    # Same as Dart's Uri.encodeComponent for the characters ids and field
    # names use.
    return quote(part, safe="!'()*-._~")


def field_context(delivery_id: str, field_key: str) -> str:
    return f"dlv:{_e(delivery_id)}|fld:{_e(field_key)}"


def file_context(delivery_id: str, file_id: str, part: str) -> str:
    return f"dlv:{_e(delivery_id)}|file:{_e(file_id)}|{_e(part)}"


def seal_v2(
    data: bytes,
    context: str,
    recipient_public: bytes,
    *,
    ephemeral_seed: bytes | None = None,
    dek: bytes | None = None,
    nonce: bytes | None = None,
    wrap_nonce: bytes | None = None,
) -> dict:
    """One value sealed with envelope v2. The keyword arguments exist only
    so test vectors can be reproduced; leave them out in real use."""
    dek = dek or AESGCM.generate_key(bit_length=256)
    nonce = nonce or os.urandom(12)
    ciphertext = AESGCM(dek).encrypt(nonce, data, f"tijori-v2|data|{context}".encode())

    eph = (X25519PrivateKey.from_private_bytes(ephemeral_seed) if ephemeral_seed
           else X25519PrivateKey.generate())
    eph_public = eph.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    shared = eph.exchange(X25519PublicKey.from_public_bytes(recipient_public))
    kek = HKDF(
        algorithm=hashes.SHA256(), length=32, salt=b"tijori", info=b"tijori-dek-wrap-v2"
    ).derive(shared)
    wrap_nonce = wrap_nonce or os.urandom(12)
    wrap_aad = (f"tijori-v2|wrap|{context}|from:{_b64(eph_public)}"
                f"|to:{_b64(recipient_public)}").encode()
    wrapped = AESGCM(kek).encrypt(wrap_nonce, dek, wrap_aad)
    return {
        "ciphertext": _b64(ciphertext),
        "nonce": _b64(nonce),
        "wrapped_dek": _b64(bytes([2]) + eph_public + wrap_nonce + wrapped),
    }


def seal_field(delivery_id: str, field_key: str, value: str, recipient_public: bytes) -> dict:
    sealed = seal_v2(value.encode(), field_context(delivery_id, field_key), recipient_public)
    return {"field_key": field_key, **sealed, "key_version": 2}


def seal_file(
    delivery_id: str, name: str, data: bytes, mime_type: str, recipient_public: bytes
) -> dict:
    file_id = uuid.uuid4().hex
    return {
        "id": file_id,
        "kind": "document",
        "mime_type": mime_type,
        "size_bytes": len(data),
        "name": seal_v2(name.encode(), file_context(delivery_id, file_id, "name"),
                        recipient_public),
        "content": seal_v2(data, file_context(delivery_id, file_id, "content"),
                           recipient_public),
    }


def _client(base: str):
    import httpx  # noqa: PLC0415

    headers = {"X-Tijori-Partner-Key": os.environ["TIJORI_PARTNER_KEY"]}
    return httpx.Client(base_url=f"{base}/api/v1", headers=headers, timeout=60)


def connect(base: str, tijori_id: str) -> int:
    with _client(base) as client:
        r = client.post("/partner/connections", json={"tijori_id": tijori_id})
        r.raise_for_status()
        print(r.json())
    return 0


def categories(base: str) -> int:
    with _client(base) as client:
        r = client.get("/partner/categories")
        r.raise_for_status()
        for c in r.json():
            print(f"{c['code']}  {c['name']}")
            for s in c["subtypes"]:
                print(f"  {s['code']}  {s['name']}")
    return 0


def send(base: str, tijori_id: str, category_code: str, subtype_code: str, title: str,
         pairs: list[str], files: list[str]) -> int:
    delivery_id = uuid.uuid4().hex
    with _client(base) as client:
        key = client.get(f"/partner/recipients/{tijori_id}/key")
        key.raise_for_status()
        recipient_public = base64.b64decode(key.json()["public_key"])
        fields = [seal_field(delivery_id, k, v, recipient_public)
                  for k, v in (p.split("=", 1) for p in pairs)]
        r = client.post(
            "/partner/deliveries",
            json={
                "id": delivery_id,
                "tijori_id": tijori_id,
                "category_code": category_code,
                "subtype_code": subtype_code,
                "title_meta": title,
                "fields": fields,
                "files_expected": len(files),
            },
            # Reuse the same key when retrying so the user never gets duplicates.
            headers={"Idempotency-Key": delivery_id},
        )
        r.raise_for_status()
        for path in files:
            p = Path(path)
            mime = mimetypes.guess_type(p.name)[0] or "application/pdf"
            body = seal_file(delivery_id, p.name, p.read_bytes(), mime, recipient_public)
            f = client.post(f"/partner/deliveries/{delivery_id}/files", json=body)
            f.raise_for_status()
            r = f
        print(r.json())
    return 0


def main(argv: list[str]) -> int:
    if len(argv) >= 3 and argv[0] == "connect":
        return connect(argv[1], argv[2])
    if len(argv) >= 2 and argv[0] == "categories":
        return categories(argv[1])
    if len(argv) >= 6 and argv[0] == "send":
        rest = argv[1:]
        files = [rest[i + 1] for i, a in enumerate(rest) if a == "--file" and i + 1 < len(rest)]
        plain = [a for i, a in enumerate(rest)
                 if a != "--file" and (i == 0 or rest[i - 1] != "--file")]
        base, tijori_id, category_code, subtype_code, title, *pairs = plain
        return send(base, tijori_id, category_code, subtype_code, title, pairs, files)
    print(__doc__)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
