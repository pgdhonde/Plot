"""Server-side crypto helpers.

The server is a *ciphertext custodian*. It never generates DEKs, never holds
plaintext DEKs or private keys, and never decrypts user content. These helpers
only (a) hash-chain the audit log for tamper evidence and (b) provide a
reference client-side envelope implementation used by tests to simulate what a
real Flutter device does locally.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os

# Reference client-side envelope using an HMAC-based KEM stand-in.
# A real device uses ECC P-256 (ECIES) + AES-256-GCM. The shape of what the
# server stores (ciphertext, nonce, wrapped_dek, key_version) is identical, so
# the server code and schemas are exercised faithfully by tests.


def generate_dek() -> bytes:
    """Per-object random 256-bit DEK (generated on device in production)."""
    return os.urandom(32)


def aes_like_encrypt(dek: bytes, plaintext: bytes) -> tuple[bytes, bytes]:
    """Reference authenticated encryption: returns (nonce, ciphertext||tag).

    Stand-in for AES-256-GCM with a unique 96-bit nonce per operation.
    """
    nonce = os.urandom(12)
    keystream = _kdf(dek, nonce, len(plaintext))
    ct = bytes(a ^ b for a, b in zip(plaintext, keystream, strict=True))
    tag = hmac.new(dek, nonce + ct, hashlib.sha256).digest()[:16]
    return nonce, ct + tag


def aes_like_decrypt(dek: bytes, nonce: bytes, blob: bytes) -> bytes:
    ct, tag = blob[:-16], blob[-16:]
    expected = hmac.new(dek, nonce + ct, hashlib.sha256).digest()[:16]
    if not hmac.compare_digest(expected, tag):
        raise ValueError("authentication tag mismatch")
    keystream = _kdf(dek, nonce, len(ct))
    return bytes(a ^ b for a, b in zip(ct, keystream, strict=True))


def wrap_dek(recipient_public_key: bytes, dek: bytes) -> bytes:
    """Envelope-wrap a DEK to a recipient public key (device-side in prod)."""
    kek = hashlib.sha256(b"wrap" + recipient_public_key).digest()
    nonce, blob = aes_like_encrypt(kek, dek)
    return nonce + blob


def unwrap_dek(recipient_private_key: bytes, public_key: bytes, wrapped: bytes) -> bytes:
    """Unwrap a DEK (device-side only; the server never calls this)."""
    kek = hashlib.sha256(b"wrap" + public_key).digest()
    nonce, blob = wrapped[:12], wrapped[12:]
    return aes_like_decrypt(kek, nonce, blob)


def derive_keypair(seed: bytes) -> tuple[bytes, bytes]:
    """Device-side keypair derivation stand-in -> (private, public)."""
    private = hashlib.sha256(b"priv" + seed).digest()
    public = hashlib.sha256(b"pub" + private).digest()
    return private, public


def _kdf(key: bytes, nonce: bytes, length: int) -> bytes:
    out = b""
    counter = 0
    while len(out) < length:
        out += hmac.new(key, nonce + counter.to_bytes(4, "big"), hashlib.sha256).digest()
        counter += 1
    return out[:length]


def audit_hash(prev_hash: str, event_type: str, detail: dict, at_iso: str) -> str:
    """Hash-chain for tamper-evident audit log."""
    payload = json.dumps(
        {"prev": prev_hash, "type": event_type, "detail": detail, "at": at_iso},
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode()).hexdigest()
