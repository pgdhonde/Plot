"""ADR-017: the reference partner tool seals deliveries with envelope v2,
bound to the delivery and file. mobile/test/partner_envelope_test.dart opens
these same values with the app's code; if either side drifts, one fails."""
from __future__ import annotations

import base64
import sys
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
from partner_send import field_context, file_context, seal_v2  # noqa: E402

RECIPIENT_SEED = bytes(range(100, 132))
DELIVERY = "0123456789abcdef0123456789abcdef"
FILE = "fedcba9876543210fedcba9876543210"


def _recipient_public() -> bytes:
    return X25519PrivateKey.from_private_bytes(RECIPIENT_SEED).public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def _fixed(data: bytes, context: str, i: int) -> dict:
    return seal_v2(data, context, _recipient_public(), ephemeral_seed=bytes([i]) * 32,
                   dek=bytes([i + 1]) * 32, nonce=bytes([i + 2]) * 12,
                   wrap_nonce=bytes([i + 3]) * 12)


def test_contexts_match_the_app():
    assert field_context(DELIVERY, "Acknowledgement no.") == (
        "dlv:0123456789abcdef0123456789abcdef|fld:Acknowledgement%20no.")
    assert file_context(DELIVERY, FILE, "name") == (
        "dlv:0123456789abcdef0123456789abcdef|file:fedcba9876543210fedcba9876543210|name")


def test_tool_reproduces_the_vectors_the_app_opens():
    field = _fixed(b"123456789012345", field_context(DELIVERY, "Acknowledgement no."), 7)
    assert field["ciphertext"] == "Y8/2Qy41+ZK/pI7cSsgBiQTfktmJ+cwBd/dDcqcALQ=="
    assert field["wrapped_dek"].startswith("AhO+T+rq8gTH")
    raw = base64.b64decode(field["wrapped_dek"])
    assert len(raw) == 93 and raw[0] == 2

    content = _fixed(b"%PDF-1.4 test", file_context(DELIVERY, FILE, "content"), 11)
    assert content["ciphertext"] == "HqIUyEO+LFIGzsfMTHOGdqfmFZ5zbAKvXnxK+RY="
