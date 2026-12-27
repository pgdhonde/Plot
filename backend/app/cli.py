"""Operator CLI for partner onboarding.

Partners are provisioned out-of-band after vetting (KYB, contract, DPA), so
there is deliberately no HTTP endpoint for it.

    python -m app.cli create-partner "Lodha Group" builder property legal
    python -m app.cli list-partners
    python -m app.cli revoke-partner <partner_id>
    python -m app.cli send-reminders      # run daily (cron / Task Scheduler)
    python -m app.cli partner-upkeep      # run daily: erase expired partner
                                          # deliveries, send 5-day reminders
    python -m app.cli delete-account --email a@b.com --confirm a@b.com
    python -m app.cli consent-verify      # check the consent ledger chain
    python -m app.cli consent-purge       # remove rows past legal retention
    python -m app.cli update-partner <partner_id> --grievance "…"   # firm directory
    python -m app.cli update-partner <partner_id> --categories tax investments bank
    python -m app.cli support-list        # open messages and rights requests
    python -m app.cli support-show MSG-ABC234
    python -m app.cli support-reply MSG-ABC234 "Thanks, we have …"
    python -m app.cli support-close DP-XYZ789
    python -m app.cli backfill-tijori-ids # once: a Tijori ID for every user (ADR-022)
    python -m app.cli replace-tijori-id --email a@b.com --confirm a@b.com --reason "spam"
    python -m app.cli confirm-partner-key <partner_id> --public-key <base64 read out by the firm>
"""
from __future__ import annotations

import argparse
import base64
import binascii
import sys

from sqlalchemy import select

from app.core.db import SessionLocal, init_db
from app.models import Partner, User
from app.services.account_deletion import delete_account
from app.services.audit import record_event
from app.services import consent_ledger, partner_firms, partner_shares, support
from app.services import partner_staff_keys as staff_keys
from app.services.categories import CATEGORY_IDS
from app.services.partner_inbox import run_upkeep
from app.services.partners import (
    backfill_tijori_ids,
    create_partner,
    format_tijori_id,
    replace_tijori_id,
)
from app.services.reminders import send_daily_summaries


def delete_account_by_email(db, email: str, confirm: str) -> tuple[bool, str]:
    """Delete the account with [email] on the person's request (sent by
    email, as the public deletion page offers). Runs the same deletion as
    the in-app "Delete account". [confirm] must repeat the email exactly.
    """
    email = email.strip().lower()
    if not email or confirm.strip().lower() != email:
        return False, "the --confirm email doesn't match --email; nothing deleted"
    user = db.scalars(select(User).where(User.email == email)).first()
    if user is None:
        return False, "no account with that email; nothing deleted"
    counts = delete_account(db, user)
    record_event(db, None, "account.deleted_on_request", counts)
    return True, (
        f"deleted: {counts['records_deleted']} records, "
        f"{counts['families_deleted']} families"
    )


# update-partner flag -> Partner column (the firm directory, ADR-017 slice 2).
_DIRECTORY_FLAGS = {
    "phone": "contact_phone",
    "email": "contact_email",
    "website": "website",
    "address": "address",
    "privacy": "privacy_contact",
    "grievance": "grievance_contact",
}


