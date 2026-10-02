"""Tijori.ai FastAPI application entrypoint."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api import auth, categories, emergency, families, flows, privacy, records, sharing
from app.core.config import get_settings
from app.core.db import init_db

settings = get_settings()


def create_app() -> FastAPI:
    app = FastAPI(
        title=settings.app_name,
        version="0.1.0",
        description="Zero-knowledge Family Information, Continuity & Support Platform API.",
    )
    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],  # tighten in prod; Flutter client calls via gateway
        allow_methods=["*"],
        allow_headers=["*"],
    )

    prefix = settings.api_v1_prefix
    app.include_router(auth.router, prefix=prefix, tags=["auth"])
    app.include_router(families.router, prefix=prefix, tags=["families"])
    app.include_router(categories.router, prefix=prefix, tags=["categories"])
    app.include_router(records.router, prefix=prefix, tags=["records"])
    app.include_router(sharing.router, prefix=prefix, tags=["sharing"])
    app.include_router(emergency.router, prefix=prefix, tags=["emergency"])
    app.include_router(flows.router, prefix=prefix, tags=["flows"])
    app.include_router(privacy.router, prefix=prefix, tags=["privacy"])

    @app.get("/health", tags=["ops"])
    def health() -> dict:
        return {"status": "ok", "zero_knowledge": settings.zero_knowledge}

    @app.on_event("startup")
    def _startup() -> None:
        init_db()

    return app


app = create_app()
