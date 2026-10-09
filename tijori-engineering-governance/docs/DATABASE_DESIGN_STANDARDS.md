# 05 — PostgreSQL and Data Design Standards

## Schema conventions
- Each family-scoped table has explicit family/tenant association and stable opaque IDs (UUID/ULID); foreign keys, unique constraints, CHECK constraints, NOT NULL where appropriate.
- Distinguish `users`, `families`, `memberships`, `permissions`, `records`, `document_blobs`, `key_envelopes`, `invitations`, `audit_events`, `outbox_events`, and privacy retention records.
- Encrypt protected values before they reach Postgres. Minimize/search only intentionally public/nonsecret metadata. Searchable plaintext indexes can undermine zero knowledge; evaluate disclosure vs UX in ADR.
- Protect metadata such as asset type, relationship graphs, filenames, access times and recipient identities according to sensitivity classification.

## Query safety and correctness
Use ORM/query parameters (no string-concatenated SQL), tenant-scoped repository methods, bounded pagination, indexes proven by EXPLAIN ANALYZE, connection pooling and careful transaction isolation. Enforce referential integrity and avoid N+1 queries. Consider RLS only as additional control after policies and migrations are reviewed.

## Migrations
Alembic migrations reviewed, additive-first expand/migrate/contract, safe on old app/API versions, backfills in batches, no downtime assumptions without testing. Snapshot/restore test before destructive change. Keep encrypted envelope versions readable through transitions.

## Backups, retention and deletion
Automated encrypted backups and point-in-time recovery; periodic restore drills and defined RPO/RTO. Document deletion across primary store, object storage, caches, search indexes, audit metadata and backup retention windows. Key deletion/cryptographic erasure claims require proof of no remaining usable key copies and clear user disclosures.

## Observability
Record performance metrics without payload values or sensitive IDs; track slow queries, locks, replication lag, queue backlog, pool saturation and migration durations. Audit changes to grants and keys without storing key material.
