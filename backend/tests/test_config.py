"""Production must refuse insecure defaults."""
from __future__ import annotations

import pytest
from pydantic import ValidationError

from app.core.config import Settings

SECURE = {
    "environment": "production",
    "jwt_secret": "x" * 48,
    "consent_subject_secret": "c" * 48,
    "cors_origins": "https://app.tijori.ai",
    "database_url": "postgresql://tijori@db/tijori",
    "twofactor_api_key": "test-key",
    "smtp_username": "otp@example.com",
    "smtp_password": "app-password",
}


def test_secure_production_settings_load():
    assert Settings(**SECURE).cors_origin_list == ["https://app.tijori.ai"]


@pytest.mark.parametrize(
    "environment",
    ["production", "prod", "Staging", "STAGING", " staging", "development", ""],
)
def test_firm_key_autoconfirm_is_refused_outside_staging(environment):
    with pytest.raises(ValidationError, match="AUTOCONFIRM"):
        Settings(**{**SECURE, "environment": environment}, partner_key_autoconfirm=True)


def test_firm_key_autoconfirm_is_allowed_on_staging():
    s = Settings(**{**SECURE, "environment": "staging"}, partner_key_autoconfirm="on")
    assert s.partner_key_autoconfirm is True


def test_firm_key_autoconfirm_is_off_by_default(monkeypatch):
    monkeypatch.delenv("TIJORI_PARTNER_KEY_AUTOCONFIRM", raising=False)
    assert Settings(_env_file=None, **SECURE).partner_key_autoconfirm is False


@pytest.mark.parametrize(
    "override",
    [
        {"jwt_secret": "dev-only-change-me-in-production"},
        {"jwt_secret": "short"},
        {"cors_origins": "*"},
        {"database_url": "sqlite:///./tijori.db"},
        {"database_url": ""},
        {"twofactor_api_key": ""},
        {"smtp_password": ""},
        {"twofactor_base_url": "http://2factor.in/API/V1"},
        {"consent_subject_secret": "dev-only-consent-secret-change-me-in-production"},
        {"consent_subject_secret": "short"},
    ],
)
def test_insecure_production_settings_rejected(override):
    with pytest.raises(ValidationError):
        Settings(**{**SECURE, **override})


@pytest.mark.parametrize("url", ["", "sqlite:///./tijori.db", "sqlite://"])
def test_postgresql_only_even_in_development(url):
    with pytest.raises(ValidationError, match="PostgreSQL"):
        Settings(environment="development", database_url=url)
