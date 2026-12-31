"""Tijori.ai FastAPI application entrypoint."""
from __future__ import annotations

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware

from app.api import (
    activities,
    app_version,
    attachments,
    auth,
    categories,
    crypto,
    emergency,
    families,
    deliveries,
    flows,
    partner_shares,
    instructions,
    linking,
    password_reset,
    plans,
    privacy,
    records,
    recovery,
    sharing,
    stream_files,
    support,
)
from app.core.config import get_settings
from app.core.proxy import TrustedProxyMiddleware
from app.core.web import WEB_HEADERS, is_website_path, mount_website
from app.core.db import init_db

settings = get_settings()


def create_app() -> FastAPI:
    app = FastAPI(
        title=settings.app_name,
        version="0.2.0",
        description=(
            "Zero-knowledge Family Information, "
            "Continuity & Support Platform API."
        ),
        # Interactive docs expose the full attack surface; keep them to dev.
        docs_url="/docs" if settings.environment == "development" else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.environment == "development" else None,
    )

    @app.middleware("http")
    async def security_headers(request: Request, call_next):
        response = await call_next(request)
        response.headers.setdefault("X-Content-Type-Options", "nosniff")
        response.headers.setdefault("X-Frame-Options", "DENY")
        response.headers.setdefault("Referrer-Policy", "no-referrer")
        # Only Tijori's own code may run (ADR-008), on every response.
        for name, value in WEB_HEADERS.items():
            response.headers.setdefault(name, value)
        if is_website_path(request.url.path, settings.api_v1_prefix):
            # Website files: the browser re-checks each time, so a release
            # reaches everyone at once.
            response.headers.setdefault("Cache-Control", "no-cache")
        else:
            # API responses carry ciphertext and metadata; never cache them.
            response.headers.setdefault("Cache-Control", "no-store")
        if settings.environment != "development":
            response.headers.setdefault(
                "Strict-Transport-Security", "max-age=63072000; includeSubDomains"
            )
        return response

    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origin_list,
        allow_methods=["*"],
        allow_headers=["*"],
    )
    # Added last, so it runs first: everything after sees the real visitor.
    if settings.trusted_proxy_hops:
        app.add_middleware(TrustedProxyMiddleware, hops=settings.trusted_proxy_hops)

    prefix = settings.api_v1_prefix

    # Authentication
    app.include_router(
        auth.router,
        prefix=prefix,
        tags=["auth"],
    )
    app.include_router(
        password_reset.router,
        prefix=prefix,
        tags=["auth"],
    )

    # Which app builds may still be used (in-app update)
    app.include_router(
        app_version.router,
        prefix=prefix,
        tags=["app"],
    )

    # Plans (ADR-018)
    app.include_router(
        plans.router,
        prefix=prefix,
        tags=["plans"],
    )

    # Zero-knowledge crypto V2
    app.include_router(
        crypto.router,
        prefix=prefix,
        tags=["crypto"],
    )

    # Families
    app.include_router(
        families.router,
        prefix=prefix,
        tags=["families"],
    )

    # Categories
    app.include_router(
        categories.router,
        prefix=prefix,
        tags=["categories"],
    )

    # Records
    app.include_router(
        records.router,
        prefix=prefix,
        tags=["records"],
    )

    # Sharing
    app.include_router(
        sharing.router,
        prefix=prefix,
        tags=["sharing"],
    )

    # Emergency access
    app.include_router(
        emergency.router,
        prefix=prefix,
        tags=["emergency"],
    )

    # Workflows / continuity flows
    app.include_router(
        flows.router,
        prefix=prefix,
        tags=["flows"],
    )

    # Privacy / consent
    app.include_router(
        privacy.router,
        prefix=prefix,
        tags=["privacy"],
    )

    # Tasks, reminders, alerts and risks
    app.include_router(
        activities.router,
        prefix=prefix,
        tags=["activities"],
    )

    # Family instructions and daily check-ins (ADR-001)
    app.include_router(
        instructions.router,
        prefix=prefix,
        tags=["instructions"],
    )

    # Encrypted attachments + field updates
    app.include_router(
        attachments.router,
        prefix=prefix,
        tags=["attachments"],
    )
    # Files encrypted in chunks (ADR-023)
    app.include_router(
        stream_files.router,
        prefix=prefix,
        tags=["attachments"],
    )

    # Vendor deliveries + user inbox
    app.include_router(
        deliveries.router,
        prefix=prefix,
        tags=["deliveries"],
    )
    # ADR-017 slice 3: customer-to-partner sharing and partner requests
    app.include_router(
        partner_shares.router,
        prefix=prefix,
        tags=["partner-shares"],
    )

    # Messages and rights requests to Tijori (ADR-017 slice 2)
    app.include_router(
        support.router,
        prefix=prefix,
        tags=["support"],
    )

    # Recovery with backup codes (ADR-006)
    app.include_router(
        recovery.router,
        prefix=prefix,
        tags=["recovery"],
    )

    # Linking a device from a trusted one (ADR-007)
    app.include_router(
        linking.router,
        prefix=prefix,
        tags=["devices"],
    )

    @app.get("/health", tags=["ops"])
    def health() -> dict:
        return {
            "status": "ok",
            "zero_knowledge": settings.zero_knowledge,
            "crypto_version": 2,
        }

    # The website, last: API routes always win (ADR-008).
    mount_website(app, settings.web_root)

    @app.on_event("startup")
    def _startup() -> None:
        init_db()

    return app


app = create_app()