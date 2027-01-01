"""Application configuration."""
from __future__ import annotations

from functools import lru_cache

from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

_DEV_JWT_SECRET = "dev-only-change-me-in-production"  # noqa: S105 - rejected outside dev


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="TIJORI_", env_file=".env", extra="ignore")

    app_name: str = "Tijori.ai Backend"
    # "development" | "staging" | "production". Non-development environments
    # refuse to start with insecure defaults.
    environment: str = "development"
    api_v1_prefix: str = "/api/v1"

    # PostgreSQL only, in every environment: postgresql+psycopg://user:pass@host/db
    database_url: str = ""

    # JWT / auth
    jwt_secret: str = _DEV_JWT_SECRET
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 120
    refresh_token_days: int = 30
    # App sign-ins (not the web, which has its own 12-hour end) stop working
    # after this many minutes without contact with the server; the app keeps
    # them alive while it is open. 0 turns the limit off.
    phone_idle_minutes: int = 15
    # In-app update: the app build number (the part after "+") below which
    # Android or iPhone apps must update before they continue; 0 = none.
    # Never set it above a build that's already out in the store, or
    # everyone is stopped. The newest iPhone build, so the iPhone app can
    # offer an update (Android asks Google Play itself); 0 = don't offer.
    min_android_build: int = 0
    min_ios_build: int = 0
    latest_ios_build: int = 0

    # Security policy
    max_failed_logins: int = 5
    lockout_minutes: int = 15

    # Zero-knowledge policy: server must never persist these in plaintext.
    # This flag is asserted by tests, not a runtime toggle for behaviour.
    zero_knowledge: bool = True

    # Folder holding the website (the Flutter web build, ADR-008). Empty: the
    # backend serves only the API.
    web_root: str = ""

    # Comma-separated list of allowed browser origins. "*" is only accepted in
    # development.
    cors_origins: str = "*"

    # Partner (vendor) delivery API
    partner_rate_limit_per_minute: int = 60
    partner_max_fields: int = 40
    partner_max_payload_bytes: int = 256 * 1024
    delivery_ttl_days: int = 30
    # ADR-017 slice 1. Files per delivery, and the reminder sent this many
    # days before a waiting delivery is erased.
    delivery_max_files: int = 10
    delivery_reminder_days: int = 5
    # A partner can fetch keys and deliver only to customers who accepted its
    # connection request. On by default (ADR-022): every user now has a
    # Tijori ID, so the ID alone must never let a partner send. A blocked
    # partner is refused either way.
    partner_connection_required: bool = True
    # ADR-017 slice 1 on this server: "off" | "on" (TIJORI_PARTNER_API).
    # Off: partner connections, files in deliveries and the customer's
    # connection screens answer 404, so production stays as before until
    # the independent review. Anything else counts as off. Sending fields
    # only (the older delivery API) works either way.
    partner_api: str = "off"
    # Staging only (TIJORI_PARTNER_KEY_AUTOCONFIRM): a firm's encryption key
    # counts as confirmed as soon as it is registered, without the Tijori
    # team's check with the firm. Refused unless the environment is exactly
    # "staging", so production always needs the check. Keys confirmed this
    # way stay confirmed if the setting is turned off later.
    partner_key_autoconfirm: bool = False
    # ADR-017 slice 4: firms behind a partner portal, "off" | "on"
    # (TIJORI_PARTNER_FIRMS). Off: every call with a portal's key is refused
    # (400), so a portal never falls back to one shared partner. Anything
    # else counts as off.
    partner_firms: str = "off"
    # Calls a minute for a whole portal (each firm also has
    # partner_rate_limit_per_minute), and new firms a portal may add a day.
    partner_portal_rate_limit_per_minute: int = 600
    partner_portal_new_firms_per_day: int = 50
    # Staff keys a firm may have, and new or changed keys per firm per day;
    # over either, a fetch changes nothing (ADR-017 slice 4).
    partner_firm_max_staff_keys: int = 20
    partner_firm_new_keys_per_day: int = 3
    # Where the Tijori team gets the daily list of new firms and staff keys,
    # and the alert when a portal's key address changes. Empty: not sent.
    partner_alert_email: str = ""
    # ADR-017 slice 2: messages and rights requests to Tijori, "off" | "on"
    # (TIJORI_SUPPORT). Anything else counts as off.
    support: str = "off"
    # Where the Grievance Officer is alerted about new messages and rights
    # requests (reference and type only, never the text). Empty: no alert.
    grievance_email: str = ""
    # New message threads per account per day.
    support_threads_per_day: int = 10
    # Formal grievances and rights requests kept after the account is
    # deleted, as a legal record (ADR-017 slice 2).
    support_retention_days: int = 3 * 365
    # Received documents history shown, and kept, for this long.
    delivery_history_days: int = 365

    # Plans (ADR-018). Off: every account works as before, with no limits
    # (and signup doesn't need the trial notice). On: each family's limits
    # come from its owner's plan, checked on every create, edit and upload.
    plans_enforced: bool = False
    # The day plans start (YYYY-MM-DD). Accounts created before it get Super
    # Premium for a year from it; later accounts start a trial. Required
    # when plans_enforced is on.
    plans_launched_on: str = ""
    trial_days: int = 60
    granted_plan_days: int = 365
    # ADR-018 phase 3: days that records outside a shrunk plan stay
    # view-only before they're deleted.
    plan_grace_days: int = 30
    # ADR-018 phase 3b: the deletion job. "off" (default) | "dry_run" (count
    # and log only) | "on" (delete). Anything else counts as off.
    plan_deletion: str = "off"
    # Stop switch: a run that would affect more than this share of accounts
    # with a plan, or more than this many records, deletes nothing.
    plan_deletion_max_share: float = 0.05
    plan_deletion_max_records: int = 2000
    # Cancel the person's Google Play subscription when they delete their
    # account in the Android app (ADR-018 decision 11): "off" | "on".
    # Anything else counts as off.
    play_cancel_on_delete: str = "off"

    # Google Play Billing (ADR-018 phase 2). The app's package name, and the
    # service-account JSON with access to it in Play Console (a Render secret
    # file; never in git). Empty = buying is off.
    play_package_name: str = "ai.tijori.tijori"
    play_credentials_file: str = ""
    # The same key as JSON text, from a secret setting (AWS Secrets Manager,
    # ADR-019). Wins over the file when both are set.
    play_credentials_json: str = ""
    # Google's notifications (Pub/Sub push): the push subscription's audience
    # (this server's notifications URL) and the service account it signs as.
    play_notifications_audience: str = ""
    play_notifications_email: str = ""

    # Apple in-app purchase (ADR-018 phase 5). "off" (default) | "on";
    # anything else counts as off. Off: the Apple endpoints answer 404 and
    # the iPhone app doesn't sell. On in production only after the
    # independent review.
    apple_iap: str = "off"
    apple_bundle_id: str = "ai.tijori.tijori"
    # The app's Apple ID (a number, App Store Connect → App Information).
    # Required to accept Production purchases; without it only Sandbox works.
    apple_app_id: str = ""
    # App Store Server API key (App Store Connect → Users and Access →
    # Integrations → In-App Purchase): issuer id, key id, and the .p8 private
    # key as text. The key is a secret (AWS Secrets Manager); never in git.
    apple_issuer_id: str = ""
    apple_key_id: str = ""
    apple_private_key: str = ""
    # Accounts whose Sandbox (test) purchases give a plan: comma-separated
    # emails, "*" for everyone (staging), empty for no one. Apple's reviewers
    # and TestFlight testers buy in Sandbox even against production.
    apple_sandbox_allow: str = ""
    # Check Apple's certificates for revocation online (OCSP). Tests turn it
    # off; keep it on everywhere else.
    apple_online_checks: bool = True
    # Apple's root certificate(s), DER files; default: the bundled
    # Apple Root CA - G3 (app/certs). Tests point it at their own root.
    apple_root_cert_files: str = ""

    # Attachments (plaintext size limit; ciphertext is 16 bytes larger)
    attachment_max_bytes: int = 10 * 1024 * 1024

    # ADR-023: files encrypted in chunks ("Tijori stream v1"), "off" | "on"
    # (TIJORI_STREAM_FILES). Off: the upload-session endpoints answer 404 and
    # only whole files can be added; stream files already stored still open.
    # Anything else counts as off.
    stream_files: str = "off"
    # Categories whose records may get stream files, comma-separated, or
    # "all" for every category (the first trial was "bank" only).
    stream_file_categories: str = "bank"
    # Largest stream file, in MB (1 MB = 1,048,576 bytes).
    max_file_mb: int = 200
    # Unfinished uploads are dropped after this many hours.
    stream_upload_hours: int = 24
    # Chunks uploaded per account per minute.
    stream_chunks_per_minute: int = 600
    # ADR-023 Addendum A: most a share to a firm may hold, all files
    # together, in MB; and chunks a firm may fetch per minute (its other
    # calls keep their own limit).
    share_max_mb: int = 1000
    partner_chunks_per_minute: int = 600
    # ADR-023 Addendum B: firms send files in chunks into a customer's inbox,
    # "off" | "on" (TIJORI_STREAM_DELIVERIES). Off: the delivery upload
    # endpoints answer 404; chunked files already delivered still open. Turn
    # on only once the app version that opens them is the minimum version.
    # Anything else counts as off.
    stream_deliveries: str = "off"
    # Undecided deliveries one customer may have waiting, all firms and all
    # files together, in MB; and what one firm may upload a day (UTC), in MB.
    # Both count whole and chunked files.
    delivery_inbox_mb: int = 300
    partner_daily_mb: int = 500
    # Where the chunks are kept: "db" (a table; tests and local use) or "s3"
    # (TIJORI_FILE_BUCKET, in this server's AWS region, ADR-019).
    file_store: str = "db"
    file_bucket: str = ""

    # Signup verification codes
    # Off (TIJORI_SMS_ENABLED=false): signup asks for email only, no SMS is
    # sent, and recovery uses the email code plus a backup code. For use until
    # the SMS template is DLT-approved.
    sms_enabled: bool = True
    # SMS via 2Factor.in. The key is a secret: set TIJORI_TWOFACTOR_API_KEY in
    # the server environment, never in the app.
    twofactor_api_key: str = ""
    # Name of your DLT-approved OTP template in the 2Factor dashboard (leave
    # empty to use the account default).
    twofactor_template: str = ""
    twofactor_base_url: str = "https://2factor.in/API/V1"
    # Email via SMTP. For Gmail: smtp.gmail.com:587, your Gmail address and a
    # Google "App password" (requires 2-Step Verification on that account).
    smtp_host: str = "smtp.gmail.com"
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from: str = ""
    # Push notifications via Firebase Cloud Messaging (HTTP v1). Path to the
    # Firebase service-account JSON (Project settings -> Service accounts ->
    # Generate new private key). Keep that file out of git. Empty = push off.
    fcm_credentials_file: str = ""
    # The same key as JSON text, from a secret setting (ADR-019). Wins over
    # the file when both are set.
    fcm_credentials_json: str = ""

    # Abuse limits for sending codes (SMS costs money: prevents SMS pumping).
    otp_resend_cooldown_seconds: int = 30
    otp_sends_per_hour_per_contact: int = 5
    signup_starts_per_hour_per_ip: int = 10

    # App Store review accounts (ADR-024). Exact emails (comma separated)
    # that sign up with one fixed code instead of codes we send, so Apple's
    # reviewer can create an account. Off unless all three are set, and the
    # code is accepted only up to and including review_accounts_until
    # (YYYY-MM-DD). The code's SHA-256 (hex) is a secret setting
    # (TIJORI_REVIEW_CODE_SHA256): a six-digit code's hash is as good as the
    # code itself.
    review_emails: str = ""
    review_code_sha256: str = ""
    review_accounts_until: str = ""

    # Proxies in front of the backend that add to X-Forwarded-For (Render: 1).
    # The visitor's address is the entry that many places from the right; the
    # entries further left are whatever the visitor sent and can't be
    # trusted. 0: use the connection's own address (no proxy). Only set this
    # when the backend can't be reached except through those proxies.
    trusted_proxy_hops: int = 0

    # Consent ledger (ADR-015). The secret makes each row's one-way code
    # (HMAC of the email). It must never change once set, or old codes can't
    # be recomputed. Retention: years a consent row is kept before it may be
    # purged; 0 keeps rows for ever (until the legal period is decided).
    consent_subject_secret: str = "dev-only-consent-secret-change-me-in-production"  # noqa: S105 - rejected outside dev
    consent_retention_years: int = 0

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]

    @model_validator(mode="after")
    def _refuse_insecure_defaults(self) -> Settings:
        if not self.database_url.startswith("postgresql"):
            raise ValueError(
                "TIJORI_DATABASE_URL must point to PostgreSQL "
                "(postgresql+psycopg://user:password@host:5432/tijori)"
            )
        if self.file_store not in {"db", "s3"}:
            raise ValueError('TIJORI_FILE_STORE must be "db" or "s3"')
        if self.file_store == "s3" and not self.file_bucket:
            raise ValueError("TIJORI_FILE_BUCKET is required when TIJORI_FILE_STORE is s3")
        if self.partner_key_autoconfirm and self.environment != "staging":
            raise ValueError(
                "TIJORI_PARTNER_KEY_AUTOCONFIRM is for staging only; firm keys "
                "in this environment must be confirmed by the Tijori team"
            )
        if self.environment != "development":
            if self.jwt_secret == _DEV_JWT_SECRET or len(self.jwt_secret) < 32:
                raise ValueError("TIJORI_JWT_SECRET must be set to a 32+ char secret")
            if (self.consent_subject_secret.startswith("dev-only")
                    or len(self.consent_subject_secret) < 32):
                raise ValueError(
                    "TIJORI_CONSENT_SUBJECT_SECRET must be set to a 32+ char secret"
                )
            if "*" in self.cors_origin_list:
                raise ValueError("TIJORI_CORS_ORIGINS must list explicit origins")
            if self.sms_enabled and not self.twofactor_api_key:
                raise ValueError("TIJORI_TWOFACTOR_API_KEY is required to send SMS codes")
            if not (self.smtp_username and self.smtp_password):
                raise ValueError(
                    "TIJORI_SMTP_USERNAME and TIJORI_SMTP_PASSWORD are required "
                    "to send email codes"
                )
            if not self.twofactor_base_url.startswith("https://"):
                raise ValueError("TIJORI_TWOFACTOR_BASE_URL must use https")
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()
