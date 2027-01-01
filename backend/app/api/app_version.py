"""Which app builds may still be used, for the in-app update.

Public, before anyone signs in, and nothing about any account: the app asks
at start whether it must update (below the minimum build) and, on iPhone,
whether a newer build exists. Android learns about newer builds from Google
Play itself. Settings: TIJORI_MIN_ANDROID_BUILD, TIJORI_MIN_IOS_BUILD,
TIJORI_LATEST_IOS_BUILD (0 = nothing), and TIJORI_APPLE_APP_ID for the App
Store page.

This is a convenience, not a security control: a modified old app can
ignore it.
"""
from __future__ import annotations

from fastapi import APIRouter

from app.core.config import get_settings

router = APIRouter()


@router.get("/app/version")
def app_version() -> dict:
    s = get_settings()
    # Tijori's App Store number (TIJORI_APPLE_APP_ID), so the iPhone app can
    # open its App Store page; digits only, else "".
    store_id = s.apple_app_id.strip()
    return {
        "android": {"min": max(s.min_android_build, 0)},
        "ios": {"min": max(s.min_ios_build, 0), "latest": max(s.latest_ios_build, 0),
                "store_id": store_id if store_id.isdigit() else ""},
    }
