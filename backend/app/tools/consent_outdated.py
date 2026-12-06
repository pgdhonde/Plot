"""Accounts whose latest Privacy Notice consent is on an older version
(ADR-015), so the team knows whom to email about the new notice.

    python -m app.tools.consent_outdated          # emails, one per line
    python -m app.tools.consent_outdated --count  # just the number

Prints email addresses: run it on the server only and don't paste the
output into chats, tickets or logs.
"""
from __future__ import annotations

import argparse

from sqlalchemy import select

from app.core.db import SessionLocal, init_db
from app.models import User
from app.services.consent_ledger import current_notice, outdated_accounts


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.tools.consent_outdated")
    parser.add_argument("--count", action="store_true", help="print only how many")
    args = parser.parse_args(argv)
    init_db()
    db = SessionLocal()
    try:
        ids = outdated_accounts(db)
        # Deleted accounts can't be emailed.
        emails = sorted(
            db.scalars(select(User.email).where(User.id.in_(ids), User.status == "active")).all()
        ) if ids else []
        if args.count:
            print(f"{len(emails)} accounts on an older notice than "
                  f"{current_notice('privacy_notice')}")
        else:
            for e in emails:
                print(e)
        return 0
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())
