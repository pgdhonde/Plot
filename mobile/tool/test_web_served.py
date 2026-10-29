"""The website as the backend serves it, in a real browser (ADR-008 Part 3).

    python -I tool/test_web_served.py build/web --python <backend python>

Starts the Tijori backend serving [build] (TIJORI_WEB_ROOT), checks the
security headers, then opens the site in headless Chrome:
1. The real build must render with no security-policy or integrity refusals.
2. A tampered copy — an inline script, an outside script and a changed
   tijori_keys.js — must be refused by the browser for each of the three.
Set CHROME to the browser's path if it isn't found.
"""
from __future__ import annotations

import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[2] / "backend"
CHROMES = [
    os.environ.get("CHROME", ""),
    shutil.which("google-chrome") or "",
    shutil.which("chromium") or "",
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
]
HEADERS = ["Content-Security-Policy", "Permissions-Policy", "X-Frame-Options",
           "X-Content-Type-Options", "Referrer-Policy", "Cross-Origin-Opener-Policy"]


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Served:
    """The backend serving one website folder."""

    def __init__(self, python: str, root: Path, workdir: Path):
        self.port = free_port()
        env = {**os.environ, "TIJORI_WEB_ROOT": str(root),
               "TIJORI_DATABASE_URL": f"sqlite:///{workdir / 'e2e.db'}"}
        self.proc = subprocess.Popen(
            [python, "-m", "uvicorn", "app.main:app", "--port", str(self.port)],
            cwd=BACKEND, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.url = f"http://127.0.0.1:{self.port}/"
        for _ in range(60):
            try:
                urllib.request.urlopen(self.url + "health", timeout=2)
                return
            except OSError:
                time.sleep(0.5)
        self.stop()
        sys.exit("the backend did not start")

    def stop(self) -> None:
        self.proc.terminate()
        self.proc.wait(timeout=30)


def browser_console(chrome: str, url: str) -> tuple[str, str]:
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        out = subprocess.run(
            [chrome, "--headless=new", "--disable-gpu", "--no-first-run",
             f"--user-data-dir={profile}", "--enable-logging=stderr", "--v=0",
             "--virtual-time-budget=20000", "--dump-dom", url],
            capture_output=True, text=True, timeout=180)
    return out.stdout, out.stderr


def refusals(console: str) -> list[str]:
    return [line for line in console.splitlines()
            if "Refused to" in line or "Content Security Policy" in line
            or "valid digest" in line or "integrity" in line.lower()]


def main() -> None:
    args = sys.argv[1:]
    build = Path(args[0]).resolve()
    python = args[args.index("--python") + 1] if "--python" in args else sys.executable
    chrome = next((c for c in CHROMES if c and Path(c).exists()), None)
    if chrome is None:
        sys.exit("Chrome not found; set CHROME")
    failures = []
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
        work_path = Path(work)

        # 1. The real build.
        served = Served(python, build, work_path)
        try:
            with urllib.request.urlopen(served.url) as r:
                missing = [h for h in HEADERS if not r.headers.get(h)]
                csp = r.headers.get("Content-Security-Policy", "")
            if missing:
                failures.append(f"headers missing: {missing}")
            if "script-src 'self' 'wasm-unsafe-eval'" not in csp:
                failures.append(f"unexpected script policy: {csp}")
            dom, console = browser_console(chrome, served.url)
            if "flutter-view" not in dom:
                failures.append("the app did not render")
            failures += [f"real build: {line}" for line in refusals(console)]
        finally:
            served.stop()

        # 2. A tampered copy: every change must be refused.
        bad = work_path / "tampered"
        shutil.copytree(build, bad)
        index = bad / "index.html"
        index.write_text(index.read_text(encoding="utf-8").replace(
            "<body>",
            '<body><script>window.injected = 1</script>'
            '<script src="https://cdn.example.com/x.js"></script>', 1), encoding="utf-8")
        keys = bad / "tijori_keys.js"
        keys.write_text(keys.read_text(encoding="utf-8") + "\n// changed\n", encoding="utf-8")
        served = Served(python, bad, work_path)
        try:
            _, console = browser_console(chrome, served.url)
        finally:
            served.stop()
        found = refusals(console)
        for what, needle in [("inline script", "inline script"),
                             ("outside script", "cdn.example.com"),
                             ("changed tijori_keys.js", "tijori_keys.js")]:
            if not any(needle in line for line in found):
                failures.append(f"tampered copy: the {what} was not refused")

    for f in failures:
        print("FAIL", f)
    if failures:
        sys.exit(1)
    print("OK: served with the security headers; the real build runs cleanly; "
          "an inline script, an outside script and a changed file are refused.")


if __name__ == "__main__":
    main()
