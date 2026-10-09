"""Guided-flow blueprints and the encrypted flow API."""
from __future__ import annotations

from sqlalchemy import select

from app.core.db import get_db
from app.models import FlowRun
from app.services.categories import CATEGORIES
from app.services.flow_blueprints import TOTAL_STEPS, blueprints_for
from tests.conftest import make_user

SEALED = {"ciphertext": "c2VhbGVk", "nonce": "bm9uY2U=", "wrapped_dek": "a2V5"}


def test_every_category_has_six_step_plans_and_an_emergency_plan():
    for category in CATEGORIES:
        plans = blueprints_for(category["id"])
        ids = [p["id"] for p in plans]
        assert "emergency" in ids, category["id"]
        assert len(ids) == len(set(ids)), category["id"]
        for plan in plans:
            assert len(plan["steps"]) == TOTAL_STEPS
            assert all(s["title"] and s["guidance"] for s in plan["steps"])


def test_property_sale_plan_is_written_out():
    sell = next(p for p in blueprints_for("property") if p["id"] == "sell")
    assert sell["steps"][0]["title"] == "Confirm ownership and dues"
    assert "Sale deed" in sell["steps"][4]["documents"]


def _setup(client, email):
    u = make_user(client, email)
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]
    rec = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "property"}, headers=u["headers"]
    ).json()["id"]
    return u, fam, rec


def test_flow_api_lists_progress_and_stores_only_sealed_notes(client):
    u, fam, rec = _setup(client, "plan@example.com")
    plans = client.get("/api/v1/categories/property/flows", headers=u["headers"]).json()
    assert any(p["id"] == "rent" for p in plans)

    assert client.post(
        "/api/v1/flows", json={"record_id": rec, "variant": "make-a-claim"}, headers=u["headers"]
    ).status_code == 422  # not a property plan

    run = client.post(
        "/api/v1/flows", json={"record_id": rec, "variant": "rent"}, headers=u["headers"]
    ).json()
    assert run["title"] == "Rent" and run["completed_steps"] == 0
    assert [s["status"] for s in run["steps"]] == ["Pending"] * 6

    r = client.post(
        f"/api/v1/flows/{run['id']}/steps",
        json={"step": 0, "content": SEALED, "reviewed": True, "date": "2026-10-07"},
        headers=u["headers"],
    )
    assert r.status_code == 200
    assert r.json()["steps"][0] == {
        "index": 0, "status": "Completed", "date": "2026-10-07",
        "reviewed": True, "content": SEALED,
    }

    # Completed without notes is refused.
    r = client.post(
        f"/api/v1/flows/{run['id']}/steps",
        json={"step": 1, "reviewed": True},
        headers=u["headers"],
    )
    assert r.status_code == 422

    family = client.get(f"/api/v1/families/{fam}/flows", headers=u["headers"]).json()
    assert [f["id"] for f in family] == [run["id"]]

    stored = next(client.app.dependency_overrides[get_db]()).scalars(select(FlowRun)).one()
    assert "notes" not in str(stored.steps)


def test_outsider_cannot_see_or_change_flows(client):
    u, fam, rec = _setup(client, "planowner@example.com")
    outsider = make_user(client, "planout@example.com")
    run = client.post(
        "/api/v1/flows", json={"record_id": rec, "variant": "sell"}, headers=u["headers"]
    ).json()
    assert client.get(f"/api/v1/flows/{rec}", headers=outsider["headers"]).status_code == 404
    assert client.get(
        f"/api/v1/families/{fam}/flows", headers=outsider["headers"]
    ).status_code == 404
    assert client.delete(f"/api/v1/flows/{run['id']}", headers=outsider["headers"]).status_code == 404
    assert client.delete(f"/api/v1/flows/{run['id']}", headers=u["headers"]).status_code == 204
