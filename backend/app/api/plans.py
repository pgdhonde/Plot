"""The account's plan, its limits and what it uses (ADR-018)."""
from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import User
from app.services import plans

router = APIRouter()


@router.get("/plan")
def my_plan(user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> dict:
    """The plan, its limits, usage and every plan's limits (for the plans
    page). ``enforced`` false: no limits apply and the app hides pricing."""
    out = plans.summary(db, user)
    db.commit()
    return out
