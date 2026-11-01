"""Runs test/web/tijori_keys_test.html in headless Chrome (ADR-008 Part 2).

    python -I tool/test_browser_keys.py

Serves the mobile folder on a local port, opens the test page in a fresh
browser profile and waits for the page to post its results. Fails unless
every check passes. Set CHROME to the browser's path if it isn't found.
"""
from __future__ import annotations

import functools
import http.server
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CANDIDATES = [
    os.environ.get("CHROME", ""),
    shutil.which("google-chrome") or "",
    shutil.which("chromium") or "",
    shutil.which("chromium-browser") or "",
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
]
results: queue.Queue[str] = queue.Queue()


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_POST(self) -> None:  # noqa: N802 - http.server naming
        length = int(self.headers.get("Content-Length", 0))
        results.put(self.rfile.read(length).decode())
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args) -> None:
        pass


def main() -> None:
    chrome = next((c for c in CANDIDATES if c and Path(c).exists()), None)
    if chrome is None:
        sys.exit("Chrome not found; set CHROME")
    server = http.server.ThreadingHTTPServer(
        ("127.0.0.1", 0), functools.partial(Handler, directory=str(ROOT)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/test/web/tijori_keys_test.html"
    # A fresh, empty browser. Chrome may still be writing its profile as
    # the folder is removed, so leftovers are not an error.
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        browser = subprocess.Popen(
            [chrome, "--headless=new", "--disable-gpu", "--no-first-run",
             "--no-default-browser-check", f"--user-data-dir={profile}", url],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            result = results.get(timeout=60)
        except queue.Empty:
            result = "no result within 60 seconds"
        finally:
            browser.terminate()
            browser.wait(timeout=30)
    server.shutdown()
    print(result)
    if "RESULT: PASS" not in result:
        sys.exit(1)


if __name__ == "__main__":
    main()
