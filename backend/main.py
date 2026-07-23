import ipaddress
import json
import os
import re
import socket
import time
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from urllib.parse import parse_qs, urlparse

import anthropic
import httpx
import trafilatura
import yt_dlp
from youtube_transcript_api import YouTubeTranscriptApi
from youtube_transcript_api._errors import NoTranscriptFound
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from sqlmodel import Session, delete, select

from database import get_session, init_db
from models import (
    AIUsage,
    CalendarDay,
    CalendarDayCount,
    CalendarSlot,
    CalendarSlotData,
    CalendarWindow,
    CalendarWindowUpdate,
    ComboItem,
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
    Health,
    HealthCreate,
    HealthRead,
    HealthUpdate,
    ItemLink,
    NutritionFields,
)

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
def list_health(source: str | None = None, session: Session = Depends(get_session)):
    query = select(Health).order_by(Health.created_at.asc())
    if source is not None:
        query = query.where(Health.source == source)
    return session.exec(query).all()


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


# ── Meal-plan calendar ────────────────────────────────────────────────────────

DATE_PATTERN = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def _validate_calendar_range(start: str, end: str) -> None:
    if not (DATE_PATTERN.match(start) and DATE_PATTERN.match(end)):
        raise HTTPException(status_code=400, detail="Dates must be YYYY-MM-DD")
    if start >= end:
        raise HTTPException(status_code=400, detail="start must be before end")


@app.get("/calendar", response_model=CalendarWindow)
def get_calendar(start: str, end: str, session: Session = Depends(get_session)):
    """All stored calendar state in [start, end). The client windows its
    fetches to the visible week plus a buffer — never the full history."""
    _validate_calendar_range(start, end)
    slots = session.exec(
        select(CalendarSlot).where(CalendarSlot.date >= start, CalendarSlot.date < end)
    ).all()
    days = session.exec(
        select(CalendarDay).where(CalendarDay.date >= start, CalendarDay.date < end)
    ).all()
    return CalendarWindow(
        slots=[
            CalendarSlotData(date=s.date, slot_index=s.slot_index, time=s.time, foods=s.foods)
            for s in slots
        ],
        day_counts=[CalendarDayCount(date=d.date, slot_count=d.slot_count) for d in days],
    )


@app.put("/calendar", status_code=204)
def put_calendar(payload: CalendarWindowUpdate, session: Session = Depends(get_session)):
    """Replace the [start, end) range wholesale with the payload's rows.
    Idempotent, so the client can blindly re-save its window after any edit
    (including undo/redo) without tracking per-row diffs. Payload rows outside
    the declared range are dropped rather than duplicating rows the delete
    didn't cover."""
    _validate_calendar_range(payload.start, payload.end)
    session.exec(delete(CalendarSlot).where(
        CalendarSlot.date >= payload.start, CalendarSlot.date < payload.end
    ))
    session.exec(delete(CalendarDay).where(
        CalendarDay.date >= payload.start, CalendarDay.date < payload.end
    ))
    for slot in payload.slots:
        if not (payload.start <= slot.date < payload.end):
            continue
        if not slot.foods and slot.time is None:
            continue
        session.add(CalendarSlot(
            date=slot.date,
            slot_index=slot.slot_index,
            time=slot.time,
            foods={str(food_id): quantity for food_id, quantity in slot.foods.items()},
        ))
    for day in payload.day_counts:
        if not (payload.start <= day.date < payload.end):
            continue
        session.add(CalendarDay(date=day.date, slot_count=day.slot_count))
    session.commit()


# ── Habits ────────────────────────────────────────────────────────────────────
#
# Single-user interim shape (user_id fixed to "local"); day rows reference
# categories by name. notes/habits-backend-notes.md records the decisions and
# what must change before multi-user.

LOCAL_USER = "local"
MAX_HABIT_CATEGORIES = 10
MAX_HABIT_SUBCATEGORIES = 12


@app.get("/habits/structure", response_model=HabitStructure)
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
            schedule=row.schedule,
            schedule_effective_from=row.schedule_effective_from,
        )
        for row in rows
    ])


