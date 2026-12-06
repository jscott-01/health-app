"""Meal-plan calendar: windowed GET, replace-range PUT."""
from fastapi import APIRouter, Depends
from sqlmodel import Session, delete, select

from database import get_session
from models import (
    CalendarDay,
    CalendarDayCount,
    CalendarSlot,
    CalendarSlotData,
    CalendarWindow,
    CalendarWindowUpdate,
)
from routers.common import validate_date_range

router = APIRouter()


@router.get("/calendar", response_model=CalendarWindow)
def get_calendar(start: str, end: str, session: Session = Depends(get_session)):
    """All stored calendar state in [start, end). The client windows its
    fetches to the visible week plus a buffer — never the full history."""
    validate_date_range(start, end)
    slots = session.exec(
        select(CalendarSlot).where(CalendarSlot.date >= start, CalendarSlot.date < end)
    ).all()
    days = session.exec(
        select(CalendarDay).where(CalendarDay.date >= start, CalendarDay.date < end)
    ).all()
    return CalendarWindow(
        slots=[
            CalendarSlotData(
                date=s.date, slot_index=s.slot_index,
                foods=s.foods, entries=s.entries or [],
            )
            for s in slots
            # Skips rows left over from when a slot could hold only a time.
            if s.foods or s.entries
        ],
        day_counts=[CalendarDayCount(date=d.date, slot_count=d.slot_count) for d in days],
    )


@router.put("/calendar", status_code=204)
def put_calendar(payload: CalendarWindowUpdate, session: Session = Depends(get_session)):
    """Replace the [start, end) range wholesale with the payload's rows.
    Idempotent, so the client can blindly re-save its window after any edit
    (including undo/redo) without tracking per-row diffs. Payload rows outside
    the declared range are dropped rather than duplicating rows the delete
    didn't cover."""
    validate_date_range(payload.start, payload.end)
    session.exec(delete(CalendarSlot).where(
        CalendarSlot.date >= payload.start, CalendarSlot.date < payload.end
    ))
    session.exec(delete(CalendarDay).where(
        CalendarDay.date >= payload.start, CalendarDay.date < payload.end
    ))
    for slot in payload.slots:
        if not (payload.start <= slot.date < payload.end):
            continue
        if not slot.foods and not slot.entries:
            continue
        session.add(CalendarSlot(
            date=slot.date,
            slot_index=slot.slot_index,
            foods={str(food_id): quantity for food_id, quantity in slot.foods.items()},
            entries=[entry.model_dump() for entry in slot.entries],
        ))
    for day in payload.day_counts:
        if not (payload.start <= day.date < payload.end):
            continue
        session.add(CalendarDay(date=day.date, slot_count=day.slot_count))
    session.commit()
