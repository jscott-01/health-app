"""CRUD for Health records (food items and combos)."""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func
from sqlmodel import Session, select

from database import get_session
from models import (
    CalendarSlot,
    Health,
    HealthCreate,
    HealthDeleteResult,
    HealthOrder,
    HealthRead,
    HealthUpdate,
)

router = APIRouter()


@router.get("/health", response_model=list[HealthRead])
def list_health(source: str | None = None, session: Session = Depends(get_session)):
    # Stored list order; creation order settles ties, which arise when a
    # reorder leaves out rows the client doesn't list (archived foods).
    query = select(Health).order_by(Health.position.asc(), Health.created_at.asc(), Health.id.asc())
    if source is not None:
        query = query.where(Health.source == source)
    return session.exec(query).all()


@router.post("/health", response_model=HealthRead, status_code=201)
def create_health(payload: HealthCreate, session: Session = Depends(get_session)):
    health = Health(**payload.model_dump())
    # New foods join the end of the list.
    last = session.exec(select(func.max(Health.position))).one()
    health.position = 0 if last is None else last + 1
    session.add(health)
    session.commit()
    session.refresh(health)
    return health


@router.put("/health/order", status_code=204)
def reorder_health(payload: HealthOrder, session: Session = Depends(get_session)):
    """Stores the food list's order: the listed ids take positions 0, 1, 2…
    in the order given. Rows left out (archived foods, which the client's
    list doesn't show) keep the position they had. An id that no longer
    exists is skipped, so a list built just before a delete still saves."""
    if len(set(payload.ids)) != len(payload.ids):
        raise HTTPException(status_code=400, detail="Each id may appear only once")
    for position, health_id in enumerate(payload.ids):
        health = session.get(Health, health_id)
        if health is None:
            continue
        health.position = position
        session.add(health)
    session.commit()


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
