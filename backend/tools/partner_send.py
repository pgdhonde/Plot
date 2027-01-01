"""Reference partner client: seal fields and files on the partner side and
deliver them (ADR-017 slice 1).

    pip install cryptography httpx
    export TIJORI_PARTNER_KEY=tpk_...

    # Ask the customer to connect (they accept in Tijori → Partners)
    python tools/partner_send.py connect https://staging.tijori.in TJ-ABCDE-12345

    # List the category and sub-type codes you may use (ADR-021)
    python tools/partner_send.py categories https://staging.tijori.in

    # Send details and files (codes: Income tax → Income Tax Return).
    # Files over 10 MB (up to 200 MB) are sent in chunks (stream-v1, ADR-023
    # Addendum B); declare stream-v1 first with "capabilities --stream".
    python tools/partner_send.py send https://staging.tijori.in TJ-ABCDE-12345 0019 \
        0019-00001 "ITR FY 2025-26" \
        "Assessment year=2026-27" "Acknowledgement no.=123456789012345" \
        --file itr-v.pdf --file computation.pdf

    # Say your software reads large files (stream-v1, ADR-023), or show it
    python tools/partner_send.py capabilities https://staging.tijori.in --stream
    python tools/partner_send.py capabilities https://staging.tijori.in

    # Download and open a share customers sent you, large files included.
    # FIRM_KEY_FILE holds your firm private key (32 bytes, raw or hex); it is
    # only read here, never sent. Behind a portal, add --key-id <staff key id>.
    python tools/partner_send.py fetch-share https://staging.tijori.in <share id> \
        FIRM_KEY_FILE --out ./received

    # Write the published large-file test values as chunk files, to test
    # your own code against (see PARTNER_API.md, "Large files"): files
    # customers share with you, and files you deliver to customers.
    python tools/partner_send.py test-chunks ./stream-test
    python tools/partner_send.py delivery-test-chunks ./delivery-stream-test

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


# ---------------------------------------------------------------------------
# Reading what customers share with your firm (ADR-017 slice 3, ADR-023 A2)
# ---------------------------------------------------------------------------


def share_context(share_id: str, file_id: str, part: str) -> str:
    return f"shr:{_e(share_id)}|file:{_e(file_id)}|{_e(part)}"


def _public(private: X25519PrivateKey) -> bytes:
    return private.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def unwrap_v2(wrapped_b64: str, context: str, private: X25519PrivateKey,
              expected_sender: bytes) -> bytes:
    """The DEK inside an envelope v2 wrap sealed to [private], checking that
    the customer's account key sent it. Raises InvalidTag if it was moved
    from another place or tampered with."""
    raw = base64.b64decode(wrapped_b64)
    if len(raw) != 93 or raw[0] != 2:
        raise ValueError("not an envelope v2 wrap")
    sender, wnonce, body = raw[1:33], raw[33:45], raw[45:]
    if sender != expected_sender:
        raise ValueError("sealed by someone other than this customer")
    shared = private.exchange(X25519PublicKey.from_public_bytes(sender))
    kek = HKDF(
        algorithm=hashes.SHA256(), length=32, salt=b"tijori", info=b"tijori-dek-wrap-v2"
    ).derive(shared)
    aad = (f"tijori-v2|wrap|{context}|from:{_b64(sender)}"
           f"|to:{_b64(_public(private))}").encode()
    return AESGCM(kek).decrypt(wnonce, body, aad)


def _wrapped(sealed: dict, key_id: str | None) -> str:
    """A firm's own wrap, or, behind a portal, this staff key's wrap."""
    if sealed.get("wraps"):
        if key_id is None:
            raise ValueError("this share is sealed to staff keys: give --key-id")
        return next(w["wrapped_dek"] for w in sealed["wraps"] if w["key_id"] == key_id)
    return sealed["wrapped_dek"]


def open_v2(sealed: dict, context: str, private: X25519PrivateKey, expected_sender: bytes,
            key_id: str | None = None) -> bytes:
    dek = unwrap_v2(_wrapped(sealed, key_id), context, private, expected_sender)
    return AESGCM(dek).decrypt(base64.b64decode(sealed["nonce"]),
                               base64.b64decode(sealed["ciphertext"]),
                               f"tijori-v2|data|{context}".encode())


def _safe_name(name: str) -> str:
    keep = "".join(c if c.isalnum() or c in " ._-()" else "_" for c in name).strip()
    return keep[:120] or "file"


def read_private_key(key_file: str) -> bytes:
    """The firm's 32-byte X25519 private key from a file: the raw bytes, or
    64 hex characters (spaces and line breaks around them are fine). A raw
    key is never trimmed: its first or last byte may look like a space."""
    data = Path(key_file).read_bytes()
    if len(data) == 32:
        return data
    text = data.strip()
    if len(text) == 64:
        try:
            return bytes.fromhex(text.decode("ascii"))
        except (UnicodeDecodeError, ValueError):
            pass
    raise ValueError("the key file must hold the 32-byte private key, raw or as 64 hex characters")


def fetch_share(base: str, share_id: str, key_file: str, out: str,
                key_id: str | None = None) -> int:
    """Download a share and open everything in it on this machine. A large
    file is written to a temporary file chunk by chunk and kept only when
    every chunk opened and the last one opened as the last."""
    sys.path.insert(0, str(Path(__file__).parent))
    import stream_v1  # noqa: PLC0415

    private = X25519PrivateKey.from_private_bytes(read_private_key(key_file))
    folder = Path(out)
    folder.mkdir(parents=True, exist_ok=True)
    with _client(base) as client:
        r = client.get(f"/partner/shares/{share_id}")
        r.raise_for_status()
        share = r.json()
        sender = base64.b64decode(share["customer_public_key"])
        for f in share["fields"]:
            value = open_v2(f, f"shr:{_e(share_id)}|fld:{_e(f['field_key'])}", private,
                            sender, key_id)
            print(f"{f['field_key']}: {value.decode()}")
        for f in share["files"]:
            fid = f["id"]
            name = _safe_name(open_v2(f["name"], share_context(share_id, fid, "name"),
                                      private, sender, key_id).decode())
            target = folder / name
            context = share_context(share_id, fid, "content")
            if f.get("content_format", "whole-v1") == "whole-v1":
                c = client.get(f"/partner/shares/{share_id}/files/{fid}")
                c.raise_for_status()
                target.write_bytes(open_v2(c.json()["content"], context, private, sender,
                                           key_id))
            else:
                dek = unwrap_v2(_wrapped(f["content_key"], key_id), context, private, sender)
                header = base64.b64decode(f["stream_header"])
                partial = target.with_name(target.name + ".part")
                try:
                    with partial.open("wb") as w:
                        for piece in stream_v1.open_stream_chunks(
                                dek, context, header,
                                (_chunk(client, share_id, fid, i)
                                 for i in range(f["chunk_count"])),
                                f["chunk_count"]):
                            w.write(piece)
                    partial.replace(target)
                except BaseException:
                    # Never keep part of a file (PARTNER_API.md, "Large files").
                    partial.unlink(missing_ok=True)
                    raise
            print(f"{target}  ({f['size_bytes']} bytes, {f.get('content_format', 'whole-v1')})")
    return 0


def _chunk(client, share_id: str, file_id: str, index: int) -> bytes:
    import time  # noqa: PLC0415

    for attempt in range(6):
        r = client.get(f"/partner/shares/{share_id}/files/{file_id}/chunks/{index}")
        if r.status_code == 429 or r.status_code >= 500:
            time.sleep(float(r.headers.get("Retry-After", 2 ** attempt)))
            continue
        r.raise_for_status()
        return r.content
    r.raise_for_status()
    return r.content


# ---------------------------------------------------------------------------
# Sending large files into a customer's inbox (ADR-023 Addendum B)
# ---------------------------------------------------------------------------

WHOLE_FILE_LIMIT = 10 * 1024 * 1024


def seal_file_stream(delivery_id: str, name: str, data: bytes, mime_type: str,
                     recipient_public: bytes) -> tuple[dict, list[bytes]]:
    """A file sealed in chunks to the customer: the start body and the
    sealed chunks. A fresh file key, wrapped to the customer under the
    file's content context, exactly like a whole file's."""
    sys.path.insert(0, str(Path(__file__).parent))
    import stream_v1  # noqa: PLC0415

    file_id = uuid.uuid4().hex
    context = file_context(delivery_id, file_id, "content")
    dek = AESGCM.generate_key(bit_length=256)
    header, chunks = stream_v1.seal_stream(dek, context, data)
    body = {
        "id": file_id,
        "kind": "document",
        "mime_type": mime_type,
        "size_bytes": len(data),
        "name": seal_v2(name.encode(), file_context(delivery_id, file_id, "name"),
                        recipient_public),
        "content_wrapped_dek": seal_v2(b"", context, recipient_public, dek=dek)["wrapped_dek"],
        "stream_header": _b64(header),
        "chunk_size": stream_v1.CHUNK_SIZE,
    }
    return body, chunks


def _retrying(call):
    """Retry a call on 429 and 5xx, waiting as the server asks."""
    import time  # noqa: PLC0415

    for attempt in range(6):
        r = call()
        if r.status_code == 429 and r.json().get("detail") == "daily_limit":
            return r  # today's allowance is used up: waiting minutes won't help
        if r.status_code == 429 or r.status_code >= 500:
            time.sleep(float(r.headers.get("Retry-After", 2 ** attempt)))
            continue
        return r
    return r


def send_file_stream(client, delivery_id: str, body: dict, chunks: list[bytes]):
    """Start (or resume) the upload, send the chunks it doesn't have yet,
    then complete it. Returns the delivery receipt response."""
    base = f"/partner/deliveries/{delivery_id}/files/uploads"
    start = _retrying(lambda: client.post(base, json=body))
    start.raise_for_status()
    have = set(start.json()["received"])
    for i, chunk in enumerate(chunks):
        if i in have:
            continue
        r = _retrying(lambda i=i, chunk=chunk: client.put(
            f"{base}/{body['id']}/chunks/{i}", content=chunk,
            headers={"Content-Type": "application/octet-stream"}))
        r.raise_for_status()
    done = _retrying(lambda: client.post(f"{base}/{body['id']}/complete"))
    done.raise_for_status()
    return done


def capabilities(base: str, stream: bool) -> int:
    with _client(base) as client:
        if stream:
            r = client.put("/partner/capabilities",
                           json={"file_formats": ["whole-v1", "stream-v1"]})
        else:
            r = client.get("/partner/capabilities")
        r.raise_for_status()
        print(r.json())
    return 0


# ---------------------------------------------------------------------------
# Published test values for large shared files (PARTNER_API.md)
# ---------------------------------------------------------------------------

# The same keys as the other sharing test values.
TEST_FIRM_PRIVATE = bytes(range(0x64, 0x84))
TEST_CUSTOMER_PRIVATE = bytes([0x11]) * 32
TEST_SHARE_ID = "fedcba9876543210fedcba9876543210"
TEST_FILE_ID = "0123456789abcdef0123456789abcdef"
TEST_DEK = bytes([0x08]) * 32
TEST_WRAP_NONCE = bytes([0x0A]) * 12
TEST_SALT = bytes([0x0C]) * 32
TEST_PREFIX = bytes([0x0D]) * 7
TEST_SIZES = (13, 2 * (1 << 20) + 100)


def vector_plain(size: int) -> bytes:
    """Plain byte i = (i * 7 + 3) & 0xFF, as in the other stream test values."""
    return bytes(((i * 7 + 3) & 0xFF) for i in range(size))


def share_test_values() -> dict:
    """The large-file test values: a file shared to the firm test key. Small
    chunks are given in full; 1 MiB chunks by their SHA-256 (write them with
    `test-chunks`)."""
    import hashlib  # noqa: PLC0415

    sys.path.insert(0, str(Path(__file__).parent))
    import stream_v1  # noqa: PLC0415

    firm_public = _public(X25519PrivateKey.from_private_bytes(TEST_FIRM_PRIVATE))
    context = share_context(TEST_SHARE_ID, TEST_FILE_ID, "content")
    wrapped = seal_v2(b"", context, firm_public, ephemeral_seed=TEST_CUSTOMER_PRIVATE,
                      dek=TEST_DEK, nonce=bytes(12), wrap_nonce=TEST_WRAP_NONCE)["wrapped_dek"]
    cases = []
    for size in TEST_SIZES:
        header, chunks = stream_v1.seal_stream(TEST_DEK, context, vector_plain(size),
                                               salt=TEST_SALT, prefix=TEST_PREFIX)
        case = {
            "size": size,
            "chunk_count": len(chunks),
            "chunk_lengths": [len(c) for c in chunks],
            "chunk_sha256": [hashlib.sha256(c).hexdigest() for c in chunks],
            "plain_sha256": hashlib.sha256(vector_plain(size)).hexdigest(),
        }
        if size < 1024:
            case["chunks_b64"] = [_b64(c) for c in chunks]
        cases.append(case)
    return {
        "about": ("Large shared file test values (ADR-023 Addendum A2, PARTNER_API.md "
                  "'Large files'). Plain byte i = (i*7+3) & 0xFF. Made by "
                  "tools/partner_send.py share_test_values(); checked by "
                  "tests/test_partner_stream_vectors.py and "
                  "mobile/test/partners_stream_shares_test.dart."),
        "firm_private_key_hex": TEST_FIRM_PRIVATE.hex(),
        "firm_public_key": _b64(firm_public),
        "customer_public_key": _b64(_public(
            X25519PrivateKey.from_private_bytes(TEST_CUSTOMER_PRIVATE))),
        "share_id": TEST_SHARE_ID,
        "file_id": TEST_FILE_ID,
        "context": context,
        "content_key": {"wrapped_dek": wrapped},
        "dek_hex": TEST_DEK.hex(),
        "stream_header": _b64(header),
        "cases": cases,
        "must_fail": [
            "chunks 0 and 1 swapped",
            "the last chunk left out",
            "the context with another file id",
            "the last chunk opened without the last flag",
        ],
    }


TEST_DELIVERY_ID = "abcdef0123456789abcdef0123456789"
# The firm's one-off sending key for the delivery test values (a firm makes
# a fresh one for every value; fixed here so the values can be reproduced).
TEST_SENDER_SEED = bytes([0x21]) * 32


def delivery_test_values() -> dict:
    """The large delivered file test values: a file a firm sends in chunks
    to the customer test key (ADR-023 Addendum B)."""
    import hashlib  # noqa: PLC0415

    sys.path.insert(0, str(Path(__file__).parent))
    import stream_v1  # noqa: PLC0415

    customer = X25519PrivateKey.from_private_bytes(TEST_CUSTOMER_PRIVATE)
    context = file_context(TEST_DELIVERY_ID, TEST_FILE_ID, "content")
    wrapped = seal_v2(b"", context, _public(customer), ephemeral_seed=TEST_SENDER_SEED,
                      dek=TEST_DEK, nonce=bytes(12), wrap_nonce=TEST_WRAP_NONCE)["wrapped_dek"]
    cases = []
    for size in TEST_SIZES:
        header, chunks = stream_v1.seal_stream(TEST_DEK, context, vector_plain(size),
                                               salt=TEST_SALT, prefix=TEST_PREFIX)
        case = {
            "size": size,
            "chunk_count": len(chunks),
            "chunk_lengths": [len(c) for c in chunks],
            "chunk_sha256": [hashlib.sha256(c).hexdigest() for c in chunks],
            "plain_sha256": hashlib.sha256(vector_plain(size)).hexdigest(),
        }
        if size < 1024:
            case["chunks_b64"] = [_b64(c) for c in chunks]
        cases.append(case)
    return {
        "about": ("Large delivered file test values (ADR-023 Addendum B, PARTNER_API.md "
                  "'Large deliveries'). Plain byte i = (i*7+3) & 0xFF. Made by "
                  "tools/partner_send.py delivery_test_values(); checked by "
                  "tests/test_delivery_stream_vectors.py and "
                  "mobile/test/inbox_stream_files_test.dart."),
        "customer_private_key_hex": TEST_CUSTOMER_PRIVATE.hex(),
        "customer_public_key": _b64(_public(customer)),
        "sender_public_key": _b64(_public(X25519PrivateKey.from_private_bytes(
            TEST_SENDER_SEED))),
        "delivery_id": TEST_DELIVERY_ID,
        "file_id": TEST_FILE_ID,
        "context": context,
        "content_wrapped_dek": wrapped,
        "dek_hex": TEST_DEK.hex(),
        "stream_header": _b64(header),
        "cases": cases,
        "must_fail": [
            "chunks 0 and 1 swapped",
            "the last chunk left out",
            "the context with another file id",
            "the last chunk opened without the last flag",
        ],
    }


def write_delivery_test_chunks(out: str) -> int:
    """Write each delivery test case's sealed chunks as files."""
    sys.path.insert(0, str(Path(__file__).parent))
    import stream_v1  # noqa: PLC0415

    values = delivery_test_values()
    for case in values["cases"]:
        _, chunks = stream_v1.seal_stream(TEST_DEK, values["context"], vector_plain(case["size"]),
                                          salt=TEST_SALT, prefix=TEST_PREFIX)
        folder = Path(out) / f"case{case['size']}"
        folder.mkdir(parents=True, exist_ok=True)
        for i, c in enumerate(chunks):
            (folder / f"{i}.bin").write_bytes(c)
    (Path(out) / "values.json").write_text(json_dumps(values))
    print(f"wrote {out}")
    return 0


