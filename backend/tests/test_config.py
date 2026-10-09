"""Production must refuse insecure defaults."""
from __future__ import annotations

import pytest
from pydantic import ValidationError

from app.core.config import Settings

SECURE = {
    "environment": "production",
    "jwt_secret": "x" * 48,
    "cors_origins": "https://app.tijori.ai",
    "database_url": "postgresql://tijori@db/tijori",
    "twofactor_api_key": "test-key",
    "smtp_username": "otp@example.com",
    "smtp_password": "app-password",
}


def test_secure_production_settings_load():
    assert Settings(**SECURE).cors_origin_list == ["https://app.tijori.ai"]


@pytest.mark.parametrize(
    "override",
    [
        {"jwt_secret": "dev-only-change-me-in-production"},
        {"jwt_secret": "short"},
        {"cors_origins": "*"},
        {"database_url": "sqlite:///./tijori.db"},
        {"twofactor_api_key": ""},
        {"smtp_password": ""},
        {"twofactor_base_url": "http://2factor.in/API/V1"},
    ],
)
def test_insecure_production_settings_rejected(override):
    with pytest.raises(ValidationError):
        Settings(**{**SECURE, **override})
