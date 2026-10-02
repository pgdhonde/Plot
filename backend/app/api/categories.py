"""The 26-category reference schema (R8)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException

from app.api.deps import get_current_user
from app.models import User
from app.services.categories import CATEGORIES, PILLARS, by_id

router = APIRouter()


@router.get("/categories")
def list_categories(_: User = Depends(get_current_user)) -> dict:
    return {"pillars": PILLARS, "categories": CATEGORIES, "count": len(CATEGORIES)}


@router.get("/categories/{cat_id}")
def get_category(cat_id: str, _: User = Depends(get_current_user)) -> dict:
    cat = by_id(cat_id)
    if cat is None:
        raise HTTPException(status_code=404, detail="unknown category")
    return cat
