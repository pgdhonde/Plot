"""Checks the web build loads nothing from outside Tijori (ADR-008).

Run after `flutter build web --no-web-resources-cdn`:

    python -I tool/check_web_build.py build/web

Every web address in the built files must be either:
- a help link that only appears inside an error or log message (listed
  below, each with where it comes from), or
- one of Flutter's two built-in Google addresses — the graphics engine and
  the fallback fonts — and then only while the build overrides them
  (useLocalCanvasKit, and a local fontFallbackBaseUrl), or
- a link the user clicks to open in a new tab (listed below).

Anything else fails the build. The website's Content Security Policy
(ADR-008 Part 3) then enforces the same rule in the browser.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

URL = re.compile(r"""https?://[A-Za-z0-9._:-]+[^"'`\s)<>\\]*""")

# Text-only links in messages from Flutter and packages; never loaded.
MESSAGE_LINKS = {
    "https://github.com/flutter/flutter/issues/156910",  # engine message
    "https://github.com/flutter/flutter/issues/30701.",  # engine message
    "https://github.com/bluefireteam/audioplayers/blob/main/troubleshooting.md",
    "https://pub.dev/packages/flutter_secure_storage#configure-web-version",
    "https://pub.dev/",  # package error text
    "https://opensource.adobe.com/dc-acrobat-sdk-docs/pdfstandards/PDF32000_2008.pdf#page=374",
    # The pdf package's "/Producer" label written into each PDF it makes
    # (Download my data, ADR-018 §5); text in the file, never fetched.
    "https://github.com/DavBfr/dart_pdf",
    "https://flutter.dev/to/web-multiview-runwidget",
    "https://firebase.google.com/docs/flutter/setup",
    "https://docs.flutter.dev/development/platform-integration/web/initialization",
    "https://docs.flutter.dev/cookbook/design/fonts",
    "https://api.flutter.dev/flutter/material/Scaffold/of.html",
    "http://127.0.0.1:8000",  # development API default (main.dart)
}

# Links on the sign-in page (lib/widgets/web_sign_in_layout.dart) that open
# in a new tab only when the user clicks them (noopener, noreferrer); the
# page never fetches them. Exact addresses: any other link still fails.
CLICKED_LINKS = {
    "https://play.google.com/store/apps/details?id=ai.tijori.tijori",
    "https://tijori.ai/",
    "https://tijori.ai/privacy",
}

# Flutter's defaults, allowed only while overridden in flutter_bootstrap.js.
ENGINE_DEFAULTS = {
    "https://www.gstatic.com/flutter-canvaskit": '"useLocalCanvasKit":true',
    "https://fonts.gstatic.com/s/": 'fontFallbackBaseUrl: "assets/fonts/fallback/"',
}

SCANNED = {".js", ".mjs", ".html", ".json"}


def check(build: Path) -> list[str]:
    problems = []
    bootstrap = (build / "flutter_bootstrap.js").read_text(encoding="utf-8", errors="replace")
    for path in sorted(build.rglob("*")):
        if path.suffix not in SCANNED or not path.is_file():
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for url in sorted(set(URL.findall(text))):
            if url in MESSAGE_LINKS or url in CLICKED_LINKS:
                continue
            override = ENGINE_DEFAULTS.get(url)
            if override is not None:
                if override not in bootstrap:
                    problems.append(f"{url} is used: flutter_bootstrap.js lacks {override}")
                continue
            problems.append(f"{path.relative_to(build)}: outside address {url}")
    return problems


def main() -> None:
    build = Path(sys.argv[1] if len(sys.argv) > 1 else "build/web")
    if not (build / "flutter_bootstrap.js").exists():
        sys.exit(f"{build} is not a Flutter web build")
    problems = check(build)
    for p in problems:
        print("FAIL", p)
    if problems:
        sys.exit(1)
    print(f"OK: {build} loads nothing from outside Tijori.")


if __name__ == "__main__":
    main()
