# 06 — API Design Standards

## API contract
FastAPI with Pydantic typed request/response models, validated length/range/format, published OpenAPI schema, documented error codes. Prefer `/api/v1/...` or consistent header versioning, agreed by ADR. Maintain backward compatibility with older mobile versions.

## Security
- Authenticate centrally; authorize within each operation using protected object and action (not UI controls).
- Rate limit per account/IP/device and operation; generic authentication errors, safe security error messages.
- No sensitive data in URL query strings, analytics or exception traces. Strict CORS allowlist (avoid wildcard with credentials), security headers, TLS only in deployment.
- Bound request body and streaming sizes; document upload validation, ciphertext integrity/hash, short-lived signed URLs, content disposition, filename sanitization.
- Retry idempotent operations safely; `Idempotency-Key` for payment, invitation and potentially destructive writes. Signed webhooks verify origin/signature and replay timestamp.
- Pagination for list endpoints; explicit limit caps; avoid accidental N+1.

## Response and change discipline
Use consistent error shape with correlation ID, UTC timestamps, explicit enums and optional fields. Avoid returning private key material, decrypted content, admin-only metadata or accidental ORM properties. Add contract/integration tests for version compatibility and authorization.

## API examples (policy intent)
`GET /api/v1/families/{family_id}/records/{record_id}` must check session identity, active membership for `family_id`, record belongs to that family, applicable category/object read grant, then return permitted metadata and ciphertext only.
`POST /api/v1/invitations/{token}/redeem` must verify one-time token state, recipient/channel binding and atomically consume it.
