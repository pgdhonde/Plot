# 02 — Security Architecture

## Security goals
Confidentiality of family records even after server/database compromise; integrity/authenticity; fine-grained tenant access; resilience; auditability and recoverability. Explicitly address metadata disclosure, malicious mobile client, compromised device, malicious admins, stolen sessions, insider misuse, ransomware and availability attacks.

## Trust boundaries
Device plaintext and key store | untrusted internet | API/business-logic enforcement | DB/object-store ciphertext | third-party email/analytics | operational admin. The server is trusted to enforce access/control-plane integrity and availability, **not** to keep plaintext content secret by possessing decryption keys. Zero knowledge is limited by client compromise, observable metadata, authorized access and malicious-client updates.

## Control requirements
- Auth: phishing-resistant MFA for privileged accounts where feasible, short-lived tokens, refresh rotation, device/session revocation, safe reset and step-up for high-risk actions.
- AuthZ: default deny, per-object and family memberships, server-side check on every read/write/list/download/share, deny after revocation; never trust client roles.
- Data: AES-GCM ciphertext validation, authenticated metadata, deterministic policy for storage names, minimize plaintext metadata and logs; protect traffic with modern TLS.
- Application: request schemas and body limits, SSRF-safe outbound requests, output encoding, injection defenses, rate limits, CORS allowlist, secure upload MIME/size policy, webhook signature/replay verification.
- Infrastructure: isolated environments/accounts, network segmentation, least privilege, signed/traceable deployments, managed secret rotation, backup encryption, immutable audit events, monitored alerts.
- Privacy: purpose limitation and data classification, minimization, configurable retention/deletion, request handling and consent evidence as applicable.

## Required threat-model worksheet
For each feature: assets, actors, entry points, trust boundaries, abuse cases (STRIDE), likelihood/impact, mitigations, owner, tests and residual risk. Always model BOLA/IDOR, cross-family enumeration, insecure invitation deep links, key substitution, replay, account recovery and insider metadata access.

## Secure operational practices
Formal vulnerability intake and severity/SLA; quarterly access review; monthly dependency review; log redaction checks; tabletop restore/incident drill; independent penetration test before launch and significant boundary changes. Compliance claims require separate evidence.

## High-risk change approval
Crypto/auth/key-recovery/sharing/identity/permission schema changes: written design, tests, migration/rollback review, independent approver and audit trail.