@app.put("/habits/structure", status_code=204)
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
            schedule=category.schedule,
            schedule_effective_from=category.schedule_effective_from,
        ))
    session.commit()


@app.get("/habits/category-stats", response_model=HabitCategoryStats)
def get_habit_category_stats(name: str, session: Session = Depends(get_session)):
    """Counts every stored check and note under a category name, across all
    dates — including rows outside any client window."""
    checks = session.exec(
        select(HabitCheck).where(
            HabitCheck.user_id == LOCAL_USER,
            HabitCheck.category == name,
        )
    ).all()
    notes = session.exec(
        select(HabitNote).where(
            HabitNote.user_id == LOCAL_USER,
            HabitNote.category == name,
        )
    ).all()
    return HabitCategoryStats(checks=len(checks), notes=len(notes))


@app.get("/habits/days", response_model=HabitDays)
def get_habit_days(start: str, end: str, session: Session = Depends(get_session)):
    """All stored checks and notes in [start, end); the client windows its
    fetches like the meal calendar."""
    _validate_calendar_range(start, end)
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


@app.put("/habits/days", status_code=204)
def put_habit_days(payload: HabitDaysUpdate, session: Session = Depends(get_session)):
    """Replace the [start, end) range wholesale — the PUT /calendar pattern,
    so the client can blindly re-save its window after any edit (including
    undo/redo) without per-row diffing."""
    _validate_calendar_range(payload.start, payload.end)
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


# ── AI rate limiting ──────────────────────────────────────────────────────────
#
# Two layers, both keyed per client (the app's X-Client-ID header, falling
# back to IP), protecting the prepaid API credits from bugs and abuse:
# a short in-memory burst window, and a persistent daily cap in SQLite.
# Blocked requests never reach the Anthropic API. When real user accounts
# exist, only _client_id needs to change.

AI_BURST_LIMIT = int(os.environ.get("AI_BURST_LIMIT", "10"))    # per minute
AI_DAILY_LIMIT = int(os.environ.get("AI_DAILY_LIMIT", "100"))   # per UTC day

# Recent call timestamps per client (monotonic seconds). In-memory is fine
# here: a restart forgiving the last minute's burst count is harmless — the
# daily cap in the DB is the layer that must survive restarts.
_recent_ai_calls: dict[str, deque] = defaultdict(deque)


def _client_id(request: Request) -> str:
    if header := request.headers.get("x-client-id"):
        return header[:64]
    return request.client.host if request.client else "unknown"


def enforce_ai_rate_limit(request: Request, session: Session = Depends(get_session)) -> None:
    """FastAPI dependency for the AI endpoints. Counts attempts (not
    successes), so hammering a failing endpoint still burns quota."""
    client = _client_id(request)

    now = time.monotonic()
    window = _recent_ai_calls[client]
    while window and now - window[0] > 60:
        window.popleft()
    if len(window) >= AI_BURST_LIMIT:
        raise HTTPException(
            status_code=429,
            detail="Too many AI requests at once — wait a minute and try again.",
        )

    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    usage = session.exec(
        select(AIUsage).where(AIUsage.client_id == client, AIUsage.date == today)
    ).first()
    if usage and usage.count >= AI_DAILY_LIMIT:
        raise HTTPException(
            status_code=429,
            detail=f"You've reached today's AI limit ({AI_DAILY_LIMIT} requests). "
            "It resets at midnight UTC.",
        )
    if usage:
        usage.count += 1
    else:
        usage = AIUsage(client_id=client, date=today, count=1)
    session.add(usage)
    session.commit()
    window.append(now)


# ── Nutrition estimation ──────────────────────────────────────────────────────

class NutritionInput(BaseModel):
    name: str
    quantity: str

class NutritionEstimateRequest(BaseModel):
    items: list[NutritionInput]

class NutritionResult(NutritionFields):
    name: str
    net_carbs: float | None = None

class NutritionEstimateResponse(BaseModel):
    items: list[NutritionResult]


def _compute_net_carbs(carbs: float | None, fiber: float | None) -> float | None:
    """carbs minus fiber, clamped at 0. Computed here rather than asked of the AI."""
    if carbs is None:
        return None
    return max(carbs - (fiber or 0.0), 0.0)


