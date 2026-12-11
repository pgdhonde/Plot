"""Per-type record forms (ADR-014): the served specs are well formed and
keep today's records and shares working."""
from app.services.categories import CATEGORIES, CATEGORY_IDS, MORE_FIELDS
from app.services.type_specs import FORBIDDEN_FIELD, KINDS, TIERS
from tests.conftest import make_user

# Field names as they were before ADR-014: every value already stored or
# shared is encrypted under one of these.
_OLD_FIELDS = {
    c["id"]: set(c["fields"]) | set(MORE_FIELDS.get(c["id"], [])) for c in CATEGORIES
}


def _fields(t):
    return [f for tier in TIERS for f in t["tiers"][tier]]


def test_every_category_has_types_with_three_tiers():
    for c in CATEGORIES:
        assert c["schema_version"] == 2
        assert c["type_specs"], c["id"]
        for t in c["type_specs"]:
            assert t["id"] and t["label"]
            assert set(t["tiers"]) == set(TIERS)
            assert set(t["documents"]) == set(TIERS)


def test_type_ids_and_field_keys_are_unique():
    for c in CATEGORIES:
        ids = [t["id"] for t in c["type_specs"]]
        assert len(ids) == len(set(ids)), c["id"]
        for t in c["type_specs"]:
            keys = [f["key"] for f in _fields(t)]
            assert len(keys) == len(set(keys)), (c["id"], t["label"])


def test_fields_are_well_formed():
    for c in CATEGORIES:
        for t in c["type_specs"]:
            for f in _fields(t):
                where = (c["id"], t["label"], f["key"])
                assert f["key"].strip() == f["key"] and f["key"], where
                assert len(f["key"]) <= 80, where
                assert f["kind"] in KINDS, where
                if f["kind"] == "select":
                    assert len(f["options"]) >= 2, where
                if f["kind"] == "link":
                    assert f["link_to"], where
                    assert set(f["link_to"]) <= set(CATEGORY_IDS), where


def test_no_field_asks_for_a_secret():
    for c in CATEGORIES:
        for t in c["type_specs"]:
            for f in _fields(t):
                assert not FORBIDDEN_FIELD.search(f["key"]), f["key"]
                assert not FORBIDDEN_FIELD.search(f["label"]), f["label"]


def test_every_old_type_has_a_new_home():
    for c in CATEGORIES:
        aliases = {a for t in c["type_specs"] for a in t["aliases"]}
        for old in c["types"]:
            assert old in aliases, (c["id"], old)


def test_old_lists_are_unchanged_for_older_app_builds():
    savings = next(c for c in CATEGORIES if c["id"] == "savings")
    assert savings["types"] == ["Fixed deposit", "Recurring deposit", "Small savings", "Cash"]
    assert savings["fields"][0] == "Institution"
    assert "more_fields" in savings


def test_reused_fields_keep_their_exact_names():
    """A field whose label differs from its key must store under an existing
    name, so nothing is re-encrypted (e.g. "Account number" is stored as
    "Masked account number")."""
    for c in CATEGORIES:
        for t in c["type_specs"]:
            for f in _fields(t):
                if f["kind"] == "link":
                    continue
                if f["label"] != f["key"] and f["key"] in _OLD_FIELDS[c["id"]]:
                    assert f["key"] in _OLD_FIELDS[c["id"]]
    bank = next(c for c in CATEGORIES if c["id"] == "bank")
    savings_type = next(t for t in bank["type_specs"] if t["label"] == "Savings / Salary")
    number = next(f for f in savings_type["tiers"]["essential"] if f["label"] == "Account number")
    assert number["key"] == "Masked account number"
    assert number["kind"] == "masked"


def test_renamed_categories_and_new_types():
    by = {c["id"]: c for c in CATEGORIES}
    assert by["savings"]["name"] == "Bank deposits"
    assert by["jewellery"]["name"] == "Valuables & cash"
    labels = [t["label"] for t in by["savings"]["type_specs"] if not t["hidden"]]
    assert labels == ["Fixed Deposit (FD)", "Recurring Deposit (RD)"]
    hidden = [t for t in by["savings"]["type_specs"] if t["hidden"]]
    assert {"Small savings", "Cash"} <= set(hidden[0]["aliases"])
    assert "Cash at home" in [t["label"] for t in by["jewellery"]["type_specs"]]
    gov = next(t for t in by["investments"]["type_specs"]
               if t["label"] == "Government Savings / Provident Fund")
    scheme = gov["tiers"]["essential"][0]
    assert scheme["kind"] == "select" and "PPF" in scheme["options"]


