from datetime import datetime, timezone
from typing import List, Optional

from pydantic import BaseModel
from sqlalchemy import Column
from sqlalchemy.types import JSON
from sqlmodel import SQLModel, Field


class NutritionFields(BaseModel):
    calories: str = ""
    fat: str = ""
    protein: str = ""
    carbs: str = ""
    fiber: str = ""


class OptionalNutritionFields(BaseModel):
    calories: Optional[str] = None
    fat: Optional[str] = None
    protein: Optional[str] = None
    carbs: Optional[str] = None
    fiber: Optional[str] = None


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


class HealthUpdate(OptionalNutritionFields, SQLModel):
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
