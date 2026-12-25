from datetime import datetime, timezone
from typing import Dict, List, Optional

from pydantic import BaseModel, ValidationInfo, field_validator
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
    # Set instead of deleting a food that meals still reference, so those
    # meals keep its name and nutrition. Hidden from the app's food list.
    archived: bool = False


class Health(HealthBase, table=True):
    """The database table."""
    # AUTOINCREMENT: without it SQLite gives the newest food's id to the next
    # one after a delete, and whatever still refers to the old id (calendar
    # undo, the app's saved servings) would then mean the wrong food.
    __table_args__ = {"sqlite_autoincrement": True}

    id: Optional[int] = Field(default=None, primary_key=True)
    created_at: datetime = Field(
        default_factory=lambda: datetime.now(timezone.utc)
    )
    # Where the food sits in the app's list. Server-side only: clients get
    # the list already in this order and send changes to PUT /health/order.
    position: int = 0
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
    """Body for PATCH /health/{id} — all fields optional. A null clears a
    nutrition value; on any other field it is rejected, because a stored null
    there would make every later GET /health fail."""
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
    archived: Optional[bool] = None
    combo_items: Optional[List[ComboItem]] = None
    instructions: Optional[List[str]] = None
    links: Optional[List[ItemLink]] = None
    tags: Optional[List[str]] = None

    # Runs only for fields present in the body, so omitting one stays fine.
    @field_validator("*", mode="before")
    @classmethod
    def _only_nutrition_can_be_null(cls, value, info: ValidationInfo):
        if value is None and info.field_name not in NutritionFields.model_fields:
            raise ValueError("can't be null; omit it to leave it unchanged")
        return value


class HealthRead(HealthBase):
    """Shape returned to clients."""
    id: int
    created_at: datetime
    combo_items: List[ComboItem] = []
    instructions: List[str] = []
    links: List[ItemLink] = []
    tags: List[str] = []


class HealthOrder(BaseModel):
    """Body for PUT /health/order: food ids in their new list order."""
    ids: List[int]


class HealthDeleteResult(BaseModel):
    """Response for DELETE /health/{id}: whether the record was archived
    (still referenced by a meal) rather than removed."""
    archived: bool


# ── Meal-plan calendar ────────────────────────────────────────────────────────
#
# Dates are "YYYY-MM-DD" strings throughout — the
# calendar is a local-day grid, so storing wall-clock strings sidesteps the
# SQLite timezone-stripping issue that bit `created_at`. ISO date strings
# compare lexicographically, so indexed range queries work directly.


class CalendarSlot(SQLModel, table=True):
    """One meal slot that has content: assigned foods and/or one-off
    entries. Empty slots are not stored. `foods` maps health id →
    quantity; `entries` holds one-off meals (see CalendarEntry).

    Databases from before slot times were removed still carry an unused
    nullable `time` column; it is never read or written."""
    id: Optional[int] = Field(default=None, primary_key=True)
    date: str = Field(index=True)
    slot_index: int
    foods: dict = Field(default={}, sa_column=Column(JSON))
    entries: list = Field(default=[], sa_column=Column(JSON))


class CalendarDay(SQLModel, table=True):
    """Per-day meal-slot count, stored only for days the user has changed
    from the app-side default of 4."""
    id: Optional[int] = Field(default=None, primary_key=True)
    date: str = Field(index=True)
    slot_count: int = 4


# ── AI usage tracking ─────────────────────────────────────────────────────────


class AIUsage(SQLModel, table=True):
    """Per-client daily counter for AI endpoint calls, backing the daily rate
    limit. Persistent (unlike the in-memory burst window) so restarting the
    server doesn't reset anyone's quota. date is a UTC "YYYY-MM-DD" string."""
    id: Optional[int] = Field(default=None, primary_key=True)
    client_id: str = Field(index=True)
    date: str = Field(index=True)
    count: int = 0


class CalendarEntry(NutritionFields):
    """A one-off meal logged straight onto a slot (typed, or estimated from
    a description or photo) without becoming a Health record. Nutrition is
    for the whole amount eaten. `id` is client-generated and only needs to
    be unique within its slot."""
    id: str
    name: str


class CalendarSlotData(BaseModel):
    date: str
    slot_index: int
    foods: Dict[int, float] = {}
    entries: List[CalendarEntry] = []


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
