"""Fixed codes for categories and sub-types, used by partners (ADR-021).

Codes come from the product team's sheet "categories_subcat_with_ids"
(9 Dec 2026). Each code points at an app category id and a type-spec id
(ADR-014), so names shown to families come from the app and renames don't
change codes.

Rules (a test enforces them):
- never change what an existing code points at, and never reuse a code;
- a new sub-type takes the next number at the end of its category, a new
  category the next 4-digit number;
- to stop using a code, keep it in CODES and add it to RETIRED; it stays
  reserved forever.
"""
from __future__ import annotations

from app.services.categories import by_id

# code -> (app category id, {sub-type code -> type-spec id}).
# A category with no sub-types is reserved: partners can't use it yet.
CODES: dict[str, tuple[str, dict[str, str]]] = {
    "0001": ("bank", {
        "0001-00001": "savings-salary",  # Savings / Salary
        "0001-00002": "current-business",  # Current / Business
        "0001-00003": "nre-nro-overseas",  # NRE / NRO / Overseas
        "0001-00004": "other-special",  # Other / Special
        "0001-00005": "fixed-deposit-fd",  # Fixed Deposit (FD)
        "0001-00006": "recurring-deposit-rd",  # Recurring Deposit (RD)
    }),
    "0002": ("investments", {
        "0002-00001": "mutual-fund",  # Mutual Fund
        "0002-00002": "shares-demat-etf",  # Shares / Demat / ETF
        "0002-00003": "bonds-government-securities",  # Bonds / Government Securities
        "0002-00004": "government-savings-provident-fund",  # Government Savings / Provident Fund
        "0002-00005": "startup-other-investments",  # Startup & Other Investments
        "0002-00006": "other-investment",  # Other Investment
    }),
    "0003": ("loans", {
        "0003-00001": "home-property-loan",  # Home / Property Loan
        "0003-00002": "personal-loan",  # Personal Loan
        "0003-00003": "vehicle-loan",  # Vehicle Loan
        "0003-00004": "education-loan",  # Education Loan
        "0003-00005": "gold-asset-backed-loan",  # Gold / Asset-backed Loan
        "0003-00006": "business-loan",  # Business Loan
        "0003-00007": "credit-card-overdraft",  # Credit Card / Overdraft
        "0003-00008": "family-other-loan",  # Family / Other Loan
    }),
    "0004": ("crypto", {
        "0004-00001": "coins-tokens",  # Coins / tokens
        "0004-00002": "exchange-account",  # Exchange account
        "0004-00003": "wallet",  # Wallet
        "0004-00004": "staking",  # Staking
    }),
    "0005": ("property", {
        "0005-00001": "flat-apartment",  # Flat / Apartment
        "0005-00002": "house-bungalow-villa",  # House / Bungalow / Villa
        "0005-00003": "residential-na-plot",  # Residential / NA Plot
        "0005-00004": "agricultural-land-farm",  # Agricultural Land / Farm
        "0005-00005": "commercial-property",  # Commercial Property
        "0005-00006": "other-property",  # Other Property
    }),
    "0006": ("vehicles", {
        "0006-00001": "car-two-wheeler-ev",  # Car / Two-wheeler / EV
        "0006-00002": "other-vehicle",  # Other Vehicle
    }),
    "0007": ("jewellery", {
        "0007-00001": "jewellery-gold-silver-precious-stone",  # Jewellery / Gold / Silver / Precious Stone
        "0007-00002": "cash-at-home",  # Cash at home
    }),
    "0008": ("collectibles", {
        "0008-00001": "art-antique-collectible",  # Art / Antique / Collectible
    }),
    "0009": ("insurance", {
        "0009-00001": "life-insurance",  # Life Insurance
        "0009-00002": "health-insurance",  # Health Insurance
        "0009-00003": "vehicle-insurance",  # Vehicle Insurance
        "0009-00004": "home-property-insurance",  # Home / Property Insurance
        "0009-00005": "personal-accident-critical-illness",  # Personal Accident / Critical Illness
        "0009-00006": "travel-insurance",  # Travel Insurance
        "0009-00007": "pet-insurance",  # Pet Insurance
        "0009-00008": "other-personal-insurance",  # Other Personal Insurance
    }),
    "0010": ("utilities", {
        "0010-00001": "electricity",  # Electricity
        "0010-00002": "water",  # Water
        "0010-00003": "piped-gas-lpg",  # Piped Gas / LPG
        "0010-00004": "internet-broadband",  # Internet / Broadband
        "0010-00005": "mobile-landline",  # Mobile / Landline
        "0010-00006": "dth-cable-ott",  # DTH / Cable / OTT
        "0010-00007": "society-maintenance",  # Society Maintenance
        "0010-00008": "other-utility",  # Other Utility
    }),
    "0011": ("relatives", {
        "0011-00001": "parents",  # Parents
        "0011-00002": "siblings",  # Siblings
        "0011-00003": "extended-family",  # Extended family
        "0011-00004": "in-laws",  # In-laws
    }),
    "0012": ("friends", {
        "0012-00001": "close-friend",  # Close friend
        "0012-00002": "colleague",  # Colleague
        "0012-00003": "mentor",  # Mentor
        "0012-00004": "community-contact",  # Community contact
    }),
    "0013": ("contacts", {
        "0013-00001": "emergency-contact",  # Emergency contact
        "0013-00002": "family-coordinator",  # Family coordinator
        "0013-00003": "institution-contact",  # Institution contact
        "0013-00004": "neighbour",  # Neighbour
    }),
    "0014": ("providers", {
        "0014-00001": "ca",  # CA
        "0014-00002": "lawyer",  # Lawyer
        "0014-00003": "family-office",  # Family office
        "0014-00004": "estate-agent",  # Estate agent
        "0014-00005": "insurance-adviser",  # Insurance adviser
        "0014-00006": "home-services",  # Home services
        "0014-00007": "doctor",  # Doctor
        "0014-00008": "other-service",  # Other service
    }),
    "0015": ("caution", {
        "0015-00001": "contact-concern",  # Contact concern
        "0015-00002": "dispute",  # Dispute
        "0015-00003": "safety-concern",  # Safety concern
        "0015-00004": "special-instruction",  # Special instruction
    }),
    "0016": ("legal", {
        "0016-00001": "agreement-contract",  # Agreement / Contract
        "0016-00002": "power-of-attorney-poa",  # Power of Attorney (POA)
        "0016-00003": "legal-notice",  # Legal Notice
        "0016-00004": "court-case-litigation",  # Court Case / Litigation
        "0016-00005": "affidavit-declaration",  # Affidavit / Declaration
        "0016-00006": "property-related-legal-document",  # Property-related Legal Document
        "0016-00007": "other-legal-document",  # Other Legal Document
    }),
    "0017": ("evidence", {
        "0017-00001": "civil-case",  # Civil case
        "0017-00002": "criminal-case",  # Criminal case
        "0017-00003": "notice",  # Notice
        "0017-00004": "evidence-file",  # Evidence file
    }),
    "0018": ("ids", {
        "0018-00001": "aadhaar",  # Aadhaar
        "0018-00002": "pan",  # PAN
        "0018-00003": "passport",  # Passport
        "0018-00004": "driving-licence",  # Driving Licence
        "0018-00005": "voter-id",  # Voter ID
        "0018-00006": "birth-certificate",  # Birth Certificate
        "0018-00007": "marriage-certificate",  # Marriage Certificate
        "0018-00008": "death-certificate",  # Death Certificate
        "0018-00009": "caste-domicile-income-certificate",  # Caste / Domicile / Income Certificate
        "0018-00010": "disability-other-certificate",  # Disability / Other Certificate
    }),
    "0019": ("tax", {
        "0019-00001": "income-tax-return-itr",  # Income Tax Return (ITR)
        "0019-00002": "form-16-16a",  # Form 16 / 16A
        "0019-00003": "form-26as-ais-tis",  # Form 26AS / AIS / TIS
        "0019-00004": "tax-payment-challan",  # Tax Payment / Challan
        "0019-00005": "tax-notice-demand",  # Tax Notice / Demand
        "0019-00006": "tax-refund",  # Tax Refund
        "0019-00007": "capital-gains-records",  # Capital Gains Records
        "0019-00008": "other-tax-document",  # Other Tax Document
    }),
    "0020": ("digital", {
        "0020-00001": "email-account",  # Email Account
        "0020-00002": "domain-name",  # Domain Name
        "0020-00003": "website-hosting",  # Website / Hosting
        "0020-00004": "social-media",  # Social Media
        "0020-00005": "cloud-storage",  # Cloud Storage
        "0020-00006": "app-software-subscription",  # App / Software Subscription
        "0020-00007": "digital-wallet-payment-app",  # Digital Wallet / Payment App
        "0020-00008": "cryptocurrency-digital-holdings",  # Cryptocurrency / Digital Holdings
        "0020-00009": "other-digital-account",  # Other Digital Account
    }),
    "0021": ("vault", {
        "0021-00001": "personal-document",  # Personal Document
        "0021-00002": "family-document",  # Family Document
        "0021-00003": "financial-document",  # Financial Document
        "0021-00004": "legal-document",  # Legal Document
        "0021-00005": "historical-legacy-record",  # Historical / Legacy Record
        "0021-00006": "other-document",  # Other Document
    }),
    "0022": ("wills", {
        "0022-00001": "estate-will",  # Estate Will
        "0022-00002": "advance-medical-directive-living-will",  # Advance Medical Directive / Living Will
        "0022-00003": "codicil",  # Codicil
        "0022-00004": "succession-legal-heir-record",  # Succession / Legal Heir Record
        "0022-00005": "family-settlement-partition",  # Family Settlement / Partition
        "0022-00006": "funeral-final-wishes",  # Funeral / Final Wishes
        "0022-00007": "other-succession-document",  # Other Succession Document
    }),
    "0023": ("secrets", {
        "0023-00001": "emergency-instructions",  # Emergency Instructions
        "0023-00002": "financial-instructions",  # Financial Instructions
        "0023-00003": "property-instructions",  # Property Instructions
        "0023-00004": "dependent-care-instructions",  # Dependent Care Instructions
        "0023-00005": "elderly-care-instructions",  # Elderly Care Instructions
        "0023-00006": "personal-family-wishes",  # Personal / Family Wishes
        "0023-00007": "other-confidential-instructions",  # Other Confidential Instructions
    }),
    "0024": ("traditions", {
        "0024-00001": "festival",  # Festival
        "0024-00002": "puja-ritual",  # Puja / ritual
        "0024-00003": "family-custom",  # Family custom
        "0024-00004": "annual-event",  # Annual event
        "0024-00005": "temple-kuldevta",  # Temple / kuldevta
    }),
    "0025": ("memories", {
        "0025-00001": "photo-album",  # Photo album
        "0025-00002": "video",  # Video
        "0025-00003": "letter",  # Letter
        "0025-00004": "family-story",  # Family story
        "0025-00005": "milestone",  # Milestone
    }),
    "0026": ("recipes", {
        "0026-00001": "recipe",  # Recipe
        "0026-00002": "festive-dish",  # Festive dish
        "0026-00003": "everyday-dish",  # Everyday dish
        "0026-00004": "home-remedy",  # Home remedy
    }),
    "0027": ("health", {}),  # reserved: Medical records, sub-types to be decided
    "0028": ("emergency", {
        "0028-00001": "emergency-contact",  # Emergency Contact
        "0028-00002": "medical-emergency-profile",  # Medical Emergency Profile
        "0028-00003": "family-emergency-plan",  # Family Emergency Plan
        "0028-00004": "property-emergency",  # Property Emergency
        "0028-00005": "financial-emergency",  # Financial Emergency
        "0028-00006": "dependent-pet-emergency",  # Dependent / Pet Emergency
    }),
    "0029": ("pets", {
        "0029-00001": "dog",  # Dog
        "0029-00002": "cat",  # Cat
        "0029-00003": "bird",  # Bird
        "0029-00004": "other-pet",  # Other pet
    }),
    "0030": ("education", {
        "0030-00001": "school-education",  # School Education
        "0030-00002": "college-university",  # College / University
        "0030-00003": "professional-degree",  # Professional Degree
        "0030-00004": "certificate-diploma",  # Certificate / Diploma
        "0030-00005": "training-online-course",  # Training / Online Course
        "0030-00006": "entrance-competitive-exam",  # Entrance / Competitive Exam
        "0030-00007": "scholarship-education-award",  # Scholarship / Education Award
        "0030-00008": "other-education-record",  # Other Education Record
    }),
    "0031": ("companies", {
        "0031-00001": "sole-proprietorship",  # Sole Proprietorship
        "0031-00002": "partnership-firm",  # Partnership Firm
        "0031-00003": "llp",  # LLP
        "0031-00004": "private-public-company",  # Private / Public Company
        "0031-00005": "startup-investment-ownership",  # Startup Investment / Ownership
        "0031-00006": "family-business",  # Family Business
        "0031-00007": "franchise-business-rights",  # Franchise / Business Rights
        "0031-00008": "other-business-interest",  # Other Business Interest
    }),
    "0032": ("career", {
        "0032-00001": "current-job",  # Current job
        "0032-00002": "past-job",  # Past job
        "0032-00003": "pf-gratuity",  # PF / gratuity
        "0032-00004": "pension",  # Pension
        "0032-00005": "freelance-consulting",  # Freelance / consulting
    }),
}

