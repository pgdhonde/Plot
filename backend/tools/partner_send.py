"""Reference partner client: seal fields on the vendor side and deliver them.

    pip install cryptography httpx
    export TIJORI_PARTNER_KEY=tpk_...
    python tools/partner_send.py https://api.tijori.ai TJ-ABCDE-12345 legal \
        "Property documents" "Sale deed - Flat 1203" \
        "Document name=Sale deed" "Registry reference=MUM/2026/88231"

Envelope (must match the app's CryptoService exactly):
  per field:
    dek          = 32 random bytes
    ciphertext   = AES-256-GCM(dek, nonce12, utf8(value))   -> ct || tag
    shared       = X25519(ephemeral_private, recipient_public)
    kek          = HKDF-SHA256(shared, salt=b"tijori", info=b"tijori-dek-wrap-v1", 32)
    wrapped_dek  = ephemeral_public(32) || wnonce(12) || AES-256-GCM(kek, wnonce, dek)
  all values base64 (standard alphabet, padded).

The plaintext never leaves the vendor's process unencrypted.
"""
from __future__ import annotations

import base64
import os
import sys
import uuid

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def seal_field(field_key: str, value: str, recipient_public: bytes) -> dict:
    dek = AESGCM.generate_key(bit_length=256)
    nonce = os.urandom(12)
    ciphertext = AESGCM(dek).encrypt(nonce, value.encode(), None)

    ephemeral = X25519PrivateKey.generate()
    shared = ephemeral.exchange(X25519PublicKey.from_public_bytes(recipient_public))
    kek = HKDF(
        algorithm=hashes.SHA256(), length=32, salt=b"tijori", info=b"tijori-dek-wrap-v1"
    ).derive(shared)
    wnonce = os.urandom(12)
    wrapped = AESGCM(kek).encrypt(wnonce, dek, None)
    ephemeral_public = ephemeral.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw
    )
    return {
        "field_key": field_key,
        "ciphertext": _b64(ciphertext),
        "nonce": _b64(nonce),
        "wrapped_dek": _b64(ephemeral_public + wnonce + wrapped),
        "key_version": 1,
    }


def main(argv: list[str]) -> int:
    import httpx

    if len(argv) < 6:
        print(__doc__)
        return 2
    base, tijori_id, category, subtype, title, *pairs = argv
    headers = {"X-Tijori-Partner-Key": os.environ["TIJORI_PARTNER_KEY"]}
    with httpx.Client(base_url=f"{base}/api/v1", headers=headers, timeout=15) as client:
        key = client.get(f"/partner/recipients/{tijori_id}/key")
        key.raise_for_status()
        recipient_public = base64.b64decode(key.json()["public_key"])
        fields = [seal_field(k, v, recipient_public) for k, v in (p.split("=", 1) for p in pairs)]
        r = client.post(
            "/partner/deliveries",
            json={
                "tijori_id": tijori_id,
                "category": category,
                "subtype_meta": subtype,
                "title_meta": title,
                "fields": fields,
            },
            # Reuse the same key when retrying so the user never gets duplicates.
            headers={"Idempotency-Key": str(uuid.uuid4())},
        )
        r.raise_for_status()
        print(r.json())
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
