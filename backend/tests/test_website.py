"""ADR-008 Part 3: the backend serves the website with headers that let only
Tijori's own code run."""
from __future__ import annotations

from fastapi.testclient import TestClient

from app import main
from app.core.web import CONTENT_SECURITY_POLICY


def _site(tmp_path):
    (tmp_path / "index.html").write_text("<!DOCTYPE html><title>Tijori</title>")
    (tmp_path / "main.dart.js").write_text("// app")
    wk = tmp_path / ".well-known"
    wk.mkdir()
    (wk / "tijori-release.json").write_text('{"overall": "abc"}')
    return tmp_path


def _app(monkeypatch, root: str):
    monkeypatch.setattr(main.settings, "web_root", root)
    app = main.create_app()
    app.router.on_startup.clear()
    return TestClient(app)


def test_every_response_carries_the_security_headers(client):
    for path in ("/health", "/api/v1/categories"):
        r = client.get(path)
        csp = r.headers["Content-Security-Policy"]
        assert csp == CONTENT_SECURITY_POLICY
        assert "script-src 'self' 'wasm-unsafe-eval'" in csp
        assert "'unsafe-inline'" not in csp.split("script-src")[1].split(";")[0]
        assert "frame-ancestors 'none'" in csp
        # Fetches only to Tijori itself, plus the page's own picked files
        # (blob:); never another site.
        connect = next(d.strip() for d in csp.split(";") if d.strip().startswith("connect-src"))
        assert connect == "connect-src 'self' blob:"
        assert "camera=()" in r.headers["Permissions-Policy"]
        assert r.headers["X-Frame-Options"] == "DENY"
        assert r.headers["Cross-Origin-Opener-Policy"] == "same-origin"
    # API answers are never cached.
    assert client.get("/api/v1/categories").headers["Cache-Control"] == "no-store"


def test_the_website_is_served_with_its_check_codes(tmp_path, monkeypatch):
    c = _app(monkeypatch, str(_site(tmp_path)))
    home = c.get("/")
    assert home.status_code == 200 and "<title>Tijori</title>" in home.text
    assert home.headers["Content-Security-Policy"] == CONTENT_SECURITY_POLICY
    # Re-checked on every visit, so a release reaches everyone at once.
    assert home.headers["Cache-Control"] == "no-cache"
    assert c.get("/main.dart.js").status_code == 200
    assert c.get("/.well-known/tijori-release.json").json() == {"overall": "abc"}
    # The API still wins over the website.
    assert c.get("/health").json()["status"] == "ok"
    assert c.get("/api/v1/categories").headers["Cache-Control"] == "no-store"


def test_no_website_unless_one_is_configured(tmp_path, monkeypatch):
    assert _app(monkeypatch, "").get("/").status_code == 404
    # A folder without a web build isn't served either.
    assert _app(monkeypatch, str(tmp_path)).get("/").status_code == 404
