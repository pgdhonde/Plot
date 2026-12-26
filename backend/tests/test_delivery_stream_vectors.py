"""The large delivered file test values published in PARTNER_API.md ("Large
deliveries", ADR-023 Addendum B): the tool still makes exactly the published
values, the customer test key opens them, and every published failing case
fails. The app checks the same file (mobile/test/inbox_stream_files_test.dart)."""
from __future__ import annotations

import base64
import hashlib
import json
import sys
from pathlib import Path

import pytest
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
import partner_send as ps  # noqa: E402
import stream_v1  # noqa: E402

VALUES = json.loads(
    (Path(__file__).parent / "fixtures" / "stream_v1_delivery_vectors.json").read_text())
CUSTOMER = X25519PrivateKey.from_private_bytes(
    bytes.fromhex(VALUES["customer_private_key_hex"]))
SENDER = base64.b64decode(VALUES["sender_public_key"])
HEADER = base64.b64decode(VALUES["stream_header"])


def _chunks(size: int) -> list[bytes]:
    _, chunks = stream_v1.seal_stream(ps.TEST_DEK, VALUES["context"], ps.vector_plain(size),
                                      salt=ps.TEST_SALT, prefix=ps.TEST_PREFIX)
    return chunks


def _dek(context: str | None = None) -> bytes:
    return ps.unwrap_v2(VALUES["content_wrapped_dek"], context or VALUES["context"],
                        CUSTOMER, SENDER)


def test_the_tool_still_makes_the_published_values():
    assert ps.delivery_test_values() == VALUES


def test_same_customer_key_as_the_sharing_values_and_a_delivery_context():
    assert VALUES["customer_public_key"] == "e06Qm75//kTEZaIgA31gjuNYl9Me+XLwf3SJLLD3PxM="
    assert VALUES["context"] == (
        "dlv:abcdef0123456789abcdef0123456789|file:0123456789abcdef0123456789abcdef|content")


@pytest.mark.parametrize("case", VALUES["cases"], ids=lambda c: f"size{c['size']}")
def test_the_customer_key_opens_each_case(case):
    assert _dek().hex() == VALUES["dek_hex"]
    chunks = _chunks(case["size"])
    assert [len(c) for c in chunks] == case["chunk_lengths"]
    assert [hashlib.sha256(c).hexdigest() for c in chunks] == case["chunk_sha256"]
    if "chunks_b64" in case:
        assert [base64.b64encode(c).decode() for c in chunks] == case["chunks_b64"]
    plain = stream_v1.open_stream(_dek(), VALUES["context"], HEADER, chunks)
    assert hashlib.sha256(plain).hexdigest() == case["plain_sha256"]


def test_every_published_failing_case_fails():
    big = next(c for c in VALUES["cases"] if c["chunk_count"] > 2)
    chunks = _chunks(big["size"])
    dek = _dek()
    with pytest.raises(stream_v1.StreamFileError):  # chunks 0 and 1 swapped
        stream_v1.open_stream(dek, VALUES["context"], HEADER, [chunks[1], chunks[0], *chunks[2:]])
    with pytest.raises(stream_v1.StreamFileError):  # the last chunk left out
        list(stream_v1.open_stream_chunks(dek, VALUES["context"], HEADER, chunks[:-1],
                                          big["chunk_count"]))
    other = VALUES["context"].replace("0123456789abcdef", "ffffffffffffffff")
    with pytest.raises(InvalidTag):  # another file id: the key doesn't unwrap
        _dek(other)
    with pytest.raises(stream_v1.StreamFileError):  # same key, another file's context
        stream_v1.open_stream(dek, other, HEADER, chunks)
    with pytest.raises(stream_v1.StreamFileError):  # last chunk without the last flag
        list(stream_v1.open_stream_chunks(dek, VALUES["context"], HEADER, chunks,
                                          big["chunk_count"] + 1))
    assert len(VALUES["must_fail"]) == 4


def test_delivery_test_chunks_writes_what_the_values_describe(tmp_path):
    assert ps.write_delivery_test_chunks(str(tmp_path)) == 0
    for case in VALUES["cases"]:
        folder = tmp_path / f"case{case['size']}"
        got = [(folder / f"{i}.bin").read_bytes() for i in range(case["chunk_count"])]
        assert [hashlib.sha256(c).hexdigest() for c in got] == case["chunk_sha256"]
    assert json.loads((tmp_path / "values.json").read_text()) == VALUES
