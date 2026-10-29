"""Seals and lists a web build for release (ADR-008 Part 3).

    python -I tool/finish_web_build.py build/web [--commit <sha>]
    python -I tool/finish_web_build.py --compare a.json b.json

1. Integrity (SRI): each <script src> in index.html gets the SHA-384 of its
   file, so the browser refuses a changed copy. (Flutter's loader fetches
   main.dart.js and the graphics engine itself; those are covered by the
   Content Security Policy and by the list below.)
2. Release check codes: .well-known/tijori-release.json lists every file's
   SHA-256 and one overall code (SHA-256 of the sorted "path code" lines).
   Two builds of the same source must give the same overall code (CI checks);
   anyone can compare the website they got with the published list.
"""
from __future__ import annotations

import base64
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

MANIFEST = Path(".well-known") / "tijori-release.json"
SCRIPT = re.compile(r'<script src="([^"]+)"( async)?( integrity="[^"]*")?></script>')


def add_integrity(build: Path) -> list[str]:
    index = build / "index.html"
    html = index.read_text(encoding="utf-8")
    sealed = []

    def seal(m: re.Match) -> str:
        src = m.group(1)
        if "://" in src:
            sys.exit(f"index.html loads an outside script: {src}")
        digest = hashlib.sha384((build / src).read_bytes()).digest()
        sealed.append(src)
        sri = base64.b64encode(digest).decode()
        return f'<script src="{src}"{m.group(2) or ""} integrity="sha384-{sri}"></script>'

    html = SCRIPT.sub(seal, html)
    if not sealed:
        sys.exit("index.html has no <script src> tags to seal")
    index.write_text(html, encoding="utf-8", newline="\n")
    return sealed


def file_codes(build: Path) -> dict[str, str]:
    return {
        p.relative_to(build).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in sorted(build.rglob("*"))
        if p.is_file() and p.relative_to(build) != MANIFEST
    }


def overall(codes: dict[str, str]) -> str:
    lines = "".join(f"{path} {code}\n" for path, code in sorted(codes.items()))
    return hashlib.sha256(lines.encode()).hexdigest()


def commit_id() -> str:
    try:
        return subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True,
                              text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def main() -> None:
    args = sys.argv[1:]
    if args[:1] == ["--compare"]:
        a, b = (json.loads(Path(p).read_text(encoding="utf-8")) for p in args[1:3])
        if a["overall"] != b["overall"]:
            differ = sorted(k for k in a["files"].keys() | b["files"].keys()
                            if a["files"].get(k) != b["files"].get(k))
            sys.exit(f"builds differ: {differ}")
        print(f"OK: identical builds ({a['overall']})")
        return
    build = Path(args[0] if args else "build/web")
    commit = args[args.index("--commit") + 1] if "--commit" in args else commit_id()
    sealed = add_integrity(build)
    codes = file_codes(build)
    out = build / MANIFEST
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps({
        "format": "tijori-release-v1",
        "commit": commit,
        "overall": overall(codes),
        "files": codes,
    }, indent=2) + "\n", encoding="utf-8", newline="\n")
    print(f"sealed {', '.join(sealed)}; {len(codes)} files; overall {overall(codes)}")


if __name__ == "__main__":
    main()
