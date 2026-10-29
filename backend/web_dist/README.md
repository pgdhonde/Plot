# Website files (ADR-008)

The deploy step puts the checked website here: the `tijori-web-<commit>`
artifact from Mobile CI (built once, nothing loaded from outside, scripts
sealed, release check codes in `.well-known/tijori-release.json`,
reproducible). The image copies this folder and serves it at "/"
(`TIJORI_WEB_ROOT`); with no `index.html` here, the backend serves only the
API.

Never build or edit these files by hand: the published check codes must match
what is served.
