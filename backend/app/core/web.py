"""Serving the Tijori website from the backend (ADR-008 Part 3).

The website is the Flutter web build, checked in CI (nothing loaded from
outside, release check codes, reproducible). The backend serves those exact
files on the same address as the API, with headers that tell the browser to
run only Tijori's own code.
"""
from __future__ import annotations

from pathlib import Path

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

# Only Tijori's own files may run or be fetched.
# - 'wasm-unsafe-eval': Flutter's graphics engine is WebAssembly; this allows
#   compiling it, not running JavaScript strings.
# - style 'unsafe-inline': Flutter sets page styles inline; scripts stay
#   strict.
# - blob:/data: images and blob: workers are made in the page itself.
# - connect blob:: a large file the user picked is read from its blob:
#   address in pieces (ADR-023). blob: is local to the page; data still
#   goes only to Tijori's own server ('self').
CONTENT_SECURITY_POLICY = "; ".join([
    "default-src 'none'",
    "script-src 'self' 'wasm-unsafe-eval'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob:",
    "font-src 'self' data:",
    "connect-src 'self' blob:",
    "worker-src 'self' blob:",
    "manifest-src 'self'",
    "media-src 'self' blob:",
    # The page sets <base href="/">: its own address only.
    "base-uri 'self'",
    "form-action 'none'",
    "frame-ancestors 'none'",
    "object-src 'none'",
])

# The website needs none of these; switching them off limits what injected
# code could reach.
PERMISSIONS_POLICY = ", ".join(
    f"{f}=()" for f in ("camera", "microphone", "geolocation", "payment", "usb",
                        "bluetooth", "serial", "hid", "midi")
)

WEB_HEADERS = {
    "Content-Security-Policy": CONTENT_SECURITY_POLICY,
    "Permissions-Policy": PERMISSIONS_POLICY,
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Resource-Policy": "same-origin",
}


def is_website_path(path: str, api_prefix: str) -> bool:
    return not (path.startswith(api_prefix) or path in {"/health", "/docs", "/openapi.json"})


def mount_website(app: FastAPI, root: str) -> bool:
    """Serves the website at "/" if [root] holds a web build. Called after
    the API routes, so they always win."""
    if not root or not (Path(root) / "index.html").is_file():
        return False
    app.mount("/", StaticFiles(directory=root, html=True), name="website")
    return True
