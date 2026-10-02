"""Application configuration."""
from __future__ import annotations

from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="TIJORI_", env_file=".env", extra="ignore")

    app_name: str = "Tijori.ai Backend"
    api_v1_prefix: str = "/api/v1"

    # SQLite by default so the app runs anywhere; swap for Postgres in prod.
    database_url: str = "sqlite:///./tijori.db"

    # JWT / auth
    jwt_secret: str = "dev-only-change-me-in-production"
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 15
    refresh_token_days: int = 30

    # Security policy
    max_failed_logins: int = 5
    lockout_minutes: int = 15

    # Zero-knowledge policy: server must never persist these in plaintext.
    # This flag is asserted by tests, not a runtime toggle for behaviour.
    zero_knowledge: bool = True


@lru_cache
def get_settings() -> Settings:
    return Settings()