def _parse_ai_json(message) -> dict | list:
    """Strip an optional markdown code fence from a Claude response and parse it as JSON."""
    raw = message.content[0].text.strip()
    if raw.startswith("```"):
        parts = raw.split("```")
        raw = parts[1][4:] if parts[1].startswith("json") else parts[1]
    raw = raw.strip()
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        raise HTTPException(status_code=502, detail="AI returned an unparseable response")


def _ask_claude(model: str, content, system: str | None = None) -> dict | list:
    """Send a single user message to Claude and parse its JSON reply.
    API failures are mapped to friendly HTTP errors (most specific first —
    BadRequest/RateLimit are subclasses of APIStatusError) so the app shows a
    useful message instead of a bare 500. Exhausted prepaid credits surface as
    a 400 whose message mentions the credit balance."""
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        raise HTTPException(status_code=500, detail="ANTHROPIC_API_KEY not configured")

    client = anthropic.Anthropic(api_key=api_key)
    kwargs = {"system": system} if system else {}
    try:
        message = client.messages.create(
            model=model,
            max_tokens=2048,
            messages=[{"role": "user", "content": content}],
            **kwargs,
        )
    except anthropic.AuthenticationError:
        raise HTTPException(status_code=500, detail="The AI API key is invalid or revoked.")
    except anthropic.BadRequestError as e:
        if "credit balance" in str(e).lower():
            raise HTTPException(
                status_code=503,
                detail="AI features are temporarily unavailable — the app is out of "
                "AI credits. Everything else still works.",
            )
        raise HTTPException(status_code=502, detail=f"The AI rejected the request: {e.message}")
    except anthropic.RateLimitError:
        raise HTTPException(
            status_code=503,
            detail="The AI is handling too many requests right now. Try again in a minute.",
        )
    except anthropic.APIStatusError:
        raise HTTPException(
            status_code=503,
            detail="The AI service is temporarily unavailable. Try again in a few minutes.",
        )
    except anthropic.APIConnectionError:
        raise HTTPException(
            status_code=502,
            detail="Couldn't reach the AI service. Check the server's internet connection.",
        )
    return _parse_ai_json(message)


@app.post(
    "/nutrition/estimate",
    response_model=NutritionEstimateResponse,
    dependencies=[Depends(enforce_ai_rate_limit)],
)
def estimate_nutrition(payload: NutritionEstimateRequest):
    items_text = "\n".join(
        f"- {item.name}, {item.quantity}" for item in payload.items
    )

    parsed = _ask_claude(
        model="claude-sonnet-4-6",
        content=(
            "You are a nutrition expert. For each food item and quantity listed, "
            "provide estimated nutritional values.\n\n"
            f"Items:\n{items_text}\n\n"
            "Respond with ONLY a JSON array in this exact format, no other text:\n"
            '[{"name":"item name","calories":123,"fat":10,"protein":20,"carbs":5,"fiber":2}]\n\n'
            "Rules:\n"
            "- All nutrition values as JSON numbers with no units or quotes; use null if unknown\n"
            "- Estimate based on typical nutritional data\n"
            "- Preserve the exact item name from the input\n"
            "- Return items in the same order as the input"
        ),
    )

    results = []
    for item in parsed:
        result = NutritionResult(**item)
        result.net_carbs = _compute_net_carbs(result.carbs, result.fiber)
        results.append(result)

    return NutritionEstimateResponse(items=results)


# ── Barcode lookup (Open Food Facts) ──────────────────────────────────────────

OPEN_FOOD_FACTS_URL = "https://world.openfoodfacts.org/api/v2/product/{code}.json"


class BarcodeLookupResponse(BaseModel):
    title: str = ""
    calories: float | None = None
    fat: float | None = None
    protein: float | None = None
    carbs: float | None = None
    fiber: float | None = None
    serving: str = ""


def _nutriment_value(nutriments: dict, key: str) -> float | None:
    value = nutriments.get(key)
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


