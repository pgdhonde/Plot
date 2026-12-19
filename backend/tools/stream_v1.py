"""Reference for "Tijori stream v1" (ADR-023): files encrypted in 1 MiB chunks.

For partner systems and for tests. The Tijori server never runs this: it
never sees a file key or readable content. The app's implementation is
mobile/lib/core/stream_cipher.dart; both must give the same bytes (checked
in CI with the shared test values in tests/fixtures/stream_v1_vectors.json).

    header (45)  b"TJS1" | 0x01 | log2(chunk size) = 20 | salt[32] | prefix[7]
    file key     HKDF-SHA256(ikm=DEK, salt=salt,
                             info=b"tijori-stream-v1|" + context), 32 bytes
    chunk i      nonce = prefix | uint32_be(i) | last (0x01 final, 0x00 else)
                 ct_i  = AES-256-GCM(file key, nonce, chunk_i, aad=header)

Every chunk except the last holds exactly CHUNK_SIZE bytes; an empty file is
one empty final chunk. A file is complete only when the final chunk opens
with the last flag.

The DEK itself is wrapped with envelope v2 exactly as for whole files (see
tools/partner_send.py).
"""

from __future__ import annotations

import os
import struct
from collections.abc import Iterable, Iterator

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

CHUNK_LOG2 = 20
CHUNK_SIZE = 1 << CHUNK_LOG2
HEADER_LENGTH = 45
TAG_LENGTH = 16
MAGIC = b"TJS1"
VERSION = 1
SALT_LENGTH = 32
PREFIX_LENGTH = 7
MAX_CHUNKS = 0xFFFFFFFF


class StreamFileError(Exception):
    """Tampered, reordered, cut short or not this file. Show nothing from it."""


def chunk_count(size: int) -> int:
    if size < 0:
        raise ValueError("size")
    return 1 if size == 0 else (size + CHUNK_SIZE - 1) // CHUNK_SIZE


def cipher_chunk_length(size: int, index: int) -> int:
    """Encrypted bytes in chunk `index` of a file of `size` plain bytes."""
    count = chunk_count(size)
    if not 0 <= index < count:
        raise IndexError(index)
    plain = CHUNK_SIZE if index < count - 1 else size - index * CHUNK_SIZE
    return plain + TAG_LENGTH


def _file_key(dek: bytes, salt: bytes, context: str) -> bytes:
    return HKDF(
        algorithm=hashes.SHA256(),
        length=32,
        salt=salt,
        info=b"tijori-stream-v1|" + context.encode(),
    ).derive(dek)


def _nonce(prefix: bytes, index: int, last: bool) -> bytes:
    if index > MAX_CHUNKS:
        raise StreamFileError("too many chunks")
    return prefix + struct.pack(">I", index) + (b"\x01" if last else b"\x00")


def _chunks(data: bytes) -> list[bytes]:
    if not data:
        return [b""]
    return [data[i : i + CHUNK_SIZE] for i in range(0, len(data), CHUNK_SIZE)]


def seal_stream(
    dek: bytes,
    context: str,
    data: bytes,
    *,
    salt: bytes | None = None,
    prefix: bytes | None = None,
) -> tuple[bytes, list[bytes]]:
    """Encrypt `data`; returns (header, encrypted chunks).

    `salt` and `prefix` are fresh random bytes unless given (tests only)."""
    if len(dek) != 32:
        raise ValueError("DEK must be 32 bytes")
    salt = os.urandom(SALT_LENGTH) if salt is None else salt
    prefix = os.urandom(PREFIX_LENGTH) if prefix is None else prefix
    if len(salt) != SALT_LENGTH or len(prefix) != PREFIX_LENGTH:
        raise ValueError("salt must be 32 bytes and prefix 7 bytes")
    header = MAGIC + bytes([VERSION, CHUNK_LOG2]) + salt + prefix
    aead = AESGCM(_file_key(dek, salt, context))
    parts = _chunks(data)
    out = [
        aead.encrypt(_nonce(prefix, i, i == len(parts) - 1), part, header)
        for i, part in enumerate(parts)
    ]
    return header, out


def open_stream_chunks(
    dek: bytes, context: str, header: bytes, chunks: Iterable[bytes], count: int
) -> Iterator[bytes]:
    """Yield the plain chunks in order. `count` is the number of chunks the
    file should have (an untrusted value from the server is fine: a wrong
    count fails at the chunk wrongly marked last). Raises StreamFileError on
    any problem; the caller must discard everything already yielded then."""
    if len(header) != HEADER_LENGTH or header[:4] != MAGIC:
        raise StreamFileError("not a Tijori stream file")
    if header[4] != VERSION or header[5] != CHUNK_LOG2:
        raise StreamFileError("unsupported stream format")
    if not 1 <= count <= MAX_CHUNKS + 1:
        raise StreamFileError("bad chunk count")
    salt, prefix = header[6 : 6 + SALT_LENGTH], header[6 + SALT_LENGTH :]
    aead = AESGCM(_file_key(dek, salt, context))
    seen = 0
    for i, ct in enumerate(chunks):
        if i >= count:
            raise StreamFileError("data after the end of the file")
        if not TAG_LENGTH <= len(ct) <= CHUNK_SIZE + TAG_LENGTH:
            raise StreamFileError("wrong chunk length")
        last = i == count - 1
        try:
            clear = aead.decrypt(_nonce(prefix, i, last), ct, header)
        except InvalidTag as exc:
            raise StreamFileError("a chunk failed to verify") from exc
        if not last and len(clear) != CHUNK_SIZE:
            raise StreamFileError("wrong chunk length")
        seen += 1
        yield clear
    if seen != count:
        raise StreamFileError("the file is incomplete")


def open_stream(dek: bytes, context: str, header: bytes, chunks: list[bytes]) -> bytes:
    """Open a whole file held in memory (small files and tests)."""
    return b"".join(open_stream_chunks(dek, context, header, chunks, len(chunks)))
