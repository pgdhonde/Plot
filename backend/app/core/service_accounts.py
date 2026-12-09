"""Google service-account keys (Play billing, Firebase push).

Each key can come from a secret setting holding the JSON itself (AWS:
injected from Secrets Manager, ADR-019) or from a file path (Render's secret
files). The setting wins when both are set. Errors never log the key.
"""
from __future__ import annotations

import json
import logging
from pathlib import Path

log = logging.getLogger("tijori.service_accounts")


def load(inline_json: str, path: str, setting: str) -> dict | None:
    """The key as a dict, or None when neither is set or it can't be read.

    [setting] is the name used in the error message, e.g. "TIJORI_FCM_CREDENTIALS".
    """
    if inline_json.strip():
        try:
            data = json.loads(inline_json)
        except ValueError:
            log.error("%s_JSON isn't valid JSON", setting)
            return None
        if not isinstance(data, dict):
            log.error("%s_JSON isn't a JSON object", setting)
            return None
        return data
    if not path:
        return None
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        log.error("%s_FILE can't be read", setting)
        return None
    return data if isinstance(data, dict) else None
