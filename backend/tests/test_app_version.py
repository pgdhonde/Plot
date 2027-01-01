"""In-app update: which app builds may still be used. Public, with nothing
about any account."""
from __future__ import annotations

from app.core.config import get_settings


def test_nothing_is_required_by_default(client):
    r = client.get("/api/v1/app/version")
    assert r.status_code == 200
    assert r.json() == {"android": {"min": 0},
                        "ios": {"min": 0, "latest": 0, "store_id": ""}}


def test_the_settings_come_through_without_sign_in(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "min_android_build", 37)
    monkeypatch.setattr(get_settings(), "min_ios_build", 35)
    monkeypatch.setattr(get_settings(), "latest_ios_build", 36)
    monkeypatch.setattr(get_settings(), "apple_app_id", " 6700000001 ")
    r = client.get("/api/v1/app/version")  # no Authorization header
    assert r.status_code == 200
    assert r.json() == {"android": {"min": 37},
                        "ios": {"min": 35, "latest": 36, "store_id": "6700000001"}}
    assert r.headers["cache-control"] == "no-store"


def test_odd_settings_count_as_none(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "min_android_build", -5)
    monkeypatch.setattr(get_settings(), "apple_app_id", "https://evil.example/")
    out = client.get("/api/v1/app/version").json()
    assert out["android"] == {"min": 0} and out["ios"]["store_id"] == ""
