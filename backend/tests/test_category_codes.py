"""ADR-021: fixed category and sub-type codes for partners."""
import uuid

import pytest

from app.api import deliveries as deliveries_api
from app.core.ratelimit import limiter
from app.models import PartnerDelivery
from app.services import category_codes
from app.services.categories import by_id
from tests.conftest import make_user
from tests.test_partner_slice1 import _db, _partner, _tijori_id


@pytest.fixture(autouse=True)
def _partner_api_on(monkeypatch):
    limiter.reset()
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")
    yield
    limiter.reset()

# Frozen copy of every code ever issued. Codes must never change meaning or
# be reused: add new codes here, never edit or remove a line.
ISSUED = {
    "0001": "bank",
    "0001-00001": "bank/savings-salary",
    "0001-00002": "bank/current-business",
    "0001-00003": "bank/nre-nro-overseas",
    "0001-00004": "bank/other-special",
    "0001-00005": "bank/fixed-deposit-fd",
    "0001-00006": "bank/recurring-deposit-rd",
    "0002": "investments",
    "0002-00001": "investments/mutual-fund",
    "0002-00002": "investments/shares-demat-etf",
    "0002-00003": "investments/bonds-government-securities",
    "0002-00004": "investments/government-savings-provident-fund",
    "0002-00005": "investments/startup-other-investments",
    "0002-00006": "investments/other-investment",
    "0003": "loans",
    "0003-00001": "loans/home-property-loan",
    "0003-00002": "loans/personal-loan",
    "0003-00003": "loans/vehicle-loan",
    "0003-00004": "loans/education-loan",
    "0003-00005": "loans/gold-asset-backed-loan",
    "0003-00006": "loans/business-loan",
    "0003-00007": "loans/credit-card-overdraft",
    "0003-00008": "loans/family-other-loan",
    "0004": "crypto",
    "0004-00001": "crypto/coins-tokens",
    "0004-00002": "crypto/exchange-account",
    "0004-00003": "crypto/wallet",
    "0004-00004": "crypto/staking",
    "0005": "property",
    "0005-00001": "property/flat-apartment",
    "0005-00002": "property/house-bungalow-villa",
    "0005-00003": "property/residential-na-plot",
    "0005-00004": "property/agricultural-land-farm",
    "0005-00005": "property/commercial-property",
    "0005-00006": "property/other-property",
    "0006": "vehicles",
    "0006-00001": "vehicles/car-two-wheeler-ev",
    "0006-00002": "vehicles/other-vehicle",
    "0007": "jewellery",
    "0007-00001": "jewellery/jewellery-gold-silver-precious-stone",
    "0007-00002": "jewellery/cash-at-home",
    "0008": "collectibles",
    "0008-00001": "collectibles/art-antique-collectible",
    "0009": "insurance",
    "0009-00001": "insurance/life-insurance",
    "0009-00002": "insurance/health-insurance",
    "0009-00003": "insurance/vehicle-insurance",
    "0009-00004": "insurance/home-property-insurance",
    "0009-00005": "insurance/personal-accident-critical-illness",
    "0009-00006": "insurance/travel-insurance",
    "0009-00007": "insurance/pet-insurance",
    "0009-00008": "insurance/other-personal-insurance",
    "0010": "utilities",
    "0010-00001": "utilities/electricity",
    "0010-00002": "utilities/water",
    "0010-00003": "utilities/piped-gas-lpg",
    "0010-00004": "utilities/internet-broadband",
    "0010-00005": "utilities/mobile-landline",
    "0010-00006": "utilities/dth-cable-ott",
    "0010-00007": "utilities/society-maintenance",
    "0010-00008": "utilities/other-utility",
    "0011": "relatives",
    "0011-00001": "relatives/parents",
    "0011-00002": "relatives/siblings",
    "0011-00003": "relatives/extended-family",
    "0011-00004": "relatives/in-laws",
    "0012": "friends",
    "0012-00001": "friends/close-friend",
    "0012-00002": "friends/colleague",
    "0012-00003": "friends/mentor",
    "0012-00004": "friends/community-contact",
    "0013": "contacts",
    "0013-00001": "contacts/emergency-contact",
    "0013-00002": "contacts/family-coordinator",
    "0013-00003": "contacts/institution-contact",
    "0013-00004": "contacts/neighbour",
    "0014": "providers",
    "0014-00001": "providers/ca",
    "0014-00002": "providers/lawyer",
    "0014-00003": "providers/family-office",
    "0014-00004": "providers/estate-agent",
    "0014-00005": "providers/insurance-adviser",
    "0014-00006": "providers/home-services",
    "0014-00007": "providers/doctor",
    "0014-00008": "providers/other-service",
    "0015": "caution",
    "0015-00001": "caution/contact-concern",
    "0015-00002": "caution/dispute",
    "0015-00003": "caution/safety-concern",
    "0015-00004": "caution/special-instruction",
    "0016": "legal",
    "0016-00001": "legal/agreement-contract",
    "0016-00002": "legal/power-of-attorney-poa",
    "0016-00003": "legal/legal-notice",
    "0016-00004": "legal/court-case-litigation",
    "0016-00005": "legal/affidavit-declaration",
    "0016-00006": "legal/property-related-legal-document",
    "0016-00007": "legal/other-legal-document",
    "0017": "evidence",
    "0017-00001": "evidence/civil-case",
    "0017-00002": "evidence/criminal-case",
    "0017-00003": "evidence/notice",
    "0017-00004": "evidence/evidence-file",
    "0018": "ids",
    "0018-00001": "ids/aadhaar",
    "0018-00002": "ids/pan",
    "0018-00003": "ids/passport",
    "0018-00004": "ids/driving-licence",
    "0018-00005": "ids/voter-id",
    "0018-00006": "ids/birth-certificate",
    "0018-00007": "ids/marriage-certificate",
    "0018-00008": "ids/death-certificate",
    "0018-00009": "ids/caste-domicile-income-certificate",
    "0018-00010": "ids/disability-other-certificate",
    "0019": "tax",
    "0019-00001": "tax/income-tax-return-itr",
    "0019-00002": "tax/form-16-16a",
    "0019-00003": "tax/form-26as-ais-tis",
    "0019-00004": "tax/tax-payment-challan",
    "0019-00005": "tax/tax-notice-demand",
    "0019-00006": "tax/tax-refund",
    "0019-00007": "tax/capital-gains-records",
    "0019-00008": "tax/other-tax-document",
    "0020": "digital",
    "0020-00001": "digital/email-account",
    "0020-00002": "digital/domain-name",
    "0020-00003": "digital/website-hosting",
    "0020-00004": "digital/social-media",
    "0020-00005": "digital/cloud-storage",
    "0020-00006": "digital/app-software-subscription",
    "0020-00007": "digital/digital-wallet-payment-app",
    "0020-00008": "digital/cryptocurrency-digital-holdings",
    "0020-00009": "digital/other-digital-account",
    "0021": "vault",
    "0021-00001": "vault/personal-document",
    "0021-00002": "vault/family-document",
    "0021-00003": "vault/financial-document",
    "0021-00004": "vault/legal-document",
    "0021-00005": "vault/historical-legacy-record",
    "0021-00006": "vault/other-document",
    "0022": "wills",
    "0022-00001": "wills/estate-will",
    "0022-00002": "wills/advance-medical-directive-living-will",
    "0022-00003": "wills/codicil",
    "0022-00004": "wills/succession-legal-heir-record",
    "0022-00005": "wills/family-settlement-partition",
    "0022-00006": "wills/funeral-final-wishes",
    "0022-00007": "wills/other-succession-document",
    "0023": "secrets",
    "0023-00001": "secrets/emergency-instructions",
    "0023-00002": "secrets/financial-instructions",
    "0023-00003": "secrets/property-instructions",
    "0023-00004": "secrets/dependent-care-instructions",
    "0023-00005": "secrets/elderly-care-instructions",
    "0023-00006": "secrets/personal-family-wishes",
    "0023-00007": "secrets/other-confidential-instructions",
    "0024": "traditions",
    "0024-00001": "traditions/festival",
    "0024-00002": "traditions/puja-ritual",
    "0024-00003": "traditions/family-custom",
    "0024-00004": "traditions/annual-event",
    "0024-00005": "traditions/temple-kuldevta",
    "0025": "memories",
    "0025-00001": "memories/photo-album",
    "0025-00002": "memories/video",
    "0025-00003": "memories/letter",
    "0025-00004": "memories/family-story",
    "0025-00005": "memories/milestone",
    "0026": "recipes",
    "0026-00001": "recipes/recipe",
    "0026-00002": "recipes/festive-dish",
    "0026-00003": "recipes/everyday-dish",
    "0026-00004": "recipes/home-remedy",
    "0027": "health",
    "0028": "emergency",
    "0028-00001": "emergency/emergency-contact",
    "0028-00002": "emergency/medical-emergency-profile",
    "0028-00003": "emergency/family-emergency-plan",
    "0028-00004": "emergency/property-emergency",
    "0028-00005": "emergency/financial-emergency",
    "0028-00006": "emergency/dependent-pet-emergency",
    "0029": "pets",
    "0029-00001": "pets/dog",
    "0029-00002": "pets/cat",
    "0029-00003": "pets/bird",
    "0029-00004": "pets/other-pet",
    "0030": "education",
    "0030-00001": "education/school-education",
    "0030-00002": "education/college-university",
    "0030-00003": "education/professional-degree",
    "0030-00004": "education/certificate-diploma",
    "0030-00005": "education/training-online-course",
    "0030-00006": "education/entrance-competitive-exam",
    "0030-00007": "education/scholarship-education-award",
    "0030-00008": "education/other-education-record",
    "0031": "companies",
    "0031-00001": "companies/sole-proprietorship",
    "0031-00002": "companies/partnership-firm",
    "0031-00003": "companies/llp",
    "0031-00004": "companies/private-public-company",
    "0031-00005": "companies/startup-investment-ownership",
    "0031-00006": "companies/family-business",
    "0031-00007": "companies/franchise-business-rights",
    "0031-00008": "companies/other-business-interest",
    "0032": "career",
    "0032-00001": "career/current-job",
    "0032-00002": "career/past-job",
    "0032-00003": "career/pf-gratuity",
    "0032-00004": "career/pension",
    "0032-00005": "career/freelance-consulting",
}