def write_test_chunks(out: str) -> int:
    """Write each test case's sealed chunks as files (case<size>/<n>.bin)."""
    sys.path.insert(0, str(Path(__file__).parent))
    import stream_v1  # noqa: PLC0415

    values = share_test_values()
    for case in values["cases"]:
        _, chunks = stream_v1.seal_stream(TEST_DEK, values["context"], vector_plain(case["size"]),
                                          salt=TEST_SALT, prefix=TEST_PREFIX)
        folder = Path(out) / f"case{case['size']}"
        folder.mkdir(parents=True, exist_ok=True)
        for i, c in enumerate(chunks):
            (folder / f"{i}.bin").write_bytes(c)
    (Path(out) / "values.json").write_text(json_dumps(values))
    print(f"wrote {out}")
    return 0


def json_dumps(value) -> str:
    import json  # noqa: PLC0415

    return json.dumps(value, indent=2) + "\n"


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
            data = p.read_bytes()
            if len(data) > WHOLE_FILE_LIMIT:
                body, chunks = seal_file_stream(delivery_id, p.name, data, mime,
                                                recipient_public)
                r = send_file_stream(client, delivery_id, body, chunks)
                continue
            body = seal_file(delivery_id, p.name, data, mime, recipient_public)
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
    if len(argv) >= 2 and argv[0] == "capabilities":
        return capabilities(argv[1], "--stream" in argv[2:])
    if len(argv) >= 4 and argv[0] == "fetch-share":
        rest = argv[1:]
        opts = {rest[i]: rest[i + 1] for i in range(len(rest) - 1)
                if rest[i] in ("--out", "--key-id")}
        base, share_id, key_file = rest[:3]
        return fetch_share(base, share_id, key_file, opts.get("--out", "."),
                           opts.get("--key-id"))
    if len(argv) >= 2 and argv[0] == "test-chunks":
        return write_test_chunks(argv[1])
    if len(argv) >= 2 and argv[0] == "delivery-test-chunks":
        return write_delivery_test_chunks(argv[1])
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