@app.get("/barcode/{code}", response_model=BarcodeLookupResponse)
def lookup_barcode(code: str):
    code = code.strip()
    if not code.isdigit():
        raise HTTPException(status_code=400, detail="Barcode must be numeric")

    try:
        with httpx.Client(
            timeout=10.0,
            headers={"User-Agent": "HealthApp/1.0 (personal use; contact: n/a)"},
        ) as client:
            response = client.get(
                OPEN_FOOD_FACTS_URL.format(code=code),
                params={"fields": "product_name,nutriments,serving_size"},
            )
    except httpx.TimeoutException:
        raise HTTPException(status_code=400, detail="Barcode lookup timed out")
    except httpx.RequestError as e:
        raise HTTPException(status_code=400, detail=f"Could not reach barcode database: {e}")

    if response.status_code == 404:
        raise HTTPException(status_code=404, detail="No product found for this barcode")
    if response.status_code >= 400:
        raise HTTPException(
            status_code=400,
            detail=f"Barcode database returned {response.status_code}",
        )

    data = response.json()
    if data.get("status") != 1 or "product" not in data:
        raise HTTPException(status_code=404, detail="No product found for this barcode")

    product = data["product"]
    nutriments = product.get("nutriments", {})
    has_serving = "energy-kcal_serving" in nutriments
    suffix = "_serving" if has_serving else "_100g"

    return BarcodeLookupResponse(
        title=product.get("product_name", ""),
        calories=_nutriment_value(nutriments, f"energy-kcal{suffix}"),
        fat=_nutriment_value(nutriments, f"fat{suffix}"),
        protein=_nutriment_value(nutriments, f"proteins{suffix}"),
        carbs=_nutriment_value(nutriments, f"carbohydrates{suffix}"),
        fiber=_nutriment_value(nutriments, f"fiber{suffix}"),
        serving=product.get("serving_size", "") if has_serving else "100 g",
    )


# ── Combo generation ──────────────────────────────────────────────────────────

def _validate_url_safety(url: str) -> None:
    """Reject URLs that resolve to private/loopback addresses (SSRF protection)."""
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https"):
        raise HTTPException(status_code=400, detail="URL must use http or https")
    host = parsed.hostname
    if not host:
        raise HTTPException(status_code=400, detail="Invalid URL")
    try:
        ip_str = socket.gethostbyname(host)
        addr = ipaddress.ip_address(ip_str)
    except socket.gaierror:
        raise HTTPException(status_code=400, detail="Could not resolve host")
    if addr.is_private or addr.is_loopback or addr.is_link_local or addr.is_reserved or addr.is_multicast:
        raise HTTPException(status_code=400, detail="URL resolves to a restricted address")


def _extract_recipe_jsonld(html: str) -> dict | None:
    """Return the first schema.org Recipe JSON-LD object found in the HTML, or None."""
    pattern = re.compile(
        r'<script[^>]+type=["\']application/ld\+json["\'][^>]*>(.*?)</script>',
        re.DOTALL | re.IGNORECASE,
    )
    for match in pattern.finditer(html):
        try:
            data = json.loads(match.group(1).strip())
        except (json.JSONDecodeError, ValueError):
            continue
        candidates = data if isinstance(data, list) else [data]
        for item in candidates:
            if not isinstance(item, dict):
                continue
            item_type = item.get("@type", "")
            types = item_type if isinstance(item_type, list) else [item_type]
            if "Recipe" in types:
                return item
            for node in item.get("@graph", []):
                if not isinstance(node, dict):
                    continue
                node_type = node.get("@type", "")
                node_types = node_type if isinstance(node_type, list) else [node_type]
                if "Recipe" in node_types:
                    return node
    return None


# ── Video transcript extraction ───────────────────────────────────────────────

YOUTUBE_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}
# Handled via yt-dlp metadata (caption text + subtitle track when present).
VIDEO_PAGE_HOSTS = {"tiktok.com", "instagram.com"}
UNSUPPORTED_VIDEO_HOSTS = {"vimeo.com", "facebook.com"}


def _youtube_video_id(url: str) -> str | None:
    """Extract the video ID from a YouTube URL, or None if it isn't one."""
    parsed = urlparse(url)
    host = (parsed.hostname or "").lower()
    segments = [s for s in parsed.path.split("/") if s]
    if host == "youtu.be":
        return segments[0] if segments else None
    if host in YOUTUBE_HOSTS:
        if parsed.path == "/watch":
            return parse_qs(parsed.query).get("v", [None])[0]
        if len(segments) == 2 and segments[0] in ("shorts", "live", "embed"):
            return segments[1]
    return None


