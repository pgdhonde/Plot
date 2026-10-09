## What changed

<!-- One or two sentences. Link the issue. -->

## Security checklist

Tick each item or explain why it doesn't apply.

- [ ] **Zero-knowledge holds**: no new plaintext user content reaches the backend, logs, analytics or audit details (only ids, categories, counts).
- [ ] **Authorization**: every new endpoint derives family/role/ownership from server state (`require_membership`, `can_read_record`, `can_write_record`), and returns 404 for things the caller can't see.
- [ ] **Input limits**: new request bodies have length/size limits; third-party input (partners) is validated and rate limited.
- [ ] **Audit**: security-relevant actions call `record_event`, and `/audit/verify` still reports `intact`.
- [ ] **Secrets**: nothing hard-coded; new settings read from `TIJORI_*` env vars and are rejected in production if insecure.
- [ ] **Outbound calls** from the app send the minimum data, over HTTPS, only on user action.
- [ ] **Tests** cover the denied paths (wrong user, wrong role, bad key), not just the happy path.
