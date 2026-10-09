"""Guided-flow blueprints: six planning steps per category action (R18).

Every flow has exactly six steps. Steps 1-2 are preparation; from step 3 on
the family must first record who has authority to act (the authority gate in
app/api/flows.py). Common actions (sell, rent, borrow, renew, claim, update
nominee, succession, transfer) have written-out steps; any other category
action gets a generic plan worded for it. Every category also gets an
"If something happens" emergency flow.

These are planning aids only — not legal, tax or financial advice.
"""
from __future__ import annotations

import re

from app.services.categories import by_id

TOTAL_STEPS = 6
AUTHORITY_GATE_STEP = 2  # 0-indexed: steps 3-6 need recorded authority


def _step(title: str, guidance: str, documents=(), people=()) -> dict:
    return {
        "title": title,
        "guidance": guidance,
        "documents": list(documents),
        "people": list(people),
    }


# Written-out plans, matched to a category action by keyword.
_CURATED: list[tuple[tuple[str, ...], str, list[dict]]] = [
    (
        ("sell",),
        "Plan a sale and record each step so the family can follow it.",
        [
            _step("Confirm ownership and dues",
                  "Check whose name it is in, any loans or liens against it, and pending dues.",
                  ["Title / ownership papers", "Loan statements", "Latest tax or dues receipts"],
                  ["Owner"]),
            _step("Gather documents",
                  "Collect originals and copies a buyer or registrar will ask for.",
                  ["Purchase deed or invoice", "ID and address proof", "NOC from society or lender"],
                  ["Owner", "Family coordinator"]),
            _step("Get a valuation",
                  "Get an independent estimate so the price is fair; note who valued it.",
                  ["Valuation report"], ["Valuer", "Estate agent or dealer"]),
            _step("Find a buyer and agree terms",
                  "Agree price, payment schedule and handover date in writing.",
                  ["Offer letter / token receipt"], ["Buyer", "Broker", "Lawyer"]),
            _step("Execute and register the transfer",
                  "Sign and register the sale; confirm the money is received in full.",
                  ["Sale deed", "Payment proof", "Registration receipt"], ["Lawyer", "Sub-registrar"]),
            _step("Update records and taxes",
                  "Close linked utilities and insurance, update Tijori, and plan capital-gains tax.",
                  ["Closure confirmations", "Capital-gains computation"], ["CA", "Owner"]),
        ],
    ),
    (
        ("rent", "lease", "homestay", "airbnb"),
        "Put it on rent safely and keep the agreement and tenant details together.",
        [
            _step("Decide rent and terms",
                  "Compare local rents; decide deposit, lock-in, maintenance and notice period.",
                  [], ["Owner", "Estate agent"]),
            _step("Prepare the property and papers",
                  "Fix repairs, check society rules for renting, and gather ownership proof.",
                  ["Ownership proof", "Society NOC (if required)"], ["Owner"]),
            _step("Verify the tenant",
                  "Check ID, employment and references; complete police verification.",
                  ["Tenant KYC", "Police verification form"], ["Estate agent"]),
            _step("Sign and register the agreement",
                  "Use a written agreement; register it where the law requires.",
                  ["Rent / leave-and-licence agreement", "Stamp duty receipt"], ["Lawyer"]),
            _step("Hand over and record the inventory",
                  "Note meter readings, keys and fittings handed over, with photos.",
                  ["Inventory list", "Meter readings"], ["Owner", "Tenant"]),
            _step("Set up collection and renewals",
                  "Record where rent is paid, set a reminder for renewal, and plan income tax.",
                  ["Bank account for rent"], ["CA"]),
        ],
    ),
    (
        ("loan", "pledge", "borrow"),
        "Raise funds against it and know exactly what is pledged and to whom.",
        [
            _step("Decide how much and why",
                  "Write down the amount needed, the purpose and how it will be repaid.",
                  [], ["Owner", "Family"]),
            _step("Gather documents",
                  "Lenders ask for ownership, income and identity proof.",
                  ["Ownership papers", "Income proof", "KYC"], ["Owner"]),
            _step("Compare lenders",
                  "Compare interest, fees, prepayment terms and loan-to-value.",
                  ["Sanction letters / quotes"], ["Bank or NBFC", "Adviser"]),
            _step("Get valuation and sanction",
                  "Let the lender value the asset; read the sanction terms carefully.",
                  ["Valuation report", "Sanction letter"], ["Lender"]),
            _step("Sign and record the lien",
                  "Sign the agreement; note where originals are held by the lender.",
                  ["Loan agreement", "Lien / mortgage record"], ["Lender", "Lawyer"]),
            _step("Track repayments",
                  "Add the loan to Tijori with EMI date and account, and set reminders.",
                  ["Repayment schedule"], ["Owner"]),
        ],
    ),
    (
        ("renew", "reinvest", "withdraw at maturity"),
        "Decide what to do before it lapses or matures.",
        [
            _step("Check the dates and current terms",
                  "Note the renewal or maturity date and what the current terms are.",
                  ["Current policy / deposit document"], ["Owner"]),
            _step("Review what has changed",
                  "Has cover, family situation or rate changed since last time?",
                  [], ["Owner", "Spouse"]),
            _step("Compare options",
                  "Get at least two alternatives and compare cost, cover or return.",
                  ["Quotes"], ["Adviser", "Insurer or bank"]),
            _step("Decide and act",
                  "Renew, switch or withdraw; keep the payment proof.",
                  ["Payment receipt"], ["Owner"]),
            _step("Confirm the nominee",
                  "Make sure the nominee is current and recorded.",
                  ["Nomination form"], ["Owner"]),
            _step("Update Tijori and set the next reminder",
                  "Record the new reference and next date so nothing lapses.",
                  [], ["Owner"]),
        ],
    ),
    (
        ("claim",),
        "File a claim with everything the insurer will need, in order.",
        [
            _step("Note what happened",
                  "Write down the date, event and losses while they are fresh.",
                  ["Photos", "FIR or hospital papers if relevant"], ["Owner", "Family"]),
            _step("Gather documents",
                  "Collect the policy, bills and proofs the insurer lists.",
                  ["Policy document", "Bills and receipts", "ID proof"], ["Family coordinator"]),
            _step("Inform the insurer or TPA",
                  "Notify within the time limit in the policy; note the intimation number.",
                  ["Claim intimation reference"], ["Insurer / TPA", "Agent"]),
            _step("Submit the claim",
                  "Submit the form and documents; keep copies and the acknowledgement.",
                  ["Claim form", "Acknowledgement"], ["Agent"]),
            _step("Respond to queries",
                  "Answer any queries quickly; record what was asked and sent.",
                  [], ["Insurer / TPA"]),
            _step("Track settlement",
                  "Confirm the amount received and close or appeal the claim.",
                  ["Settlement letter"], ["Owner", "Ombudsman if disputed"]),
        ],
    ),
    (
        ("nominee",),
        "Make sure the right person is nominated and the institution has it.",
        [
            _step("Check the current nominee",
                  "Find who is nominated today, if anyone.", ["Existing nomination record"], ["Owner"]),
            _step("Decide who should be nominated",
                  "Consider your will and family situation; a nominee is not always the heir.",
                  [], ["Owner", "Spouse", "Adviser"]),
            _step("Get the form",
                  "Download or collect the institution's nomination form.",
                  ["Nomination form"], ["Bank / insurer / registrar"]),
            _step("Submit with witnesses",
                  "Fill, sign and submit; some forms need witnesses.",
                  ["Signed form", "Acknowledgement"], ["Witnesses"]),
            _step("Confirm it is updated",
                  "Check the statement or portal shows the new nominee.",
                  ["Updated statement"], ["Owner"]),
            _step("Tell the family",
                  "Let the nominee know, and record it in Tijori.", [], ["Nominee"]),
        ],
    ),
    (
        ("succession", "wishes", "executor", "handover", "update references"),
        "Plan who receives what and make sure it can actually happen.",
        [
            _step("List what is covered",
                  "List the assets, accounts and items this plan should cover.", [], ["Owner"]),
            _step("Collect existing documents",
                  "Find any existing will, nominations and ownership papers.",
                  ["Existing will", "Nominations", "Ownership papers"], ["Owner"]),
            _step("Take advice",
                  "Discuss succession and tax with a lawyer or CA.", [], ["Lawyer", "CA"]),
            _step("Draft or update",
                  "Draft the will or plan; confirm the executor agrees to act.",
                  ["Draft will"], ["Lawyer", "Executor"]),
            _step("Sign, witness and register",
                  "Sign with witnesses; register if advised and note where the original is kept.",
                  ["Signed will", "Registration receipt"], ["Witnesses", "Sub-registrar"]),
            _step("Tell the right people",
                  "Tell the executor where documents are; set a review date.",
                  [], ["Executor", "Family"]),
        ],
    ),
    (
        ("transfer",),
        "Move ownership to someone else with a clean paper trail.",
        [
            _step("Confirm current ownership",
                  "Check the registered owner and any liens or pending dues.",
                  ["Ownership papers"], ["Owner"]),
            _step("Agree the transfer",
                  "Decide to whom, why, and whether it is a gift, sale or inheritance.",
                  [], ["Owner", "Family"]),
            _step("Take advice on tax and stamp duty",
                  "Gifts and transfers can have tax or stamp duty; check before signing.",
                  [], ["CA", "Lawyer"]),
            _step("Prepare the transfer documents",
                  "Prepare the deed or forms the registrar or institution requires.",
                  ["Transfer deed / form", "KYC of both parties"], ["Lawyer"]),
            _step("Execute and register",
                  "Sign and register; collect the updated ownership record.",
                  ["Registration receipt", "Updated ownership record"], ["Registrar"]),
            _step("Update Tijori",
                  "Record the new owner and close or move linked records.", [], ["Owner"]),
        ],
    ),
]


