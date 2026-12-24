"""CRUD for Health records (food items and combos)."""
from fastapi import APIRouter, Depends, HTTPException
from sqlmodel import Session, select

from database import get_session
from models import (
    CalendarSlot,
    Health,
    HealthCreate,
    HealthDeleteResult,
    HealthRead,
    HealthUpdate,
)

router = APIRouter()


@router.get("/health", response_model=list[HealthRead])
def list_health(source: str | None = None, session: Session = Depends(get_session)):
    query = select(Health).order_by(Health.created_at.asc())
    if source is not None:
        query = query.where(Health.source == source)
    return session.exec(query).all()


@router.post("/health", response_model=HealthRead, status_code=201)
def create_health(payload: HealthCreate, session: Session = Depends(get_session)):
    health = Health(**payload.model_dump())
    session.add(health)
    session.commit()
    session.refresh(health)
    return health


@router.get("/health/{health_id}", response_model=HealthRead)
def get_health(health_id: int, session: Session = Depends(get_session)):
    health = session.get(Health, health_id)
    if not health:
        raise HTTPException(status_code=404, detail="Health record not found")
    return health


@router.patch("/health/{health_id}", response_model=HealthRead)
def update_health(
    health_id: int,
    payload: HealthUpdate,
    session: Session = Depends(get_session),
):
    health = session.get(Health, health_id)
    if not health:
        raise HTTPException(status_code=404, detail="Health record not found")
    for key, value in payload.model_dump(exclude_unset=True).items():
        setattr(health, key, value)
    session.add(health)
    session.commit()
    session.refresh(health)
    return health


def _is_used_in_a_meal(session: Session, health_id: int) -> bool:
    """True when any stored meal slot, on any date, holds this food. Slots
    keep foods as a JSON object keyed by the id as a string."""
    key = str(health_id)
    return any(key in (slot.foods or {}) for slot in session.exec(select(CalendarSlot)))


@router.delete("/health/{health_id}", response_model=HealthDeleteResult)
def delete_health(health_id: int, session: Session = Depends(get_session)):
    """Removes a food nothing refers to. One that a meal still holds is
    archived instead: it leaves the food list but stays readable, so past
    and planned meals keep its name and nutrition, and its id is never
    handed to a new food."""
    health = session.get(Health, health_id)
    if not health:
        raise HTTPException(status_code=404, detail="Health record not found")
    if _is_used_in_a_meal(session, health_id):
        health.archived = True
        session.add(health)
        session.commit()
        return HealthDeleteResult(archived=True)
    session.delete(health)
    session.commit()
    return HealthDeleteResult(archived=False)
