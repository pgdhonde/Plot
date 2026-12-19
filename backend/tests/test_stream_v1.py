"""Tijori stream v1 (ADR-023): the Python reference gives the shared test
values (also checked by the app's mobile/test/stream_cipher_test.dart), and
refuses every kind of tampering."""
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
import stream_v1 as s  # noqa: E402

VECTORS = json.loads((Path(__file__).parent / "fixtures" / "stream_v1_vectors.json").read_text())
DEK = bytes.fromhex(VECTORS["dek"])
SALT = bytes.fromhex(VECTORS["salt"])
PREFIX = bytes.fromhex(VECTORS["prefix"])
CTX = VECTORS["context"]


def _plain(n: int) -> bytes:
    return bytes(((i * 7 + 3) & 0xFF) for i in range(n))


@pytest.mark.parametrize("case", VECTORS["cases"], ids=lambda c: f"size{c['size']}")
def test_shared_values(case):
    header, chunks = s.seal_stream(DEK, CTX, _plain(case["size"]), salt=SALT, prefix=PREFIX)
    assert header.hex() == case["header"]
    assert [len(c) for c in chunks] == case["chunk_lengths"]
    assert [hashlib.sha256(c).hexdigest() for c in chunks] == case["chunk_sha256"]
    for i in range(len(chunks)):
        assert s.cipher_chunk_length(case["size"], i) == len(chunks[i])
    assert s.chunk_count(case["size"]) == len(chunks)
    assert s.open_stream(DEK, CTX, header, chunks) == _plain(case["size"])


def _sealed(size: int = 2 * s.CHUNK_SIZE + 5):
    data = _plain(size)
    header, chunks = s.seal_stream(DEK, CTX, data)
    return data, header, chunks


def test_fresh_salt_and_prefix_each_time():
    _, h1, c1 = _sealed(10)
    _, h2, c2 = _sealed(10)
    assert h1 != h2 and c1 != c2


def test_reordered_chunks_fail():
    _, header, chunks = _sealed()
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [chunks[1], chunks[0], chunks[2]])


def test_repeated_chunk_fails():
    _, header, chunks = _sealed()
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [chunks[0], chunks[0], chunks[2]])


def test_cut_short_fails():
    _, header, chunks = _sealed()
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, chunks[:2])


def test_false_count_fails():
    _, header, chunks = _sealed()
    with pytest.raises(s.StreamFileError):
        list(s.open_stream_chunks(DEK, CTX, header, chunks[:2], 2))
    with pytest.raises(s.StreamFileError):
        list(s.open_stream_chunks(DEK, CTX, header, chunks, 4))


def test_extra_chunk_fails():
    _, header, chunks = _sealed()
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [*chunks, chunks[-1]])


def test_chunk_from_another_file_fails():
    _, header, chunks = _sealed()
    _, _, other = _sealed()
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [chunks[0], other[1], chunks[2]])


def test_other_context_fails():
    _, header, chunks = _sealed(100)
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, "rec:r1|att:a2|content", header, chunks)


def test_changed_header_fails():
    _, header, chunks = _sealed(100)
    for pos in (5, 10, 40):
        bad = bytearray(header)
        bad[pos] ^= 1
        with pytest.raises(s.StreamFileError):
            s.open_stream(DEK, CTX, bytes(bad), chunks)


def test_flipped_bit_fails():
    _, header, chunks = _sealed()
    bad = bytearray(chunks[1])
    bad[100] ^= 1
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [chunks[0], bytes(bad), chunks[2]])


def test_wrong_key_fails():
    _, header, chunks = _sealed(100)
    with pytest.raises(s.StreamFileError):
        s.open_stream(bytes(32), CTX, header, chunks)


def test_bad_lengths_fail():
    _, header, chunks = _sealed()
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [chunks[0][:-1], chunks[1], chunks[2]])
    with pytest.raises(s.StreamFileError):
        s.open_stream(DEK, CTX, header, [b"short", chunks[1], chunks[2]])