def _print_support_item(db, item) -> None:
    from app.models import RightsRequest, SupportMessage  # noqa: PLC0415

    print(f"{item.reference}  status: {item.status}  from: {item.email}")
    print(f"opened {item.created_at:%Y-%m-%d %H:%M} UTC")
    if isinstance(item, RightsRequest):
        print(f"right: {support.RIGHT_LABELS.get(item.right, item.right)}\n")
        print(item.details)
        if item.response:
            print(f"\n--- our response ---\n{item.response}")
        return
    print(f"type: {support.KIND_LABELS.get(item.kind, item.kind)}  subject: {item.subject}")
    if item.partner_id:
        partner = db.get(Partner, item.partner_id)
        print(f"about firm: {partner.name if partner else item.partner_id}")
    for m in db.scalars(
        select(SupportMessage)
        .where(SupportMessage.thread_id == item.id)
        .order_by(SupportMessage.created_at)
    ).all():
        who = "Customer" if m.sender == "customer" else "Tijori"
        print(f"\n--- {who}, {m.created_at:%Y-%m-%d %H:%M} ---\n{m.body}")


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
    revoke.add_argument("--firm", help="ADR-017 slice 4: switch off only this Firm-Id "
                        "behind the portal partner_id, for good")

    # ADR-017 slice 4: firms behind a partner portal.
    portal = sub.add_parser(
        "set-partner-portal",
        help="mark a partner as a portal; set the address its firms' keys are fetched from "
        "(confirm the address with the partner team by phone first)",
    )
    portal.add_argument("partner_id")
    portal.add_argument("--key-url", required=True,
                        help="https address; Tijori fetches <key-url>/<firm id>/keys")
    sub.add_parser(
        "partner-keys-refresh",
        help="daily: fetch every portal firm's staff keys again and email the team "
        "the day's new firms and keys (safe to re-run)",
    )
    assign = sub.add_parser(
        "assign-portal-data",
        help="once, at the upgrade: move what the portal did before firms to its one firm",
    )
    assign.add_argument("partner_id", help="the portal")
    assign.add_argument("--firm-id", required=True)
    assign.add_argument("--firm-name", required=True)
    assign.add_argument("--firm-type", required=True,
                        help=f"one of: {', '.join(sorted(partner_firms.FIRM_KINDS))}")

    sub.add_parser("send-reminders", help="send today's email summaries (safe to re-run)")
    sub.add_parser(
        "partner-upkeep",
        help="erase partner deliveries past 30 days; remind 5 days before (ADR-017)",
    )

    erase = sub.add_parser(
        "delete-account", help="delete an account on the person's emailed request"
    )
    erase.add_argument("--email", required=True)
    erase.add_argument("--confirm", required=True, help="the same email again")

    sub.add_parser(
        "plan-upkeep",
        help="daily: end plans that are over, grace periods and reminders "
        "(ADR-018; safe to re-run)",
    )

    sub.add_parser(
        "file-upkeep",
        help="daily: drop unfinished chunked uploads, remove deleted files' chunks "
        "(ADR-023; safe to re-run)",
    )

    sub.add_parser("consent-verify", help="check the consent ledger chain (ADR-015)")
    sub.add_parser(
        "consent-purge",
        help="remove consent rows past TIJORI_CONSENT_RETENTION_YEARS (ADR-015)",
    )

    # ADR-017 slice 2: the firm directory, and messages and rights requests.
    update = sub.add_parser("update-partner", help="set a firm's directory details")
    update.add_argument("partner_id")
    for flag in _DIRECTORY_FLAGS:
        update.add_argument(f"--{flag}", help='"" clears it')
    update.add_argument(
        "--categories", nargs="+",
        help="replace the partner's categories; a portal's firms follow (ADR-017 slice 4)")

    sub.add_parser("support-list", help="open messages (MSG-) and rights requests (DP-)")
    show = sub.add_parser("support-show", help="read one; marks a new one as received")
    show.add_argument("reference")
    reply = sub.add_parser("support-reply", help="answer one (the customer sees it in the app)")
    reply.add_argument("reference")
    reply.add_argument("text")
    close = sub.add_parser("support-close", help="mark one resolved")
    close.add_argument("reference")

    # ADR-022: permanent Tijori IDs.
    sub.add_parser(
        "backfill-tijori-ids",
        help="give every user with encryption set up a Tijori ID (safe to re-run)",
    )
    replace = sub.add_parser(
        "replace-tijori-id", help="support only: replace a user's Tijori ID (abuse cases)"
    )
    replace.add_argument("--email", required=True)
    replace.add_argument("--confirm", required=True, help="the same email again")
    replace.add_argument("--reason", required=True, help="why, for the audit log")

    # ADR-017 slice 3: confirm a firm's encryption key, checked with the firm.
    confirm = sub.add_parser(
        "confirm-partner-key",
        help="after checking the whole public key with the firm by phone or in person",
    )
    confirm.add_argument("partner_id")
    confirm.add_argument("--public-key", required=True,
                         help="the base64 key exactly as the firm read it out")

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
                where = (f"  firm {p.external_id} of {p.parent_id}" if p.parent_id
                         else f"  portal, keys from {p.key_url}" if p.key_url else "")
                print(f"{p.id}  {p.status:8}  {p.kind:10}  {p.name}  "
                      f"{p.allowed_categories}{where}")
        elif args.command == "send-reminders":
            result = send_daily_summaries(db)
            print(f"sent {result['sent']}, skipped {result['skipped']}, failed {result['failed']}")
        elif args.command == "partner-upkeep":
            result = run_upkeep(db)
            print(f"expired {result['expired']}, reminded {result['reminded']} customers, "
                  f"history removed {result['history_purged']}, "
                  f"kept messages past retention removed {result['support_purged']}, "
                  f"shares expired {result['shares_expired']}, unfinished shares dropped "
                  f"{result['shares_abandoned']}, requests expired "
                  f"{result['shares_requests_expired']}, share history removed "
                  f"{result['shares_share_history_purged']}")
        elif args.command == "delete-account":
            ok, message = delete_account_by_email(db, args.email, args.confirm)
            print(message, file=sys.stdout if ok else sys.stderr)
            return 0 if ok else 1
        elif args.command == "plan-upkeep":
            from app.services.plans import (
                move_plans_on,
                send_grace_notices,
                send_plan_reminders,
            )

            from app.services import apple_notifications

            # ADR-018 phase 5: notifications Apple sent that we might have missed.
            caught = apple_notifications.catch_up(db)
            print(f"apple notifications replayed {caught['applied']}, "
                  f"skipped {caught['skipped']}, failed {caught['failed']}")
            in_grace = move_plans_on(db)
            result = send_plan_reminders(db)
            print(f"reminders sent {result['sent']}, skipped {result['skipped']}")
            notices = send_grace_notices(db)
            print(f"accounts in grace {in_grace}, grace notices sent {notices['sent']}")
            from app.services import plan_deletion

            run = plan_deletion.run(db)
            print(f"deletion ({run.mode}): due {run.due}, accounts deleted "
                  f"{run.deleted_accounts}, records {run.records}, files {run.files}, "
                  f"stopped {run.stopped}, skipped {run.skipped}")
            if run.stopped:
                return 3
        elif args.command == "file-upkeep":
            from app.services import stream_files

            result = stream_files.run_upkeep(db)
            print(f"unfinished uploads dropped {result['expired']}, deleted files removed "
                  f"{result['removed']}, leftovers removed {result['orphans']}")
        elif args.command == "consent-verify":
            ok, problem = consent_ledger.verify_chain(db)
            print("consent ledger: intact" if ok else f"consent ledger: BROKEN: {problem}")
            return 0 if ok else 1
        elif args.command == "consent-purge":
            removed = consent_ledger.purge_expired(db)
            record_event(db, None, "consent.purged", {"rows": removed})
            print(f"removed {removed} rows past the retention period")
        elif args.command == "update-partner":
            partner = db.get(Partner, args.partner_id)
            if partner is None:
                print("not found", file=sys.stderr)
                return 1
            if args.categories is not None:
                unknown = [c for c in args.categories if c not in CATEGORY_IDS]
                if unknown:
                    print(f"unknown categories: {', '.join(unknown)}", file=sys.stderr)
                    return 2
                if partner.parent_id is not None:
                    print("a firm's categories come from its type and its portal; "
                          "update the portal", file=sys.stderr)
                    return 2
                firms = partner_firms.set_categories(db, partner, args.categories)
                print(f"categories: {', '.join(partner.allowed_categories)}"
                      f" ({len(firms)} firm(s) behind it updated)")
            changed = []
            for flag, column in _DIRECTORY_FLAGS.items():
                value = getattr(args, flag)
                if value is not None:
                    setattr(partner, column, value.strip())
                    changed.append(column)
            db.commit()
            record_event(db, None, "partner.directory_updated",
                         {"partner_id": partner.id, "fields": changed})
            print(f"updated: {', '.join(changed) or 'nothing'}")
        elif args.command == "support-list":
            for item in support.open_items(db):
                kind = getattr(item, "kind", None) or getattr(item, "right", "")
                print(f"{item.reference:12} {item.status:10} {kind:12} "
                      f"{item.created_at:%Y-%m-%d}  {getattr(item, 'subject', '')}")
        elif args.command in {"support-show", "support-reply", "support-close"}:
            item = support.find(db, args.reference)
            if item is None:
                print("not found", file=sys.stderr)
                return 1
            if args.command == "support-show":
                support.mark_received(db, item)
                _print_support_item(db, item)
            elif args.command == "support-reply":
                support.staff_reply(db, item, args.text)
                print(f"{item.reference}: replied")
            else:
                support.close(db, item)
                print(f"{item.reference}: resolved")
        elif args.command == "backfill-tijori-ids":
            created, paused = backfill_tijori_ids(db)
            record_event(db, None, "tijori_id.backfilled",
                         {"created": created, "created_paused": paused})
            print(f"created {created} Tijori IDs ({paused} start paused: the user had "
                  "switched theirs off)")
        elif args.command == "replace-tijori-id":
            email = args.email.strip().lower()
            if args.confirm.strip().lower() != email or not args.reason.strip():
                print("--confirm must repeat --email, and --reason is required; "
                      "nothing changed", file=sys.stderr)
                return 1
            user = db.scalars(select(User).where(User.email == email)).first()
            if user is None:
                print("no account with that email; nothing changed", file=sys.stderr)
                return 1
            handle = replace_tijori_id(db, user.id)
            db.commit()
            record_event(db, user.id, "tijori_id.replaced_by_support",
                         {"reason": args.reason.strip()[:200]})
            print(f"new Tijori ID: {format_tijori_id(handle.handle)} "
                  "(the old one stopped working)")
        elif args.command == "revoke-partner" and args.firm:
            firm = db.scalars(select(Partner).where(
                Partner.parent_id == args.partner_id, Partner.external_id == args.firm,
            )).first()
            if firm is None:
                print("no such firm behind that portal", file=sys.stderr)
                return 1
            ended = partner_firms.disable_firm(db, firm, by="tijori_team")
            print(f"firm {args.firm} switched off for good ({ended} active shares ended)")
        elif args.command == "set-partner-portal":
            partner = db.get(Partner, args.partner_id)
            if partner is None:
                print("not found", file=sys.stderr)
                return 1
            try:
                url = partner_firms.check_key_url(args.key_url)
                staff_keys.check_portal(url)
                old = partner_firms.set_portal(db, partner, url)
            except partner_firms.KeyUrlError as e:
                print(f"{e}; nothing changed", file=sys.stderr)
                return 1
            except staff_keys.KeyFetchError as e:
                print(f"test call to {url}/{staff_keys.CHECK_FIRM_ID}/keys failed: {e}; "
                      "nothing changed", file=sys.stderr)
                return 1
            print(f"{partner.name} is a portal; firm keys come from {url}/<firm id>/keys"
                  + (f" (was {old})" if old and old != url else ""))
            if old and old != url:
                staff_keys.alert_team(
                    f"key address changed for {partner.name}",
                    f"Portal {partner.name} ({partner.id})\nwas: {old}\nnow: {url}\n\n"
                    "All its firms' staff keys are being fetched again.")
                result = staff_keys.refresh_all(db)
                print(f"keys fetched again: {len(result['changed'])} changed, "
                      f"{len(result['unchanged'])} unchanged, {len(result['failed'])} failed")
        elif args.command == "partner-keys-refresh":
            result = staff_keys.refresh_all(db)
            digest = staff_keys.daily_digest(db, result["failed"])
            if digest:
                staff_keys.alert_team("partner firms and staff keys today", digest)
            print(f"firms: {len(result['changed'])} changed, {len(result['unchanged'])} "
                  f"unchanged, {len(result['failed'])} failed")
            if digest:
                print(digest)
        elif args.command == "assign-portal-data":
            portal_row = db.get(Partner, args.partner_id)
            if portal_row is None or not partner_firms.is_portal(portal_row):
                print("not a portal (run set-partner-portal first)", file=sys.stderr)
                return 1
            try:
                firm, moved = partner_firms.assign_portal_data(
                    db, portal_row, args.firm_id, args.firm_name, args.firm_type)
            except partner_firms.FirmHeaderError as e:
                print(f"{e}; nothing changed", file=sys.stderr)
                return 1
            print(f"moved to {firm.name} ({firm.id}): "
                  + ", ".join(f"{k} {v}" for k, v in moved.items()))
        elif args.command == "revoke-partner":
            partner = db.get(Partner, args.partner_id)
            if partner is None:
                print("not found", file=sys.stderr)
                return 1
            partner.status = "revoked"
            ended = partner_shares.end_for_partner(db, partner.id)
            db.commit()
            record_event(db, None, "partner.revoked",
                         {"partner_id": partner.id, "shares_ended": ended})
            print(f"revoked ({ended} active shares ended)")
        elif args.command == "confirm-partner-key":
            partner = db.get(Partner, args.partner_id)
            if partner is None:
                print("not found", file=sys.stderr)
                return 1
            try:
                typed = base64.b64decode(args.public_key.strip(), validate=True)
            except (binascii.Error, ValueError):
                print("--public-key is not base64; nothing changed", file=sys.stderr)
                return 1
            if partner.enc_public_key is None or typed != partner.enc_public_key:
                record_event(db, None, "partner.key_confirm_failed",
                             {"partner_id": partner.id})
                print("that is not the key this firm registered; nothing changed",
                      file=sys.stderr)
                return 1
            if partner.enc_key_status != "confirmed":
                from datetime import datetime, timezone  # noqa: PLC0415

                partner.enc_key_status = "confirmed"
                partner.enc_key_confirmed_at = datetime.now(timezone.utc)
                db.commit()
                record_event(db, None, "partner.key_confirmed",
                             {"partner_id": partner.id, "key_version": partner.enc_key_version})
            print(f"confirmed key version {partner.enc_key_version}; customers can share now")
        return 0
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())