def _generic(action: str) -> list[dict]:
    a = action.lower()
    return [
        _step("Understand where things stand",
              f"Before you {a}, note the current position from this record.", [], ["Owner"]),
        _step("Locate documents and information",
              f"Find the papers and references needed to {a}.", [], ["Family coordinator"]),
        _step("Take advice", f"Check with the right adviser or institution before you {a}.",
              [], ["Adviser"]),
        _step("Decide and prepare", f"Decide how to {a} and prepare what is needed.", [], ["Owner"]),
        _step("Act", f"{action} — record what was done and any reference number.", [], ["Owner"]),
        _step("Update records", "Update Tijori and tell the family what changed.", [], ["Family"]),
    ]


def _emergency(category_name: str) -> dict:
    name = category_name.lower()
    return {
        "id": "emergency",
        "title": "If something happens",
        "description": f"What the family should do with {name} if the owner can't act.",
        "steps": [
            _step("Confirm the situation",
                  "Note what happened and who is coordinating for the family.", [], ["Family"]),
            _step("Find the documents",
                  "Use this record to locate originals, account references and contacts.",
                  ["Documents listed on this record"], ["Family coordinator"]),
            _step("Establish who can act",
                  "Joint holder, nominee, power of attorney, or legal heir — each needs proof.",
                  ["Power of attorney", "Death certificate", "Legal heir certificate"],
                  ["Nominee", "Lawyer"]),
            _step("Contact the institution",
                  "Inform the bank, insurer, registrar or provider and ask what they need.",
                  ["Claim / transmission form"], ["Institution contact"]),
            _step("Submit and follow up",
                  "Submit the requested papers; record references and dates.", [], ["Family coordinator"]),
            _step("Update the family record",
                  "Record the outcome and update ownership or nominee details.", [], ["Family"]),
        ],
    }


def _slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def blueprints_for(category_id: str) -> list[dict]:
    category = by_id(category_id)
    if category is None:
        return []
    result = []
    for action in category["actions"]:
        lower = action.lower()
        curated = next((c for c in _CURATED if any(k in lower for k in c[0])), None)
        result.append(
            {
                "id": _slug(action),
                "title": action,
                "description": curated[1] if curated else f"A step-by-step plan to {lower}.",
                "steps": curated[2] if curated else _generic(action),
            }
        )
    result.append(_emergency(category["name"]))
    return result


def get_blueprint(category_id: str, flow_id: str) -> dict | None:
    return next((b for b in blueprints_for(category_id) if b["id"] == flow_id), None)
