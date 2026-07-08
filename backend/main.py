import ipaddress
import json
import os
import re
import socket
from contextlib import asynccontextmanager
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


# ── Nutrition estimation ──────────────────────────────────────────────────────

class NutritionInput(BaseModel):
    name: str
    quantity: str

class NutritionEstimateRequest(BaseModel):
    items: list[NutritionInput]

class NutritionResult(NutritionFields):
    name: str
    net_carbs: str = ""

class NutritionEstimateResponse(BaseModel):
    items: list[NutritionResult]


def _compute_net_carbs(carbs: str, fiber: str) -> str:
    """carbs minus fiber, clamped at 0. Computed here rather than asked of the AI."""
    def _to_float(value: str) -> float:
        try:
            return float(value) if value else 0.0
        except ValueError:
            return 0.0

    net = max(_to_float(carbs) - _to_float(fiber), 0.0)
    return str(int(net)) if net == int(net) else str(net)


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
        model="claude-sonnet-4-6",
        max_tokens=2048,
        messages=[{
            "role": "user",
            "content": (
                "You are a nutrition expert. For each food item and quantity listed, "
                "provide estimated nutritional values.\n\n"
                f"Items:\n{items_text}\n\n"
                "Respond with ONLY a JSON array in this exact format, no other text:\n"
                '[{"name":"item name","calories":"123","fat":"10","protein":"20","carbs":"5","fiber":"2"}]\n\n'
                "Rules:\n"
                "- All numeric values as strings with no units\n"
                "- Estimate based on typical nutritional data\n"
                "- Preserve the exact item name from the input\n"
                "- Return items in the same order as the input"
            )
        }]
    )

    parsed = _parse_ai_json(message)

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
    calories: str = ""
    fat: str = ""
    protein: str = ""
    carbs: str = ""
    fiber: str = ""
    serving: str = ""


def _nutriment_value(nutriments: dict, key: str) -> str:
    value = nutriments.get(key)
    if value is None:
        return ""
    if isinstance(value, float) and value == int(value):
        return str(int(value))
    return str(value)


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


class ComboEditRequest(BaseModel):
    combo_items: list[ComboItem]
    instructions: list[str] = []
    edit_instruction: str


class ComboEditResponse(BaseModel):
    combo_items: list[ComboItem]
    instructions: list[str]


@app.post("/combo/edit", response_model=ComboEditResponse)
def edit_combo(payload: ComboEditRequest):
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        raise HTTPException(status_code=500, detail="ANTHROPIC_API_KEY not configured")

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

    client = anthropic.Anthropic(api_key=api_key)
    message = client.messages.create(
        model="claude-sonnet-4-6",
        max_tokens=2048,
        system=system_prompt,
        messages=[{"role": "user", "content": user_text}],
    )

    parsed = _parse_ai_json(message)

    try:
        combo_items = [ComboItem(**item) for item in parsed.get("combo_items", [])]
    except Exception:
        combo_items = []

    return ComboEditResponse(
        combo_items=combo_items,
        instructions=parsed.get("instructions", []),
    )
