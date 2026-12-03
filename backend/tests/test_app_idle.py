"""App sign-ins end after 15 minutes without contact with the server; the
web keeps its own 12-hour end."""
from __future__ import annotations

import time

import jwt

from app.core.config import get_settings
from app.core.security import decode_token
from tests.conftest import make_user


def _login(c, email, **extra):
    r = c.post("/api/v1/auth/login",
               json={"email": email, "password": "password123", **extra})
    assert r.status_code == 200, r.text
    return r.json()


def _minutes_left(token):
    return (decode_token(token)["exp"] - time.time()) / 60


def test_an_app_sign_in_lasts_15_minutes_and_each_renewal_restarts_them(client):
    make_user(client, "idle@example.com")
    t = _login(client, "idle@example.com")
    assert 14 < _minutes_left(t["access_token"]) <= 15
    assert 14 < _minutes_left(t["refresh_token"]) <= 15

    again = client.post("/api/v1/auth/token/refresh",
                        json={"refresh_token": t["refresh_token"]})
    assert again.status_code == 200, again.text
    assert 14 < _minutes_left(again.json()["refresh_token"]) <= 15


def test_after_15_quiet_minutes_the_sign_in_cant_be_renewed(client):
    u = make_user(client, "quiet@example.com")
    settings = get_settings()
    now = int(time.time())
    # A renewal pass from 16 minutes ago, which ran out a minute ago.
    stale = jwt.encode({"sub": u["id"], "type": "refresh", "iat": now - 16 * 60,
                        "exp": now - 60, "jti": "stale"},
                       settings.jwt_secret, algorithm=settings.jwt_algorithm)
    r = client.post("/api/v1/auth/token/refresh", json={"refresh_token": stale})
    assert r.status_code == 401


def test_the_web_keeps_its_12_hour_end(client):
    make_user(client, "webidle@example.com")
    t = _login(client, "webidle@example.com", client="web")
    assert _minutes_left(t["refresh_token"]) > 11 * 60


def test_the_limit_can_be_turned_off(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "phone_idle_minutes", 0)
    make_user(client, "nolimit@example.com")
    t = _login(client, "nolimit@example.com")
    assert _minutes_left(t["refresh_token"]) > 29 * 24 * 60
    assert _minutes_left(t["access_token"]) > 119