def _current() -> dict[str, str]:
    out = {}
    for code, (cat, subs) in category_codes.CODES.items():
        out[code] = cat
        for sc, tid in subs.items():
            out[sc] = f"{cat}/{tid}"
    return out


def test_issued_codes_never_change_or_disappear():
    current = _current()
    for code, target in ISSUED.items():
        assert current.get(code) == target, f"code {code} changed or was removed"


def test_every_code_is_frozen_and_well_formed():
    current = _current()
    missing = set(current) - set(ISSUED)
    assert not missing, f"add new codes to ISSUED: {sorted(missing)}"
    assert category_codes.RETIRED <= set(current)
    for code, (_cat, subs) in category_codes.CODES.items():
        assert len(code) == 4 and code.isdigit()
        for sc in subs:
            assert sc.startswith(code + "-") and len(sc) == 10


def test_codes_point_at_real_visible_subtypes():
    for code, (cat, subs) in category_codes.CODES.items():
        c = by_id(cat)
        assert c is not None, code
        specs = {t["id"]: t for t in c["type_specs"]}
        for sc, tid in subs.items():
            assert tid in specs and not specs[tid]["hidden"], sc
        # One code per sub-type within a category.
        assert len(set(subs.values())) == len(subs), code


def test_categories_not_open_to_partners():
    cats = {cat for cat, _ in category_codes.CODES.values()}
    assert "savings" not in cats and "history" not in cats
    assert category_codes.CODES["0027"] == ("health", {})