def _host_matches(url: str, hosts: set[str]) -> bool:
    host = (urlparse(url).hostname or "").lower()
    return any(host == h or host.endswith("." + h) for h in hosts)


def _fetch_youtube_transcript(video_id: str) -> str:
    """The video's caption track joined into plain text. Prefers English but
    takes whatever language is available — the AI extraction step handles the
    rest. Spoken transcripts are always messy free-form text, so callers route
    them to Sonnet like any other unstructured content."""
    api = YouTubeTranscriptApi()
    try:
        transcripts = api.list(video_id)
        try:
            transcript = transcripts.find_transcript(["en"])
        except NoTranscriptFound:
            transcript = next(iter(transcripts))
    except StopIteration:
        raise HTTPException(
            status_code=400,
            detail="This video has no captions to read the recipe from. "
            "Try pasting the recipe into the description field instead.",
        )
    except Exception:
        raise HTTPException(
            status_code=400,
            detail="Couldn't get this video's transcript (it may have captions "
            "disabled, be private, or be unavailable). Try pasting the recipe "
            "into the description field instead.",
        )
    text = " ".join(snippet.text for snippet in transcript.fetch()).strip()
    if not text:
        raise HTTPException(
            status_code=400,
            detail="This video's captions are empty. "
            "Try pasting the recipe into the description field instead.",
        )
    return text[:8000]


def _vtt_to_text(vtt: str) -> str:
    """Plain text from a WebVTT subtitle file: drops headers, cue numbers,
    timestamps, and inline tags, and collapses the repeated lines that rolling
    captions produce."""
    lines: list[str] = []
    for line in vtt.splitlines():
        line = line.strip()
        if (
            not line
            or "-->" in line
            or line.isdigit()
            or line.startswith(("WEBVTT", "NOTE", "STYLE", "Kind:", "Language:"))
        ):
            continue
        line = re.sub(r"<[^>]+>", "", line).strip()
        if line and (not lines or line != lines[-1]):
            lines.append(line)
    return " ".join(lines)


def _fetch_video_subtitle_text(info: dict) -> str:
    """Downloads and parses the best subtitle track from a yt-dlp info dict,
    or returns "". Prefers uploaded subtitles over auto-generated, English over
    other languages, and VTT over other formats."""
    for source in ("subtitles", "automatic_captions"):
        tracks = info.get(source) or {}
        for lang in sorted(tracks, key=lambda l: not l.lower().startswith("en")):
            formats = tracks[lang]
            fmt = next((f for f in formats if f.get("ext") == "vtt"), None) or (
                formats[0] if formats else None
            )
            if not fmt or not fmt.get("url"):
                continue
            try:
                with httpx.Client(timeout=10.0, follow_redirects=True) as client:
                    response = client.get(fmt["url"])
                    response.raise_for_status()
            except httpx.HTTPError:
                continue
            text = _vtt_to_text(response.text)
            if text:
                return text
    return ""


def _fetch_video_page_content(url: str) -> str:
    """TikTok/Instagram: no public caption API, so pull the post's metadata via
    yt-dlp — the caption/description text (where recipes usually live on these
    platforms) plus the spoken subtitle track when one exists."""
    options = {
        "skip_download": True,
        "noplaylist": True,
        "quiet": True,
        "no_warnings": True,
        "socket_timeout": 10,
    }
    try:
        with yt_dlp.YoutubeDL(options) as ydl:
            info = ydl.extract_info(url, download=False)
    except yt_dlp.utils.DownloadError:
        raise HTTPException(
            status_code=400,
            detail="Couldn't read this video — it may be private, deleted, or "
            "the platform may require a login to view it. Try pasting the "
            "recipe into the description field instead.",
        )
    # Some URL forms resolve to a single-entry playlist wrapper.
    if info.get("entries"):
        info = info["entries"][0] or {}

    title = (info.get("title") or "").strip()
    description = (info.get("description") or "").strip()
    transcript = _fetch_video_subtitle_text(info)
    # A bare title isn't enough to extract a recipe from.
    if not description and not transcript:
        raise HTTPException(
            status_code=400,
            detail="This video has no caption text or transcript to read the "
            "recipe from. Try pasting the recipe into the description field instead.",
        )
    parts = []
    if title:
        parts.append(f"Video title: {title}")
    if description:
        parts.append(f"Video post text:\n{description}")
    if transcript:
        parts.append(f"Video transcript:\n{transcript}")
    return "\n\n".join(parts)[:8000]


