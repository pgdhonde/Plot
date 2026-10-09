# 01 — System Architecture
**State:** Proposed reference architecture; reconcile with existing code via an ADR.

## System context and deployment
- Clients: Flutter Android/iOS and optionally Windows; existing Bubble flows are migration/coexistence dependencies until retired.
- Edge: TLS, managed WAF/rate limits, ingress/load balancer, API request IDs.
- API: horizontally scalable stateless FastAPI deployment.
- Persistence: managed PostgreSQL for tenant metadata, encrypted record envelopes, authorizations and audit metadata; object storage for encrypted large documents.
- Async: durable queue and workers for email, invitations, scheduled deadlines, cleanup; worker payloads must exclude plaintext or keys.
- Platform: secrets manager, managed KMS for *server infrastructure secrets only*, metrics/logging with PII filters, backups and incident response.
- Service boundary: client-side plaintext / server-side ciphertext. Document metadata may still be sensitive and must be minimized.

## Modular monolith first
Domains: identity, family, membership, categories, records, documents, sharing/key-envelope, invitations, emergency-access, notifications, audit, billing, privacy, admin. Each has API/contract, application logic, domain model, repository adapters and tests. Avoid crossing modules through database table access except defined interfaces.

## Data/control flows
1. User authenticates; backend issues scoped session; client obtains metadata according to authorization.
2. Client encrypts sensitive content using the approved envelope scheme; backend validates structure/size and stores ciphertext, never decrypts.
3. Sharing requires both backend authorization and independently valid recipient key-wrapping, delivered to the authorized recipient only.
4. Document uploads use short-lived authorized URLs or streamed uploads with validated size/hash and authenticated ciphertext; do not put clear filenames in storage keys.
5. Background inactivity triggers policy evaluation and **previously authorized cryptographic access**; do not invent an escrow decryption bypass.

## Boundaries and consistency
- Database transactions cover membership changes, permission changes, invitation redemption and audit event creation as needed.
- External email/payment operations use transactional outbox; consumers are idempotent.
- No business-critical process-local state; local caches not authoritative.
- Explicit tenant/family ownership columns and enforcement in repositories, with tests and optional PostgreSQL row-level security as defense-in-depth (never substitute for app checks).

## Evolution criteria
Only split to services on observed team/deploy or workload bottlenecks. Require ADR with latency, transactional consistency, migration and security impacts. Plan encrypted key-envelope and API versioning to support old client app versions.

## Required diagrams before approval
C4 context/container, encryption boundary dataflow, invitation/sharing sequence, recovery flow, deployment/topology, backup/restore, data deletion propagation.
