from datetime import datetime, timezone
from typing import Dict, List, Optional

from pydantic import BaseModel
from sqlalchemy import Column
from sqlalchemy.types import JSON
from sqlmodel import SQLModel, Field


class NutritionFields(BaseModel):
    """The six macro fields. None means unknown/not entered (distinct from 0)."""
    calories: Optional[float] = None
    fat: Optional[float] = None
    protein: Optional[float] = None
    carbs: Optional[float] = None
    fiber: Optional[float] = None
    sugar: Optional[float] = None


class ComboItem(NutritionFields):
    name: str
    quantity: str = ""


class ItemLink(BaseModel):
    title: str = ""
    url: str


class HealthBase(NutritionFields, SQLModel):
    title: str
    category: str = "Item"
    breakfast: bool = False
    lunch: bool = False
    dinner: bool = False
    snack: bool = False
    staple: bool = False
    description: str = ""
    show_quantity: bool = False
    show_nutrition: bool = False
    source: str = "user"


class Health(HealthBase, table=True):
    """The database table."""
    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(
        default_factory=lambda: datetime.now(timezone.utc)
    )
    combo_items: List[dict] = Field(default=[], sa_column=Column(JSON))
    instructions: List[str] = Field(default=[], sa_column=Column(JSON))
    links: List[dict] = Field(default=[], sa_column=Column(JSON))
    tags: List[str] = Field(default=[], sa_column=Column(JSON))


class HealthCreate(HealthBase):
    """Body for POST /health."""
    combo_items: List[ComboItem] = []
    instructions: List[str] = []
    links: List[ItemLink] = []
    tags: List[str] = []


class HealthUpdate(NutritionFields, SQLModel):
    """Body for PATCH /health/{id} — all fields optional."""
    title: Optional[str] = None
    category: Optional[str] = None
    breakfast: Optional[bool] = None
    lunch: Optional[bool] = None
    dinner: Optional[bool] = None
    snack: Optional[bool] = None
    staple: Optional[bool] = None
    description: Optional[str] = None
    show_quantity: Optional[bool] = None
    show_nutrition: Optional[bool] = None
    source: Optional[str] = None
    combo_items: Optional[List[ComboItem]] = None
    instructions: Optional[List[str]] = None
    links: Optional[List[ItemLink]] = None
    tags: Optional[List[str]] = None


class HealthRead(HealthBase):
    """Shape returned to clients."""
    id: int
    created_at: datetime
    combo_items: List[ComboItem] = []
    instructions: List[str] = []
    links: List[ItemLink] = []
    tags: List[str] = []


# ── Meal-plan calendar ────────────────────────────────────────────────────────
#
# Dates are "YYYY-MM-DD" strings and times "HH:MM" strings throughout — the
# calendar is a local-day grid, so storing wall-clock strings sidesteps the
# SQLite timezone-stripping issue that bit `created_at`. ISO date strings
# compare lexicographically, so indexed range queries work directly.


class CalendarSlot(SQLModel, table=True):
    """One meal slot that has content: assigned foods and/or a time.
    Empty slots are not stored. `foods` maps health id → quantity."""
    id: Optional[int] = Field(default=None, primary_key=True)
    date: str = Field(index=True)
    slot_index: int
    time: Optional[str] = None
    foods: dict = Field(default={}, sa_column=Column(JSON))


class CalendarDay(SQLModel, table=True):
    """Per-day meal-slot count, stored only for days the user has changed
    from the app-side default of 4."""
    id: Optional[int] = Field(default=None, primary_key=True)
    date: str = Field(index=True)
    slot_count: int = 4


# ── Habits ────────────────────────────────────────────────────────────────────
#
# Same date conventions as the meal-plan calendar: days are "YYYY-MM-DD"
# strings, and schedule weekday arrays are Monday-first, 0-indexed. Interim
# single-user shape — day rows reference categories by name; see
# notes/habits-backend-notes.md for the ID-based contract multi-user requires.


class HabitCategory(SQLModel, table=True):
    """One habit category: ordered subcategory columns, collapse state, and
    the optional weekly note schedule (7 Mon–Sun texts + the week it took
    effect)."""
    id: Optional[int] = Field(default=None, primary_key=True)
    user_id: str = Field(default="local", index=True)
    name: str
    position: int = 0
    subcategories: List[str] = Field(default=[], sa_column=Column(JSON))
    collapsed: bool = False
    color: Optional[str] = None
    schedule: Optional[list] = Field(default=None, sa_column=Column(JSON))
    schedule_effective_from: Optional[str] = None


class HabitCheck(SQLModel, table=True):
    """One checked habit box; unchecked boxes are not stored. subcategory is
    "" for a category's unnamed first column."""
    id: Optional[int] = Field(default=None, primary_key=True)
    user_id: str = Field(default="local", index=True)
    date: str = Field(index=True)
    category: str
    subcategory: str = ""


class HabitNote(SQLModel, table=True):
    """One day's note for a category; empty notes are not stored."""
    id: Optional[int] = Field(default=None, primary_key=True)
    user_id: str = Field(default="local", index=True)
    date: str = Field(index=True)
    category: str
    text: str = ""


class HabitCategoryData(BaseModel):
    name: str
    subcategories: List[str] = []
    collapsed: bool = False
    color: Optional[str] = None
    schedule: Optional[List[str]] = None
    schedule_effective_from: Optional[str] = None


class HabitStructure(BaseModel):
    """GET/PUT /habits/structure: the user's categories, wholesale, in
    display order."""
    categories: List[HabitCategoryData] = []


class HabitCheckData(BaseModel):
    date: str
    category: str
    subcategory: str = ""


class HabitNoteData(BaseModel):
    date: str
    category: str
    text: str


class HabitDays(BaseModel):
    """Response for GET /habits/days: every stored check/note in [start, end)."""
    checks: List[HabitCheckData] = []
    notes: List[HabitNoteData] = []


class HabitDaysUpdate(HabitDays):
    """Body for PUT /habits/days: replaces the [start, end) range wholesale,
    mirroring PUT /calendar."""
    start: str
    end: str


class HabitCategoryStats(BaseModel):
    """Response for GET /habits/category-stats: how many stored rows a
    category's deletion would affect, across all dates — shown in the
    client's delete confirmation."""
    checks: int = 0
    notes: int = 0


# ── AI usage tracking ─────────────────────────────────────────────────────────


class AIUsage(SQLModel, table=True):
    """Per-client daily counter for AI endpoint calls, backing the daily rate
    limit. Persistent (unlike the in-memory burst window) so restarting the
    server doesn't reset anyone's quota. date is a UTC "YYYY-MM-DD" string."""
    id: Optional[int] = Field(default=None, primary_key=True)
    client_id: str = Field(index=True)
    date: str = Field(index=True)
    count: int = 0


class CalendarSlotData(BaseModel):
    date: str
    slot_index: int
    time: Optional[str] = None
    foods: Dict[int, float] = {}


class CalendarDayCount(BaseModel):
    date: str
    slot_count: int


class CalendarWindow(BaseModel):
    """Response for GET /calendar: every stored slot/day in [start, end)."""
    slots: List[CalendarSlotData] = []
    day_counts: List[CalendarDayCount] = []


class CalendarWindowUpdate(CalendarWindow):
    """Body for PUT /calendar: replaces the [start, end) range wholesale."""
    start: str
    end: str
