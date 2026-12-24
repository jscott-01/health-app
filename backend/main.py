from contextlib import asynccontextmanager

from dotenv import load_dotenv
from fastapi import FastAPI

from database import init_db
from routers import ai, calendar, health

load_dotenv()


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_db()
    yield


app = FastAPI(title="Health API", lifespan=lifespan)

# No CORS headers on purpose: the iOS app doesn't need them, and without them
# browsers stop other websites from reading or changing this server's data.


@app.get("/status")
def status():
    return {"status": "ok"}

app.include_router(health.router)
app.include_router(calendar.router)
app.include_router(ai.router)
