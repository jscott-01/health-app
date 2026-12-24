"""AI-backed endpoints (nutrition and one-off meal estimation, combo generation/editing,
video/URL ingestion), all behind the per-client rate limiter that protects
the prepaid API credits."""
import ipaddress
import json
import os
import re
import socket
import time
from collections import defaultdict, deque
from datetime import datetime, timezone
from urllib.parse import parse_qs, urlparse

import anthropic
import httpx
import trafilatura
import yt_dlp
from dotenv import load_dotenv
from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, ValidationError
from sqlmodel import Session, select
from youtube_transcript_api import YouTubeTranscriptApi
from youtube_transcript_api._errors import NoTranscriptFound

from database import get_session
from models import AIUsage, ComboItem, ItemLink, NutritionFields

# Env must be loaded before the module-level limits below read it — this
# module is imported before main.py's own load_dotenv() runs.
load_dotenv()

router = APIRouter()

# Model IDs live here so a model upgrade is a one-line change.
MODEL_FAST = "claude-haiku-4-5-20251001"   # recipe pages that arrive already structured
MODEL_SMART = "claude-sonnet-4-6"          # images, unstructured pages, edits, nutrition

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


# Enough for a large recipe: one with 54 ingredients and 46 steps came to
# roughly 2,000 to 2,600 tokens, so only an unusually long reply is cut off.
MAX_REPLY_TOKENS = 2048
TRUNCATED_DETAIL = (
    "The AI's reply was too long and got cut off. Try a shorter recipe, or "
    "ask for less in one request."
)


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
            max_tokens=MAX_REPLY_TOKENS,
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
    # A reply that hit the cap is JSON cut off mid-way. Say so, instead of
    # letting it fail to parse and read as a garbled response.
    if getattr(message, "stop_reason", None) == "max_tokens":
        raise HTTPException(status_code=502, detail=TRUNCATED_DETAIL)
    return _parse_ai_json(message)


BAD_SHAPE_DETAIL = "AI returned a response in an unexpected format. Try again."


def _expect_object(parsed) -> dict:
    """The recipe prompts ask for a JSON object; anything else (a bare list,
    a string) becomes a friendly 502 instead of an AttributeError → 500."""
    if not isinstance(parsed, dict):
        raise HTTPException(status_code=502, detail=BAD_SHAPE_DETAIL)
    return parsed


def _parse_combo_items(raw) -> list[ComboItem]:
    """Every well-formed ingredient, in order. A malformed entry is skipped
    on its own rather than discarding the whole list."""
    items: list[ComboItem] = []
    for entry in raw if isinstance(raw, list) else []:
        try:
            items.append(ComboItem(**entry))
        except (TypeError, ValidationError):
            continue
    return items


def _parse_edited_combo_items(raw, had_items: bool) -> list[ComboItem]:
    """The ingredient list from an edit reply, or a 502. Stricter than
    `_parse_combo_items`: an edit returns the user's whole existing recipe,
    so skipping a malformed entry would silently delete an ingredient, and
    an empty or missing list would delete them all."""
    if not isinstance(raw, list):
        raise HTTPException(status_code=502, detail=BAD_SHAPE_DETAIL)
    items = _parse_combo_items(raw)
    if len(items) != len(raw) or (had_items and not items):
        raise HTTPException(status_code=502, detail=BAD_SHAPE_DETAIL)
    return items


def _parse_instructions(raw) -> list[str]:
    return [step for step in raw if isinstance(step, str)] if isinstance(raw, list) else []


@router.post(
    "/nutrition/estimate",
    response_model=NutritionEstimateResponse,
    dependencies=[Depends(enforce_ai_rate_limit)],
)
def estimate_nutrition(payload: NutritionEstimateRequest):
    items_text = "\n".join(
        f"- {item.name}, {item.quantity}" for item in payload.items
    )

    parsed = _ask_claude(
        model=MODEL_SMART,
        content=(
            "You are a nutrition expert. For each food item and quantity listed, "
            "provide estimated nutritional values.\n\n"
            f"Items:\n{items_text}\n\n"
            "Respond with ONLY a JSON array in this exact format, no other text:\n"
            '[{"name":"item name","calories":123,"fat":10,"protein":20,"carbs":5,"fiber":2,"sugar":3}]\n\n'
            "Rules:\n"
            "- All nutrition values as JSON numbers with no units or quotes; use null if unknown\n"
            "- Round all values to whole grams, keeping fiber + sugar ≤ carbs\n"
            "- Estimate based on typical nutritional data\n"
            "- Preserve the exact item name from the input\n"
            "- Return items in the same order as the input"
        ),
    )

    # The app matches results to ingredients by position, so one malformed
    # entry can't be skipped here — the whole reply is rejected instead. For
    # the same reason a reply with an entry missing or added is rejected:
    # every value after the gap would land on the wrong ingredient.
    if not isinstance(parsed, list) or len(parsed) != len(payload.items):
        raise HTTPException(status_code=502, detail=BAD_SHAPE_DETAIL)
    results = []
    for item in parsed:
        try:
            result = NutritionResult(**item)
        except (TypeError, ValidationError):
            raise HTTPException(status_code=502, detail=BAD_SHAPE_DETAIL)
        result.net_carbs = _compute_net_carbs(result.carbs, result.fiber)
        results.append(result)

    return NutritionEstimateResponse(items=results)


# ── One-off meal estimation ───────────────────────────────────────────────────

class MealEstimateRequest(BaseModel):
    description: str = ""
    image_base64: str | None = None
    image_media_type: str | None = None


