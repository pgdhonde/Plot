"""Where the chunks of stream files are kept (ADR-023).

Only encrypted chunks ever arrive here; the server can't read them. Keys
are random ("files/<random hex>"), never names or user details, and chunk
n of a file is stored as "<key>/<n>".

- "db": the stored_chunks table, in the same transaction as the request
  (tests and local use).
- "s3": a private bucket in this server's AWS region (ADR-019). The
  server's own AWS role is the only credential; nothing is configured here.
"""
from __future__ import annotations

import secrets
from functools import lru_cache
from typing import Protocol

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import StoredChunk


def new_storage_key() -> str:
    return f"files/{secrets.token_hex(16)}"


class FileStore(Protocol):
    def put(self, db: Session, key: str, index: int, data: bytes) -> None: ...
    def get(self, db: Session, key: str, index: int) -> bytes | None: ...
    def delete_all(self, db: Session, key: str) -> None: ...


class DbFileStore:
    def put(self, db: Session, key: str, index: int, data: bytes) -> None:
        row = db.get(StoredChunk, (key, index))
        if row is None:
            db.add(StoredChunk(storage_key=key, chunk_index=index, data=data))
        else:
            row.data = data
        db.flush()

    def get(self, db: Session, key: str, index: int) -> bytes | None:
        row = db.get(StoredChunk, (key, index))
        return None if row is None else row.data

    def delete_all(self, db: Session, key: str) -> None:
        db.execute(delete(StoredChunk).where(StoredChunk.storage_key == key))

    def keys(self, db: Session) -> set[str]:
        return set(db.scalars(select(StoredChunk.storage_key).distinct()))


class S3FileStore:
    def __init__(self, bucket: str):
        import boto3  # noqa: PLC0415  (only needed with TIJORI_FILE_STORE=s3)

        self.bucket = bucket
        self.s3 = boto3.client("s3")

    def put(self, db: Session, key: str, index: int, data: bytes) -> None:
        self.s3.put_object(
            Bucket=self.bucket,
            Key=f"{key}/{index}",
            Body=data,
            ContentType="application/octet-stream",
        )

    def get(self, db: Session, key: str, index: int) -> bytes | None:
        try:
            obj = self.s3.get_object(Bucket=self.bucket, Key=f"{key}/{index}")
        except self.s3.exceptions.NoSuchKey:
            return None
        return obj["Body"].read()

    def delete_all(self, db: Session, key: str) -> None:
        paginator = self.s3.get_paginator("list_objects_v2")
        for page in paginator.paginate(Bucket=self.bucket, Prefix=f"{key}/"):
            objects = [{"Key": o["Key"]} for o in page.get("Contents", [])]
            if objects:
                self.s3.delete_objects(
                    Bucket=self.bucket, Delete={"Objects": objects, "Quiet": True}
                )

    def keys(self, db: Session) -> set[str]:
        found: set[str] = set()
        paginator = self.s3.get_paginator("list_objects_v2")
        for page in paginator.paginate(Bucket=self.bucket, Prefix="files/"):
            for o in page.get("Contents", []):
                found.add(o["Key"].rsplit("/", 1)[0])
        return found


@lru_cache
def _s3(bucket: str) -> S3FileStore:
    return S3FileStore(bucket)


def get_store() -> DbFileStore | S3FileStore:
    settings = get_settings()
    if settings.file_store == "s3":
        return _s3(settings.file_bucket)
    return DbFileStore()