# Codes no longer accepted. Never delete a code from CODES or reuse it:
# add it here instead.
RETIRED: frozenset[str] = frozenset()


class CodeError(ValueError):
    """A code partners can't use; the message is safe to return to them."""


def _label(category_id: str, type_id: str) -> str:
    cat = by_id(category_id)
    spec = next(t for t in cat["type_specs"] if t["id"] == type_id)
    return spec["label"]


def resolve(category_code: str, subtype_code: str) -> tuple[str, str]:
    """(app category id, sub-type name) for a partner's codes."""
    entry = CODES.get(category_code)
    if entry is None or category_code in RETIRED:
        raise CodeError("unknown category code")
    category_id, subtypes = entry
    if not subtypes:
        raise CodeError("this category is not open to partners yet")
    if subtype_code in RETIRED:
        raise CodeError("unknown sub-type code")
    if subtype_code in subtypes:
        return category_id, _label(category_id, subtypes[subtype_code])
    if any(subtype_code in s for _, s in CODES.values()):
        raise CodeError("sub-type code does not belong to this category")
    raise CodeError("unknown sub-type code")


def catalogue(allowed_category_ids: list[str]) -> list[dict]:
    """The codes a partner may use, with the names families see."""
    out = []
    for code, (category_id, subtypes) in CODES.items():
        if code in RETIRED or not subtypes or category_id not in allowed_category_ids:
            continue
        out.append({
            "code": code,
            "name": by_id(category_id)["name"],
            "subtypes": [
                {"code": sc, "name": _label(category_id, tid)}
                for sc, tid in subtypes.items()
                if sc not in RETIRED
            ],
        })
    return out
