import ipaddress
import json
import os
import re
import socket
from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager
from functools import lru_cache
from urllib.parse import urlparse

import anthropic
import httpx
import trafilatura
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from sqlmodel import Session, select

from database import get_session, init_db
from models import ComboItem, Health, HealthCreate, HealthRead, HealthUpdate, ItemLink, NutritionFields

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

class NutritionResult(NutritionFields):
    name: str
    source: str = "estimated"  # "usda" if backed by a FoodData Central match, else "estimated"

class NutritionEstimateResponse(BaseModel):
    items: list[NutritionResult]


def _parse_ai_json(message) -> dict | list:
    """Strip an optional markdown code fence from a Claude response and parse it as JSON."""
    text_block = next((b for b in message.content if b.type == "text"), None)
    if text_block is None:
        raise HTTPException(status_code=502, detail="AI returned no text response")
    raw = text_block.text.strip()
    if raw.startswith("```"):
        parts = raw.split("```")
        raw = parts[1][4:] if parts[1].startswith("json") else parts[1]
    raw = raw.strip()
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        raise HTTPException(status_code=502, detail="AI returned an unparseable response")


USDA_SEARCH_URL = "https://api.nal.usda.gov/fdc/v1/foods/search"
MAX_TOOL_ROUNDS = 4  # safety cap on back-and-forth tool-use turns

USDA_TOOL = {
    "name": "search_usda_food",
    "description": (
        "Search USDA FoodData Central for a food item. Prefer this over your own estimate "
        "for common generic ingredients or recognizable branded/packaged products. Returns "
        "up to 5 candidates with per-100g nutrition — judge which (if any) matches and "
        "convert to the requested quantity yourself. You may call this multiple times in "
        "one turn to look up several items at once."
    ),
    "input_schema": {
        "type": "object",
        "properties": {
            "query": {
                "type": "string",
                "description": "Food name, e.g. 'chicken breast raw' or 'Kraft mac and cheese'",
            },
        },
        "required": ["query"],
    },
}

# Forcing the final answer through a tool call (instead of asking for free-text JSON)
# guarantees structured output — the model can't slip into prose/reasoning on the way out.
SUBMIT_TOOL = {
    "name": "submit_nutrition_estimates",
    "description": "Submit the final nutrition estimate for every requested item, in the same order given.",
    "input_schema": {
        "type": "object",
        "properties": {
            "items": {
                "type": "array",
                "items": {
                    "type": "object",
                    "properties": {
                        "name": {"type": "string", "description": "Exact item name from the input"},
                        "calories": {"type": "string"},
                        "fat": {"type": "string"},
                        "protein": {"type": "string"},
                        "carbs": {"type": "string"},
                        "source": {
                            "type": "string",
                            "enum": ["usda", "estimated"],
                            "description": (
                                "'usda' if these values are based on a USDA FoodData Central match "
                                "you found via search_usda_food, 'estimated' if you used your own "
                                "general knowledge instead."
                            ),
                        },
                    },
                    "required": ["name", "calories", "fat", "protein", "carbs", "source"],
                },
            },
        },
        "required": ["items"],
    },
}


@lru_cache(maxsize=256)
def _search_usda_food_cached(normalized_query: str) -> str:
    """Cached USDA FoodData Central search — returns pre-serialized JSON so cache entries
    are immutable (no risk of a caller mutating a shared cached list). Ingredient searches
    repeat a lot across combos (egg, milk, salt, ...), so this skips the network round trip
    entirely on a hit. lru_cache doesn't cache raised exceptions, so a failed lookup just
    retries next time rather than being stuck.
    """
    usda_api_key = os.environ.get("USDA_API_KEY")
    resp = httpx.get(
        USDA_SEARCH_URL,
        params={
            "api_key": usda_api_key,
            "query": normalized_query,
            "pageSize": 3,
            "dataType": ["Foundation", "SR Legacy", "Branded"],
        },
        timeout=10.0,
    )
    resp.raise_for_status()
    results = []
    for f in resp.json().get("foods", []):
        nutrients = {n["nutrientName"]: n["value"] for n in f.get("foodNutrients", [])}
        results.append({
            "description": f.get("description"),
            "brand": f.get("brandOwner"),
            "data_type": f.get("dataType"),
            "per_100g": {
                "calories": nutrients.get("Energy"),
                "fat": nutrients.get("Total lipid (fat)"),
                "protein": nutrients.get("Protein"),
                "carbs": nutrients.get("Carbohydrate, by difference"),
            },
        })
    return json.dumps(results)


