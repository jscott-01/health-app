"""CRUD for Health records (food items and combos)."""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func
from sqlmodel import Session, select

from database import get_session
from models import (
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


@router.delete("/health/{health_id}", response_model=HealthDeleteResult)
def delete_health(health_id: int, session: Session = Depends(get_session)):
    """Archives a food: it leaves the food list, but meals that hold it keep
    its name and nutrition, and an undo in the app can bring it back under
    the same id. `init_db()` removes the ones no meal holds at startup."""
    health = session.get(Health, health_id)
    if not health:
        raise HTTPException(status_code=404, detail="Health record not found")
    health.archived = True
    session.add(health)
    session.commit()
    return HealthDeleteResult(archived=True)
