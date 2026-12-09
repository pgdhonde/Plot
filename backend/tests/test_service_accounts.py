"""Service-account keys from a secret setting or a file (ADR-019)."""
from __future__ import annotations

import json
import logging

from app.core import service_accounts
from app.core.config import get_settings
from app.services import google_play, push

KEY = {"client_email": "svc@example.iam.gserviceaccount.com", "private_key": "pem"}


def test_inline_json_is_used(tmp_path):
    assert service_accounts.load(json.dumps(KEY), "", "X") == KEY


def test_inline_wins_over_the_file(tmp_path):
    f = tmp_path / "key.json"
    f.write_text(json.dumps({"client_email": "from-file"}))
    assert service_accounts.load(json.dumps(KEY), str(f), "X") == KEY


def test_file_still_works(tmp_path):
    f = tmp_path / "key.json"
    f.write_text(json.dumps(KEY))
    assert service_accounts.load("", str(f), "X") == KEY


def test_nothing_set_means_none():
    assert service_accounts.load("", "", "X") is None
    assert service_accounts.load("   ", "", "X") is None


def test_bad_json_is_refused_without_logging_it(caplog):
    secret = '{"private_key": "-----BEGIN SECRET-----'
    with caplog.at_level(logging.ERROR):
        assert service_accounts.load(secret, "", "TIJORI_FCM_CREDENTIALS") is None
        assert service_accounts.load('["a list"]', "", "TIJORI_FCM_CREDENTIALS") is None
    assert "TIJORI_FCM_CREDENTIALS_JSON" in caplog.text
    assert "BEGIN SECRET" not in caplog.text


def test_missing_file_is_none(tmp_path):
    assert service_accounts.load("", str(tmp_path / "nope.json"), "X") is None


def test_play_and_push_read_the_secret_setting(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "play_credentials_file", "")
    monkeypatch.setattr(s, "play_credentials_json", json.dumps(KEY))
    monkeypatch.setattr(s, "fcm_credentials_file", "")
    monkeypatch.setattr(s, "fcm_credentials_json", json.dumps(KEY))
    assert google_play.GooglePlayClient()._credentials() == KEY
    assert push._credentials() == KEY
