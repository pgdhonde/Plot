"""Write the pinned PDFium hashes for the Windows build (ADR-010).

The `printing` plugin downloads PDFium from
https://github.com/bblanchon/pdfium-binaries during the Windows build;
windows/pdfium/pdfium_pin.cmake checks every extracted file against the
hashes this script writes to windows/pdfium/pdfium-win-<arch>.sha256.

Usage (from mobile/), on a network that can reach GitHub release downloads:

    python -I tool/pin_pdfium.py                 # downloads x64 and arm64
    python -I tool/pin_pdfium.py --archive x64=path/to/pdfium-win-x64.tgz

Review the printed archive hashes and sizes against the release page before
committing the .sha256 files. Nothing from the archive is executed.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import re
import sys
import tarfile
import urllib.request
from pathlib import Path

VERSION = "5200"  # keep in step with TIJORI_PDFIUM_VERSION in pdfium_pin.cmake
URL = ("https://github.com/bblanchon/pdfium-binaries/releases/download/"
       "chromium/{version}/pdfium-win-{arch}.tgz")
# Sizes reported by the GitHub API for chromium/5200 (assets last updated
# 2022-07-25): a quick cross-check that the download is the published file.
EXPECTED_SIZES = {"x64": 2629624, "arm64": 2504361}
OUT = Path(__file__).resolve().parent.parent / "windows" / "pdfium"


def manifest(archive: bytes) -> list[str]:
    lines = []
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        for member in sorted(tar.getmembers(), key=lambda m: m.name):
            if not member.isfile():
                continue
            name = member.name.removeprefix("./")
            if name.startswith("/") or ".." in Path(name).parts:
                sys.exit(f"refusing unsafe path in archive: {member.name}")
            data = tar.extractfile(member).read()
            lines.append(f"{hashlib.sha256(data).hexdigest()}  {name}")
    return lines


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--archive", action="append", default=[],
                        metavar="ARCH=PATH", help="use a downloaded archive")
    args = parser.parse_args()
    given = dict(a.split("=", 1) for a in args.archive)

    for arch in ("x64", "arm64"):
        if arch in given:
            data = Path(given[arch]).read_bytes()
        else:
            url = URL.format(version=VERSION, arch=arch)
            print(f"downloading {url}")
            data = urllib.request.urlopen(url, timeout=180).read()
        size_ok = len(data) == EXPECTED_SIZES[arch]
        print(f"{arch}: {len(data)} bytes "
              f"({'matches' if size_ok else 'DOES NOT MATCH'} the published size), "
              f"archive sha256 {hashlib.sha256(data).hexdigest()}")
        if not size_ok:
            sys.exit(f"{arch}: unexpected size; not writing hashes")
        lines = manifest(data)
        if not any(re.search(r"pdfium\.dll$", l) for l in lines):
            sys.exit(f"{arch}: no pdfium.dll in the archive")
        out = OUT / f"pdfium-win-{arch}.sha256"
        out.write_text(
            f"# PDFium chromium/{VERSION} pdfium-win-{arch}.tgz — "
            f"archive sha256 {hashlib.sha256(data).hexdigest()}\n"
            + "\n".join(lines) + "\n",
            encoding="utf-8", newline="\n",
        )
        print(f"wrote {out} ({len(lines)} files)")


if __name__ == "__main__":
    main()