def _fetch_url_content(url: str) -> tuple[str, bool]:
    """Fetch URL and extract recipe content. Returns (content, is_structured_jsonld).
    Video links are read via captions/transcripts rather than the page HTML
    (which is a script shell with nothing to extract)."""
    video_id = _youtube_video_id(url)
    if video_id:
        return f"Video transcript:\n{_fetch_youtube_transcript(video_id)}", False
    if _host_matches(url, VIDEO_PAGE_HOSTS):
        return _fetch_video_page_content(url), False
    if _host_matches(url, UNSUPPORTED_VIDEO_HOSTS):
        raise HTTPException(
            status_code=400,
            detail="Video links are supported for YouTube, TikTok, and Instagram. "
            "For other platforms, paste the recipe into the description field instead.",
        )
    _validate_url_safety(url)
    try:
        with httpx.Client(
            timeout=10.0,
            follow_redirects=True,
            headers={"User-Agent": "Mozilla/5.0 (compatible; HealthApp/1.0)"},
        ) as client:
            response = client.get(url)
            response.raise_for_status()
    except httpx.TimeoutException:
        raise HTTPException(status_code=400, detail="Request to URL timed out")
    except httpx.HTTPStatusError as e:
        raise HTTPException(
            status_code=400,
            detail=f"Could not access URL: server returned {e.response.status_code}",
        )
    except httpx.RequestError as e:
        raise HTTPException(status_code=400, detail=f"Could not fetch URL: {e}")

    html = response.text
    recipe_data = _extract_recipe_jsonld(html)
    if recipe_data:
        return json.dumps(recipe_data), True

    content = trafilatura.extract(html, include_links=False, include_tables=False)
    if not content or not content.strip():
        raise HTTPException(
            status_code=400,
            detail="Could not extract recipe content from URL. Try pasting the recipe text into the description field instead.",
        )
    return content[:8000], False


class ComboGenerateRequest(BaseModel):
    description: str = ""
    yield_amount: str = ""
    image_base64: str | None = None
    image_media_type: str | None = None
    url: str | None = None


class ComboGenerateResponse(BaseModel):
    title: str = ""
    combo_items: list[ComboItem]
    instructions: list[str]
    links: list[ItemLink]


