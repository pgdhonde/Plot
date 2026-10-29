"""The visitor's real address behind a hosting proxy (e.g. Render).

Behind a proxy every connection comes from the proxy, so the per-address
limits (signups, partner deliveries) would lump all visitors together. Each
proxy appends the address it received the request from to X-Forwarded-For;
the entry ``hops`` places from the right is the one our nearest trusted proxy
saw. Entries further left came from the visitor and could be made up, so they
are never used.
"""
from __future__ import annotations

from starlette.types import ASGIApp, Receive, Scope, Send


def forwarded_client(header: str, hops: int) -> str | None:
    """The trusted entry of an X-Forwarded-For value, or None."""
    entries = [e.strip() for e in header.split(",") if e.strip()]
    if hops < 1 or len(entries) < hops:
        return None
    return entries[-hops]


class TrustedProxyMiddleware:
    """Sets the request's client address from X-Forwarded-For."""

    def __init__(self, app: ASGIApp, hops: int) -> None:
        self.app = app
        self.hops = hops

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] in ("http", "websocket") and self.hops > 0:
            values = [v.decode("latin-1") for k, v in scope["headers"]
                      if k == b"x-forwarded-for"]
            client = forwarded_client(",".join(values), self.hops)
            if client is not None:
                scope["client"] = (client, 0)
        await self.app(scope, receive, send)
