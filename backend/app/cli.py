"""Operator CLI for partner onboarding.

Partners are provisioned out-of-band after vetting (KYB, contract, DPA), so
there is deliberately no HTTP endpoint for it.

    python -m app.cli create-partner "Lodha Group" builder property legal
    python -m app.cli list-partners
    python -m app.cli revoke-partner <partner_id>
    python -m app.cli send-reminders      # run daily (cron / Task Scheduler)
"""
from __future__ import annotations

import argparse
import sys

from sqlalchemy import select

from app.core.db import SessionLocal, init_db
from app.models import Partner
from app.services.audit import record_event
from app.services.categories import CATEGORY_IDS
from app.services.partners import create_partner
from app.services.reminders import send_daily_summaries


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.cli")
    sub = parser.add_subparsers(dest="command", required=True)

    create = sub.add_parser("create-partner")
    create.add_argument("name")
    create.add_argument("kind", help="e.g. builder, bank, insurer, utility")
    create.add_argument("categories", nargs="+", help="categories it may deliver into")

    sub.add_parser("list-partners")

    revoke = sub.add_parser("revoke-partner")
    revoke.add_argument("partner_id")

    sub.add_parser("send-reminders", help="send today's email summaries (safe to re-run)")

    args = parser.parse_args(argv)
    init_db()
    db = SessionLocal()
    try:
        if args.command == "create-partner":
            unknown = [c for c in args.categories if c not in CATEGORY_IDS]
            if unknown:
                print(f"unknown categories: {', '.join(unknown)}", file=sys.stderr)
                return 2
            partner, api_key = create_partner(db, args.name, args.kind, args.categories)
            record_event(
                db, None, "partner.created",
                {"partner_id": partner.id, "categories": args.categories},
            )
            print(f"partner_id: {partner.id}")
            print(f"api_key:    {api_key}")
            print("Store the API key in the partner's secret manager now; it is not shown again.")
        elif args.command == "list-partners":
            for p in db.scalars(select(Partner)).all():
                print(f"{p.id}  {p.status:8}  {p.kind:10}  {p.name}  {p.allowed_categories}")
        elif args.command == "send-reminders":
            result = send_daily_summaries(db)
            print(f"sent {result['sent']}, skipped {result['skipped']}, failed {result['failed']}")
        elif args.command == "revoke-partner":
            partner = db.get(Partner, args.partner_id)
            if partner is None:
                print("not found", file=sys.stderr)
                return 1
            partner.status = "revoked"
            db.commit()
            record_event(db, None, "partner.revoked", {"partner_id": partner.id})
            print("revoked")
        return 0
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())
