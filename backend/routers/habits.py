"""Habits: structure, windowed day data, and category stats."""
from fastapi import APIRouter, Depends, HTTPException
from sqlmodel import Session, delete, select

from database import get_session
from models import (
    HabitCategory,
    HabitCategoryData,
    HabitCategoryStats,
    HabitCheck,
    HabitCheckData,
    HabitDays,
    HabitDaysUpdate,
    HabitNote,
    HabitNoteData,
    HabitStructure,
)
from routers.common import DATE_PATTERN, validate_date_range

router = APIRouter()

# ── Habits ────────────────────────────────────────────────────────────────────
#
# Single-user interim shape (user_id fixed to "local"); day rows reference
# categories by name. notes/habits-backend-notes.md records the decisions and
# what must change before multi-user.

LOCAL_USER = "local"
MAX_HABIT_CATEGORIES = 20
MAX_HABIT_SUBCATEGORIES = 12
# Mirrors HabitPalette in the client; category colors are stored by name.
# "cyan" was dropped from the picker (too close to mint/teal) but stays
# accepted so structures that already stored it keep saving.
HABIT_COLORS = {
    "red", "orange", "yellow", "green", "mint", "teal",
    "cyan", "blue", "indigo", "purple", "pink", "brown",
}


@router.get("/habits/structure", response_model=HabitStructure)
def get_habit_structure(session: Session = Depends(get_session)):
    rows = session.exec(
        select(HabitCategory)
        .where(HabitCategory.user_id == LOCAL_USER)
        .order_by(HabitCategory.position)
    ).all()
    return HabitStructure(categories=[
        HabitCategoryData(
            name=row.name,
            subcategories=row.subcategories,
            collapsed=row.collapsed,
            color=row.color,
            schedule=row.schedule,
            schedule_effective_from=row.schedule_effective_from,
        )
        for row in rows
    ])


@router.put("/habits/structure", status_code=204)
def put_habit_structure(payload: HabitStructure, session: Session = Depends(get_session)):
    """Replace the user's categories wholesale (at most 10 rows). Validation
    mirrors the client's rules so a second client can't sneak past them."""
    if len(payload.categories) > MAX_HABIT_CATEGORIES:
        raise HTTPException(status_code=400, detail=f"At most {MAX_HABIT_CATEGORIES} categories")
    names = [category.name.strip() for category in payload.categories]
    if any(not name for name in names):
        raise HTTPException(status_code=400, detail="Category names cannot be empty")
    if len({name.lower() for name in names}) != len(names):
        raise HTTPException(status_code=400, detail="Category names must be unique")
    for category in payload.categories:
        columns = [column.strip() for column in category.subcategories]
        if len(columns) > MAX_HABIT_SUBCATEGORIES:
            raise HTTPException(status_code=400, detail=f"At most {MAX_HABIT_SUBCATEGORIES} columns per category")
        if any(not column for column in columns):
            raise HTTPException(status_code=400, detail="Column names cannot be empty")
        if len({column.lower() for column in columns}) != len(columns):
            raise HTTPException(status_code=400, detail="Column names must be unique within a category")
        if category.color is not None and category.color not in HABIT_COLORS:
            raise HTTPException(status_code=400, detail="Unknown category color")
        if category.schedule is not None and len(category.schedule) != 7:
            raise HTTPException(status_code=400, detail="A schedule needs exactly 7 entries")
        if category.schedule_effective_from and not DATE_PATTERN.match(category.schedule_effective_from):
            raise HTTPException(status_code=400, detail="schedule_effective_from must be YYYY-MM-DD")
    session.exec(delete(HabitCategory).where(HabitCategory.user_id == LOCAL_USER))
    for position, category in enumerate(payload.categories):
        session.add(HabitCategory(
            user_id=LOCAL_USER,
            name=category.name.strip(),
            position=position,
            subcategories=[column.strip() for column in category.subcategories],
            collapsed=category.collapsed,
            color=category.color,
            schedule=category.schedule,
            schedule_effective_from=category.schedule_effective_from,
        ))
    session.commit()


@router.get("/habits/category-stats", response_model=HabitCategoryStats)
def get_habit_category_stats(
    name: str, subcategory: str | None = None, session: Session = Depends(get_session)
):
    """Counts every stored check and note under a category name, across all
    dates — including rows outside any client window. With subcategory,
    counts only that column's checks; notes are category-level, so a column
    deletion never touches them and the count stays 0."""
    check_query = select(HabitCheck).where(
        HabitCheck.user_id == LOCAL_USER,
        HabitCheck.category == name,
    )
    if subcategory is not None:
        check_query = check_query.where(HabitCheck.subcategory == subcategory)
    checks = session.exec(check_query).all()
    if subcategory is not None:
        return HabitCategoryStats(checks=len(checks), notes=0)
    notes = session.exec(
        select(HabitNote).where(
            HabitNote.user_id == LOCAL_USER,
            HabitNote.category == name,
        )
    ).all()
    return HabitCategoryStats(checks=len(checks), notes=len(notes))


@router.get("/habits/days", response_model=HabitDays)
def get_habit_days(start: str, end: str, session: Session = Depends(get_session)):
    """All stored checks and notes in [start, end); the client windows its
    fetches like the meal calendar."""
    validate_date_range(start, end)
    checks = session.exec(
        select(HabitCheck).where(
            HabitCheck.user_id == LOCAL_USER,
            HabitCheck.date >= start,
            HabitCheck.date < end,
        )
    ).all()
    notes = session.exec(
        select(HabitNote).where(
            HabitNote.user_id == LOCAL_USER,
            HabitNote.date >= start,
            HabitNote.date < end,
        )
    ).all()
    return HabitDays(
        checks=[
            HabitCheckData(date=check.date, category=check.category, subcategory=check.subcategory)
            for check in checks
        ],
        notes=[
            HabitNoteData(date=note.date, category=note.category, text=note.text)
            for note in notes
        ],
    )


@router.put("/habits/days", status_code=204)
def put_habit_days(payload: HabitDaysUpdate, session: Session = Depends(get_session)):
    """Replace the [start, end) range wholesale — the PUT /calendar pattern,
    so the client can blindly re-save its window after any edit (including
    undo/redo) without per-row diffing."""
    validate_date_range(payload.start, payload.end)
    session.exec(delete(HabitCheck).where(
        HabitCheck.user_id == LOCAL_USER,
        HabitCheck.date >= payload.start,
        HabitCheck.date < payload.end,
    ))
    session.exec(delete(HabitNote).where(
        HabitNote.user_id == LOCAL_USER,
        HabitNote.date >= payload.start,
        HabitNote.date < payload.end,
    ))
    for check in payload.checks:
        if not (payload.start <= check.date < payload.end):
            continue
        session.add(HabitCheck(
            user_id=LOCAL_USER,
            date=check.date,
            category=check.category,
            subcategory=check.subcategory,
        ))
    for note in payload.notes:
        if not (payload.start <= note.date < payload.end) or not note.text:
            continue
        session.add(HabitNote(
            user_id=LOCAL_USER,
            date=note.date,
            category=note.category,
            text=note.text,
        ))
    session.commit()
