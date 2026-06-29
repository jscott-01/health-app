import json
import os
from contextlib import asynccontextmanager

import anthropic
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from sqlmodel import Session, select

from database import get_session, init_db
from models import Health, HealthCreate, HealthRead, HealthUpdate

load_dotenv()


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_db()
    yield


app = FastAPI(title="Health API", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/status")
def status():
    return {"status": "ok"}


@app.get("/health", response_model=list[HealthRead])
def list_health(session: Session = Depends(get_session)):
    return session.exec(select(Health).order_by(Health.created_at.asc())).all()


@app.post("/health", response_model=HealthRead, status_code=201)
def create_health(payload: HealthCreate, session: Session = Depends(get_session)):
    health = Health(**payload.model_dump())
    session.add(health)
    session.commit()
    session.refresh(health)
    return health


@app.get("/health/{health_id}", response_model=HealthRead)
def get_health(health_id: int, session: Session = Depends(get_session)):
    health = session.get(Health, health_id)
    if not health:
        raise HTTPException(status_code=404, detail="Health record not found")
    return health


@app.patch("/health/{health_id}", response_model=HealthRead)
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


@app.delete("/health/{health_id}", status_code=204)
def delete_health(health_id: int, session: Session = Depends(get_session)):
    health = session.get(Health, health_id)
    if not health:
        raise HTTPException(status_code=404, detail="Health record not found")
    session.delete(health)
    session.commit()


# ── Nutrition estimation ──────────────────────────────────────────────────────

class NutritionInput(BaseModel):
    name: str
    quantity: str

class NutritionEstimateRequest(BaseModel):
    items: list[NutritionInput]

class NutritionResult(BaseModel):
    name: str
    calories: str
    fat: str
    protein: str
    net_carbs: str

class NutritionEstimateResponse(BaseModel):
    items: list[NutritionResult]


@app.post("/nutrition/estimate", response_model=NutritionEstimateResponse)
def estimate_nutrition(payload: NutritionEstimateRequest):
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        raise HTTPException(status_code=500, detail="ANTHROPIC_API_KEY not configured")

    items_text = "\n".join(
        f"- {item.name}, {item.quantity}" for item in payload.items
    )

    client = anthropic.Anthropic(api_key=api_key)
    message = client.messages.create(
        model="claude-haiku-4-5-20251001",
        max_tokens=512,
        messages=[{
            "role": "user",
            "content": (
                "You are a nutrition expert. For each food item and quantity listed, "
                "provide estimated nutritional values.\n\n"
                f"Items:\n{items_text}\n\n"
                "Respond with ONLY a JSON array in this exact format, no other text:\n"
                '[{"name":"item name","calories":"123","fat":"10","protein":"20","net_carbs":"5"}]\n\n'
                "Rules:\n"
                "- All numeric values as strings with no units\n"
                "- Estimate based on typical nutritional data\n"
                "- Preserve the exact item name from the input\n"
                "- Return items in the same order as the input"
            )
        }]
    )

    raw = message.content[0].text.strip()
    if raw.startswith("```"):
        parts = raw.split("```")
        raw = parts[1][4:] if parts[1].startswith("json") else parts[1]
    raw = raw.strip()

    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError:
        raise HTTPException(status_code=502, detail="AI returned unparseable response")

    return NutritionEstimateResponse(
        items=[NutritionResult(**item) for item in parsed]
    )