@app.post(
    "/combo/generate",
    response_model=ComboGenerateResponse,
    dependencies=[Depends(enforce_ai_rate_limit)],
)
def generate_combo(payload: ComboGenerateRequest):
    use_sonnet = bool(payload.image_base64)
    url_content: str | None = None
    source_url = payload.url.strip() if payload.url else None

    if source_url:
        url_content, is_structured = _fetch_url_content(source_url)
        if not is_structured:
            use_sonnet = True

    model = "claude-sonnet-4-6" if use_sonnet else "claude-haiku-4-5-20251001"

    context_parts = []
    if payload.description.strip():
        context_parts.append(f"Description: {payload.description.strip()}")
    if payload.yield_amount.strip():
        context_parts.append(f"Yield/servings: {payload.yield_amount.strip()}")
    if url_content:
        context_parts.append(f"Recipe source:\n{url_content}")

    user_text = "\n".join(context_parts) if context_parts else "Generate a generic healthy recipe."

    if source_url and not payload.yield_amount.strip():
        # A recipe source was given and the user didn't ask for a different yield —
        # follow the source's own quantities/servings exactly rather than scaling down.
        # For video transcripts, spoken quantities ("a cup or so of flour") are
        # normalized by the extraction rule below rather than copied verbatim.
        quantity_rule = (
            "- Use the ingredient quantities and yield exactly as given in the recipe source — "
            "do not scale or convert them to a single serving\n"
            "- If the source is a spoken video transcript, convert casual spoken amounts to "
            "standard measurements (e.g. \"a couple tablespoons or so\" → \"2 tbsp\")"
        )
    else:
        quantity_rule = (
            "- Quantities should be per-serving amounts (e.g. \"1 cup\", \"2 tbsp\", \"6 oz\")\n"
            "- Scale ingredient quantities per serving when yield is specified"
        )

    system_prompt = (
        "You are a recipe expert. Based on the provided information, "
        "generate a structured recipe with ingredients and step-by-step instructions.\n\n"
        "Respond with ONLY valid JSON in this exact format, no other text:\n"
        '{"title":"Recipe Name","combo_items":[{"name":"ingredient","quantity":"amount with unit"}],'
        '"instructions":["step 1","step 2"]}\n\n'
        "Rules:\n"
        f"{quantity_rule}\n"
        "- Instructions should be complete, concise steps\n"
        "- If a recipe source is provided, extract from it faithfully"
    )

    message_content: list[dict] = []
    if payload.image_base64:
        media_type = payload.image_media_type or "image/jpeg"
        message_content.append({
            "type": "image",
            "source": {
                "type": "base64",
                "media_type": media_type,
                "data": payload.image_base64,
            },
        })
    message_content.append({"type": "text", "text": user_text})

    parsed = _ask_claude(model=model, content=message_content, system=system_prompt)

    try:
        combo_items = [ComboItem(**item) for item in parsed.get("combo_items", [])]
    except Exception:
        combo_items = []

    links: list[ItemLink] = []
    if source_url:
        links.append(ItemLink(url=source_url, title="Recipe Source"))

    return ComboGenerateResponse(
        title=parsed.get("title", ""),
        combo_items=combo_items,
        instructions=parsed.get("instructions", []),
        links=links,
    )


class ComboEditRequest(BaseModel):
    combo_items: list[ComboItem]
    instructions: list[str] = []
    edit_instruction: str


class ComboEditResponse(BaseModel):
    combo_items: list[ComboItem]
    instructions: list[str]


@app.post(
    "/combo/edit",
    response_model=ComboEditResponse,
    dependencies=[Depends(enforce_ai_rate_limit)],
)
def edit_combo(payload: ComboEditRequest):
    instruction = payload.edit_instruction.strip()
    if not instruction:
        raise HTTPException(status_code=400, detail="Edit instruction is required")

    items_text = "\n".join(
        f"- {item.name} ({item.quantity})" if item.quantity else f"- {item.name}"
        for item in payload.combo_items
    ) or "(none)"
    instructions_text = "\n".join(
        f"{i + 1}. {step}" for i, step in enumerate(payload.instructions)
    ) or "(none)"

    system_prompt = (
        "You are a recipe expert. You will be given an existing recipe's ingredients and "
        "instructions, plus a requested edit. Apply the edit and return the FULL updated recipe "
        "(not just the parts that changed).\n\n"
        "Respond with ONLY valid JSON in this exact format, no other text:\n"
        '{"combo_items":[{"name":"ingredient","quantity":"amount with unit"}],"instructions":["step 1","step 2"]}\n\n'
        "Rules:\n"
        "- Apply the requested edit faithfully (e.g. ingredient substitutions, or scaling every "
        "quantity when asked to change the serving size)\n"
        "- Return ALL ingredients and steps, not just the ones the edit touches\n"
        "- Keep ingredients/steps unaffected by the edit exactly as given, including quantity wording\n"
        "- Quantities should include amount and unit (e.g. \"1 cup\", \"2 tbsp\")"
    )

    user_text = (
        f"Current ingredients:\n{items_text}\n\n"
        f"Current instructions:\n{instructions_text}\n\n"
        f"Requested edit: {instruction}"
    )

    parsed = _ask_claude(model="claude-sonnet-4-6", content=user_text, system=system_prompt)

    try:
        combo_items = [ComboItem(**item) for item in parsed.get("combo_items", [])]
    except Exception:
        combo_items = []

    return ComboEditResponse(
        combo_items=combo_items,
        instructions=parsed.get("instructions", []),
    )