def test_resolve():
    assert category_codes.resolve("0001", "0001-00005") == ("bank", "Fixed Deposit (FD)")
    assert category_codes.resolve("0019", "0019-00001") == ("tax", "Income Tax Return (ITR)")
    cases = [
        ("9999", "9999-00001", "unknown category code"),
        ("0027", "0027-00001", "not open to partners"),
        ("0001", "0001-00099", "unknown sub-type code"),
        ("0001", "0002-00001", "does not belong"),
    ]
    for cat, sub, message in cases:
        try:
            category_codes.resolve(cat, sub)
        except category_codes.CodeError as e:
            assert message in str(e)
        else:
            raise AssertionError((cat, sub))


def test_partner_sees_only_its_categories(client):
    partner = _partner(client, categories=("tax", "health"))
    r = client.get("/api/v1/partner/categories", headers=partner)
    assert r.status_code == 200, r.text
    body = r.json()
    # Medical records is reserved, so only Income tax is listed.
    assert [c["code"] for c in body] == ["0019"]
    assert body[0]["name"] == "Income tax"
    assert body[0]["subtypes"][0] == {"code": "0019-00001", "name": "Income Tax Return (ITR)"}
    assert client.get("/api/v1/partner/categories").status_code == 401


def _send(client, partner, tid, cat, sub):
    return client.post(
        "/api/v1/partner/deliveries",
        json={"id": uuid.uuid4().hex, "tijori_id": tid, "category_code": cat,
               "subtype_code": sub, "title_meta": "ITR", "fields": [],
               "files_expected": 1},
        headers={**partner, "Idempotency-Key": uuid.uuid4().hex},
    )


def test_delivery_codes_are_checked_and_stored_as_app_names(client):
    u = make_user(client, "codes@example.com")
    partner = _partner(client, categories=("tax",))
    tid = _tijori_id(client, u)

    assert _send(client, partner, tid, "0019", "0001-00001").status_code == 422
    assert _send(client, partner, tid, "0027", "0027-00001").status_code == 422
    assert _send(client, partner, tid, "tax", "0019-00001").status_code == 422
    assert _send(client, partner, tid, "0001", "0001-00001").status_code == 403

    r = _send(client, partner, tid, "0019", "0019-00002")
    assert r.status_code == 201, r.text
    d = _db(client).get(PartnerDelivery, r.json()["id"])
    assert (d.category, d.subtype_meta) == ("tax", "Form 16 / 16A")
