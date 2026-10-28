"""ADR-005 F2: an independent implementation of envelope v2 opens a value the
app sealed (mobile/test/envelope_v2_test.dart keeps the same vector). If the
app's format drifts from the documented one, one side of this pair fails.

    wrapped DEK  0x02 | sender pub (32) | nonce (12) | DEK ct (32) | tag (16)
                 KEK = HKDF-SHA256(X25519, salt "tijori", info "tijori-dek-wrap-v2")
                 AAD "tijori-v2|wrap|<context>|from:<sender b64>|to:<recipient b64>"
    content      AES-256-GCM, AAD "tijori-v2|data|<context>"
    context      "rec:<record id>|fld:<field name>", parts URI-encoded
"""
from __future__ import annotations

import base64
from urllib.parse import quote

import pytest
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

# Sealed by the app (CryptoService.encryptField) with the keys below.
SENDER_SEED = bytes(range(1, 33))
READER_SEED = bytes(range(100, 132))
RECORD_ID = "0123456789abcdef0123456789abcdef"
FIELD = {
    "field_key": "Policy number",
    "ciphertext": "DvdQE/zVCWNyVvBFdjwYd4AgR81iyTeCTQ3LL9I=",
    "nonce": "wksNW14lGYcsAaIM",
    "wrapped_dek": "AgejfLwUIJPIt1XcGxDobLQmN0rRaqhT7QvfwLK4bRx8KcMwb7FOoGDSjXBaOzRs1Zv"
                   "OzR87s1k27KKWVt1Tylm7kqH70yN101wVEcSiFVWOWw0V53DZ5WthKlZk",
    "key_version": 2,
}


def _pub(seed: bytes) -> bytes:
    return X25519PrivateKey.from_private_bytes(seed).public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def _context(record_id: str, field_key: str) -> str:
    return f"rec:{quote(record_id, safe='')}|fld:{quote(field_key, safe='')}"


def open_field(field: dict, record_id: str, reader_seed: bytes) -> str:
    raw = base64.b64decode(field["wrapped_dek"])
    assert len(raw) == 93 and raw[0] == 2
    sender, nonce, sealed_dek = raw[1:33], raw[33:45], raw[45:]
    reader = X25519PrivateKey.from_private_bytes(reader_seed)
    shared = reader.exchange(X25519PublicKey.from_public_bytes(sender))
    kek = HKDF(algorithm=hashes.SHA256(), length=32, salt=b"tijori",
               info=b"tijori-dek-wrap-v2").derive(shared)
    context = _context(record_id, field["field_key"])
    wrap_aad = (f"tijori-v2|wrap|{context}|from:{base64.b64encode(sender).decode()}"
                f"|to:{base64.b64encode(_pub(reader_seed)).decode()}").encode()
    dek = AESGCM(kek).decrypt(nonce, sealed_dek, wrap_aad)
    data = AESGCM(dek).decrypt(base64.b64decode(field["nonce"]),
                               base64.b64decode(field["ciphertext"]),
                               f"tijori-v2|data|{context}".encode())
    return data.decode()


def test_app_sealed_value_opens_with_the_documented_construction():
    assert open_field(FIELD, RECORD_ID, READER_SEED) == "POL-998877-ZX"


def test_the_wrong_place_does_not_open():
    with pytest.raises(InvalidTag):
        open_field({**FIELD, "field_key": "Nominee"}, RECORD_ID, READER_SEED)
    with pytest.raises(InvalidTag):
        open_field(FIELD, "f" * 32, READER_SEED)
