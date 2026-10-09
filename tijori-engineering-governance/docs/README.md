# Tijori.ai Engineering Governance — Start Here

**Status: proposed baseline.** Do not claim existing implementation conforms until it is audited. This is a repository policy kit, not a certification.

## Governing documents (read in this order)
1. `SYSTEM_ARCHITECTURE.md`
2. `SECURITY_ARCHITECTURE.md`
3. `ZERO_KNOWLEDGE_CRYPTO_SPEC.md`
4. `AUTHENTICATION_AUTHORIZATION_SPEC.md`
5. `DATABASE_DESIGN_STANDARDS.md`
6. `API_DESIGN_STANDARDS.md`
7. `SCALABILITY_PERFORMANCE_NFR.md`
8. `SECURE_CODING_AND_TESTING_STANDARD.md`
9. `CI_CD_SECURITY_GATES.md`
10. `PRIVACY_DPDP_AND_OPERATIONS.md`

Additional: root `CLAUDE.md`, ADR template, PR checklist, example GitHub Actions workflow, `SECURITY_REVIEW_CHECKLIST.md`.

## Adoption sequence
1. Architect + qualified application-security reviewer validate these draft assumptions, including crypto.
2. Inventory the existing Flutter/FastAPI/Bubble flows against these documents; capture deviations as issues (no rewrite solely to fit folder names).
3. Approve ADRs for auth, key lifecycle, family sharing and recovery **before** production implementations.
4. Adjust the example CI workflow to your actual folder layout and lockfile policy, then protect `main` with required checks and independent reviewers.
5. Complete negative authorization tests, KAT crypto tests, Android/iOS secure-storage review, independent penetration test and load tests before high-trust launch.

## Baselines, not endorsements or legal certification
- OWASP ASVS 5.0.0 (web/backend): https://owasp.org/www-project-application-security-verification-standard/
- OWASP MASVS (mobile): https://mas.owasp.org/MASVS/
- NIST SSDF SP 800-218: https://csrc.nist.gov/pubs/sp/800/218/final
- OWASP API Security Top 10: https://owasp.org/API-Security/
- India DPDP: consult current legislation/rules and Indian counsel for actual applicability and compliance.

## Decision authority
- Founder/product owner: business priorities and data-processing purposes.
- Architect: architecture and nonfunctional requirements.
- Security owner/external specialist: high-risk threat model, cryptography review, pen-test remediation.
- Engineering lead: code quality and release readiness.
- Privacy/legal owner: retention, consent, cross-border processing, rights workflows.
- A single person may fill multiple roles early, but critical crypto/auth changes need independent qualified review.
