# Pinned PDFium (Windows build)

The `printing` package downloads a prebuilt PDFium from
[bblanchon/pdfium-binaries](https://github.com/bblanchon/pdfium-binaries)
while configuring the Windows build, without checking it. Under ADR-010 we:

- pin the version (`TIJORI_PDFIUM_VERSION` in `pdfium_pin.cmake`, now
  `chromium/5200`);
- check every extracted file against `pdfium-win-<arch>.sha256` before the
  plugin uses anything from the download. A missing, changed or extra file
  stops the build.

## Making or updating the hash files

From `mobile/`, on a network that can reach GitHub release downloads:

```
python -I tool/pin_pdfium.py
```

or with archives downloaded another way:

```
python -I tool/pin_pdfium.py --archive x64=pdfium-win-x64.tgz --archive arm64=pdfium-win-arm64.tgz
```

The script checks the archive sizes against the ones GitHub publishes for the
release, then writes the hash files. Review the diff, and get a second person
to compare the archive hashes from their own download, before committing.

To move to a newer PDFium: change `TIJORI_PDFIUM_VERSION` and `VERSION` /
`EXPECTED_SIZES` in the script together, regenerate, review.