class MealEstimateResponse(NutritionFields):
    name: str = ""


@router.post(
    "/meal/estimate",
    response_model=MealEstimateResponse,
    dependencies=[Depends(enforce_ai_rate_limit)],
)
def estimate_meal(payload: MealEstimateRequest):
    """Names a meal and estimates its nutrition from a description, a photo,
    or both — for one-off calendar entries that never join the food list."""
    description = payload.description.strip()
    if not description and not payload.image_base64:
        raise HTTPException(status_code=400, detail="Describe the meal or add a photo")

    system_prompt = (
        "You are a nutrition expert. The user is logging one meal they ate, given as a text "
        "description, a photo, or both. Identify it and estimate its nutrition.\n\n"
        "Respond with ONLY valid JSON in this exact format, no other text:\n"
        '{"name":"short meal name","calories":123,"fat":10,"protein":20,"carbs":5,"fiber":2,"sugar":3}\n\n'
        "Rules:\n"
        "- name: a short plain name for the meal, at most six words\n"
        "- Give totals for the whole amount described or shown; when no amount is given, "
        "assume one typical serving\n"
        "- If the photo shows a nutrition facts label, use the label's values for one serving "
        "instead of estimating\n"
        "- All nutrition values as JSON numbers with no units or quotes; use null if unknown\n"
        "- Round all values to whole numbers, keeping fiber + sugar ≤ carbs"
    )

    content: list[dict] = []
    if payload.image_base64:
        content.append({
            "type": "image",
            "source": {
                "type": "base64",
                "media_type": payload.image_media_type or "image/jpeg",
                "data": payload.image_base64,
            },
        })
    content.append({"type": "text", "text": description or "Estimate this meal."})

    parsed = _expect_object(_ask_claude(model=MODEL_SMART, content=content, system=system_prompt))
    try:
        result = MealEstimateResponse(
            **{field: parsed.get(field) for field in NutritionFields.model_fields}
        )
    except ValidationError:
        raise HTTPException(status_code=502, detail=BAD_SHAPE_DETAIL)
    name = parsed.get("name")
    result.name = name.strip() if isinstance(name, str) and name.strip() else description[:60]
    return result


# ── Combo generation ──────────────────────────────────────────────────────────

def _validate_url_safety(url: str) -> None:
    """Reject URLs that resolve to private/loopback addresses (SSRF protection).
    Every address the host resolves to is checked, IPv6 included, since the
    HTTP client may connect to any of them."""
    try:
        parsed = urlparse(url)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid URL")
    if parsed.scheme not in ("http", "https"):
        raise HTTPException(status_code=400, detail="URL must use http or https")
    host = parsed.hostname
    if not host:
        raise HTTPException(status_code=400, detail="Invalid URL")
    try:
        infos = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
    except (socket.gaierror, UnicodeError):
        raise HTTPException(status_code=400, detail="Could not resolve host")
    for info in infos:
        # Drop any IPv6 zone suffix ("fe80::1%en0"), and judge an
        # IPv4-mapped address by the IPv4 address inside it.
        addr = ipaddress.ip_address(info[4][0].split("%")[0])
        addr = getattr(addr, "ipv4_mapped", None) or addr
        if (
            addr.is_private or addr.is_loopback or addr.is_link_local
            or addr.is_reserved or addr.is_multicast or addr.is_unspecified
        ):
            raise HTTPException(status_code=400, detail="URL resolves to a restricted address")


MAX_REDIRECTS = 5


def _get_checking_redirects(client: httpx.Client, url: str) -> httpx.Response:
    """GET that follows redirects by hand, so every hop passes
    `_validate_url_safety` before it is requested. Letting httpx follow them
    would check only the first URL, and a public page could then send the
    server to a private address."""
    for _ in range(MAX_REDIRECTS + 1):
        _validate_url_safety(url)
        response = client.get(url, follow_redirects=False)
        if response.next_request is None:
            return response
        url = str(response.next_request.url)
    raise HTTPException(status_code=400, detail="URL redirects too many times")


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
    try:
        with httpx.Client(
            timeout=10.0,
            headers={"User-Agent": "Mozilla/5.0 (compatible; HealthApp/1.0)"},
        ) as client:
            response = _get_checking_redirects(client, url)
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


@router.post(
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

    model = MODEL_SMART if use_sonnet else MODEL_FAST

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

    parsed = _expect_object(
        _ask_claude(model=model, content=message_content, system=system_prompt)
    )
    combo_items = _parse_combo_items(parsed.get("combo_items"))

    links: list[ItemLink] = []
    if source_url:
        links.append(ItemLink(url=source_url, title="Recipe Source"))

    return ComboGenerateResponse(
        title=str(parsed.get("title") or ""),
        combo_items=combo_items,
        instructions=_parse_instructions(parsed.get("instructions")),
        links=links,
    )


class ComboEditRequest(BaseModel):
    combo_items: list[ComboItem]
    instructions: list[str] = []
    edit_instruction: str


class ComboEditResponse(BaseModel):
    combo_items: list[ComboItem]
    instructions: list[str]


@router.post(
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

    parsed = _expect_object(
        _ask_claude(model=MODEL_SMART, content=user_text, system=system_prompt)
    )

    return ComboEditResponse(
        combo_items=_parse_edited_combo_items(
            parsed.get("combo_items"), had_items=bool(payload.combo_items)
        ),
        instructions=_parse_instructions(parsed.get("instructions")),
    )
