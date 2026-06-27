from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from sqlmodel import Session, select

from database import get_session, init_db
from models import Health, HealthCreate, HealthRead, HealthUpdate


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