def test_categories_endpoint_serves_type_specs(client):
    u = make_user(client, "specs@example.com")
    res = client.get("/api/v1/categories", headers=u["headers"])
    assert res.status_code == 200
    cats = res.json()["categories"]
    prop = next(c for c in cats if c["id"] == "property")
    assert prop["fields"] and prop["types"]  # older builds
    flat = next(t for t in prop["type_specs"] if t["id"] == "flat-apartment")
    assert flat["documents"]["essential"] == "Registered agreement / sale deed"
    loan = next(f for f in flat["tiers"]["helpful"] if f["key"] == "Linked loan")
    assert loan["kind"] == "link" and loan["link_to"] == ["loans"]


def test_second_sheet_categories():
    """Utilities, legal, IDs, tax, digital, vault, wills, private
    instructions, medical history, emergency, education and business follow
    the second sheet (2026-11-18)."""
    by = {c["id"]: c for c in CATEGORIES}
    labels = lambda cid: [t["label"] for t in by[cid]["type_specs"]]
    assert "Death Certificate" in labels("ids")
    assert "Mobile / Landline" in labels("utilities")
    assert "Court Case / Litigation" in labels("legal")
    # Wills have their own category.
    assert not any("Will" in l for l in labels("legal"))
    assert len(labels("emergency")) == 6
    aadhaar = next(t for t in by["ids"]["type_specs"] if t["label"] == "Aadhaar")
    number = aadhaar["tiers"]["essential"][0]
    assert number["key"] == "Document number (masked)" and number["kind"] == "masked"
    codicil = next(t for t in by["wills"]["type_specs"] if t["label"] == "Codicil")
    link = codicil["tiers"]["essential"][0]
    assert link["kind"] == "link" and link["link_to"] == ["wills"]


def test_deposits_in_bank_and_one_medical_category():
    by = {c["id"]: c for c in CATEGORIES}
    bank = [t["label"] for t in by["bank"]["type_specs"]]
    assert "Fixed Deposit (FD)" in bank and "Recurring Deposit (RD)" in bank
    assert by["health"]["name"] == "Medical records"
    health = [t["label"] for t in by["health"]["type_specs"]]
    assert "Allergies" in health and "Prescription" in health
    # Older Medical history records keep their own form.
    assert "Allergy" in by["history"]["type_specs"][3]["aliases"]


def test_medical_overlaps_hidden():
    health = next(c for c in CATEGORIES if c["id"] == "health")["type_specs"]
    shown = [t["label"] for t in health if not t["hidden"]]
    assert "Test report" not in shown and "Discharge summary" not in shown
    assert {"Medical Reports", "Surgery / Hospitalisation", "Prescription"} <= set(shown)
    hidden = {a for t in health if t["hidden"] for a in t["aliases"]}
    assert {"Test report", "Discharge summary"} <= hidden


def test_people_types_ask_for_name_email_and_location():
    """Every people type asks for the person's name, email and location in
    encrypted fields, without opening the last section (the record name
    isn't encrypted)."""
    names = {"relatives": "Full name", "friends": "Full name", "contacts": "Full name",
             "caution": "Relevant person / organisation"}
    by = {c["id"]: c for c in CATEGORIES}
    for cid, name_key in names.items():
        for t in by[cid]["type_specs"]:
            first = [f["key"] for f in t["tiers"]["essential"] + t["tiers"]["helpful"]]
            assert name_key in [f["key"] for f in t["tiers"]["essential"]], (cid, t["label"])
            assert {"Email", "Location"} <= set(first), (cid, t["label"])
    contact = next(t for t in by["emergency"]["type_specs"] if t["label"] == "Emergency Contact")
    keys = [f["key"] for f in contact["tiers"]["essential"] + contact["tiers"]["helpful"]]
    assert {"Primary contact", "Email", "Location"} <= set(keys)