def _search_usda_food(query: str) -> list[dict]:
    """Query USDA FoodData Central; return a few trimmed candidates for the model to judge.

    Kept deliberately small (pageSize + fields) — the model has to read and reason over
    this for every searched item, and that reasoning pass dominates request latency far
    more than the search calls themselves do.
    """
    normalized = query.strip().lower()
    return json.loads(_search_usda_food_cached(normalized))


@app.post("/nutrition/estimate", response_model=NutritionEstimateResponse)
def estimate_nutrition(payload: NutritionEstimateRequest):
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        raise HTTPException(status_code=500, detail="ANTHROPIC_API_KEY not configured")
    usda_enabled = bool(os.environ.get("USDA_API_KEY"))

    items_text = "\n".join(
        f"- {item.name}, {item.quantity}" for item in payload.items
    )

    usda_instructions = (
        "Search USDA FoodData Central (search_usda_food) for items you're unsure about "
        "before estimating from general knowledge — you can issue several searches in "
        "one turn. Convert per-100g USDA values to the requested quantity yourself.\n\n"
        if usda_enabled else ""
    )

    client = anthropic.Anthropic(api_key=api_key)
    messages = [{
        "role": "user",
        "content": (
            "You are a nutrition expert. For each food item and quantity listed, "
            "provide estimated nutritional values.\n\n"
            f"Items:\n{items_text}\n\n"
            f"{usda_instructions}"
            "When you're ready, call submit_nutrition_estimates with your final answer "
            "for every item, in the same order given. All numeric values should be "
            "strings with no units, estimated from typical nutritional data."
        )
    }]

    tools = [SUBMIT_TOOL] + ([USDA_TOOL] if usda_enabled else [])
    submitted_items = None
    for _ in range(MAX_TOOL_ROUNDS):
        message = client.messages.create(
            model="claude-sonnet-4-6",
            max_tokens=2048,
            tools=tools,
            tool_choice={"type": "any"},  # force a tool call — never free-text prose
            messages=messages,
        )
        messages.append({"role": "assistant", "content": message.content})

        # The model can issue several search_usda_food calls in one turn — run them
        # concurrently instead of one-by-one, since each is an independent HTTP round trip.
        search_blocks = [b for b in message.content if b.type == "tool_use" and b.name == "search_usda_food"]
        search_results: dict[str, list[dict] | Exception] = {}
        if search_blocks:
            with ThreadPoolExecutor(max_workers=len(search_blocks)) as executor:
                futures = {executor.submit(_search_usda_food, b.input["query"]): b.id for b in search_blocks}
                for future, block_id in futures.items():
                    try:
                        search_results[block_id] = future.result()
                    except Exception as e:
                        search_results[block_id] = e

        tool_results = []
        for block in message.content:
            if block.type != "tool_use":
                continue
            if block.name == "submit_nutrition_estimates":
                submitted_items = block.input.get("items", [])
                tool_results.append({"type": "tool_result", "tool_use_id": block.id, "content": "received"})
            elif block.name == "search_usda_food":
                result = search_results[block.id]
                if isinstance(result, Exception):
                    tool_results.append({
                        "type": "tool_result",
                        "tool_use_id": block.id,
                        "content": str(result),
                        "is_error": True,
                    })
                else:
                    tool_results.append({
                        "type": "tool_result",
                        "tool_use_id": block.id,
                        "content": json.dumps(result),
                    })

        if submitted_items is not None:
            break
        messages.append({"role": "user", "content": tool_results})
    else:
        raise HTTPException(status_code=502, detail="AI did not finish after max tool rounds")

    return NutritionEstimateResponse(
        items=[NutritionResult(**item) for item in submitted_items]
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


def _fetch_url_content(url: str) -> tuple[str, bool]:
    """Fetch URL and extract recipe content. Returns (content, is_structured_jsonld)."""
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


@app.post("/combo/generate", response_model=ComboGenerateResponse)
def generate_combo(payload: ComboGenerateRequest):
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        raise HTTPException(status_code=500, detail="ANTHROPIC_API_KEY not configured")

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
        quantity_rule = (
            "- Use the ingredient quantities and yield exactly as given in the recipe source — "
            "do not scale or convert them to a single serving"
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

    client = anthropic.Anthropic(api_key=api_key)
    message = client.messages.create(
        model=model,
        max_tokens=2048,
        system=system_prompt,
        messages=[{"role": "user", "content": message_content}],
    )

    parsed = _parse_ai_json(message)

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
