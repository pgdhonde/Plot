# 03 — Zero-Knowledge Cryptography Specification
**IMPORTANT: candidate protocol requirements, not a completed audited protocol. Qualified cryptographic review required before production.**

## Security invariants
- Sensitive fields and files are encrypted on trusted client **before** transport/storage; backend does not possess plaintext private keys, DEKs, recovery secrets or passwords that decrypt family content.
- Authentication password reset cannot decrypt pre-existing content unless the user retains a distinct approved recovery capability.
- Use vetted libraries and OS secure random generator; never invent custom ECC calculations, nonce logic, serialization or key derivation.

## Candidate envelope (requires ADR approval)
- Per-record/file random 256-bit DEK; AES-256-GCM with unique unpredictable 96-bit nonce per encryption under a given DEK; persist algorithm ID, version, nonce, ciphertext, authentication tag, and authenticated associated data (AAD).
- AAD binds tenant/family, record identity, category, schema version and purpose. Define canonical serialization, immutable vs mutable fields and migration behavior exactly; server must not be able to relabel ciphertext across authorization scopes undetected.
- Share using authenticated recipient public keys and an established recipient-encryption / HPKE construction where appropriate. **Bare X25519 ECDH is not authenticated encryption or a complete protocol.** Establish key authenticity, ephemeral handling, HKDF domain separation, AEAD, envelope context and recipient identity; choose a reviewed library/protocol rather than composing ad hoc.
- Keep key formats/curve suites/version in envelope; design algorithm agility and backward-compatibility tests.

## Device private key lifecycle
- Generate private key with cryptographically secure randomness on client; protect with OS-backed secure storage where supported. Explicitly assess Windows secure-storage capabilities, OS backups and device migration rather than assuming all platforms match.
- Hardware-backed non-exportable keys, where supported, may require a separate sharing/backup strategy. Document exportable vs device-bound tradeoffs.
- Password-derived wrapping requires unique salt, calibrated memory-hard KDF where supported, authenticated wrapping and brute-force resistance. Do not use raw password as AES key. Review PBKDF2 legacy compatibility separately.
- No plaintext private keys via email, PDFs by default, analytics, deep links or backend. If offline export is a product requirement, design user-initiated encrypted recovery package with high-entropy secret, warnings and recovery drill.

## Sharing, revocation and recovery
- Verify recipient public-key identity; protect against malicious key substitution by server. Define trust-on-first-use or out-of-band verification, rotation and re-enrollment.
- Server-side permission revocation blocks **future API access**; cannot erase previously decrypted copies or previously obtained DEKs. For forward access protection on future versions, rotate DEKs and rewrap for remaining recipients; older copies may remain readable.
- Define recovery modes: lost-device with another authorized device, encrypted user-held recovery key, or explicitly disclosed escrow (which would change zero-knowledge trust). No invisible support/admin override.
- Emergency/inactivity sharing must be opt-in and pre-authorized. Define time delays, cancellation, contact verification, anti-abuse and precise key access semantics.

## Mandatory proof/tests
Known-answer crypto vectors; malformed envelope and tag-tamper rejection; nonce uniqueness tests; key substitution/rotation; cross-record/family ciphertext-swapping rejection; restore with legacy versions; device loss; wrong recovery secret; zero plaintext in logs/HTTP/backend; multi-device sharing and revocation negative cases.

## Unresolved decisions requiring human sign-off
Library/protocol choice, recipient key authentication, device-bound vs exportable private keys, password KDF, envelope AAD canonicalization, emergency escrow boundaries, cryptographic migration, privacy of metadata and key rotation UX. Do not fill these gaps autonomously.
