"""Reads recipe text from a link: web pages, and the captions or transcripts of
YouTube, TikTok, and Instagram videos. Nothing here calls the AI; problems are
raised as HTTPExceptions whose detail the app shows to the user."""
import ipaddress
import json
import re
import socket
from urllib.parse import parse_qs, urlparse

import httpx
import trafilatura
import yt_dlp
from fastapi import HTTPException
from youtube_transcript_api import YouTubeTranscriptApi
from youtube_transcript_api._errors import NoTranscriptFound


# ── Fetching pages safely ─────────────────────────────────────────────────────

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
            graph = item.get("@graph")
            for node in graph if isinstance(graph, list) else []:
                if not isinstance(node, dict):
                    continue
                node_type = node.get("@type", "")
                node_types = node_type if isinstance(node_type, list) else [node_type]
                if "Recipe" in node_types:
                    return node
    return None


# The parts of a schema.org Recipe the AI needs. Pages also embed reviews,
# images, and author details here, which can run to hundreds of thousands of
# characters, all billed as input. "ingredients" is recipeIngredient's old name.
RECIPE_FIELDS = (
    "name", "description", "recipeYield", "recipeIngredient", "ingredients", "recipeInstructions",
)
# Several times a very large recipe; only a malformed page should reach it.
MAX_STRUCTURED_CHARS = 30_000


def _instruction_text(node):
    """Recipe steps without the images, videos, and links attached to each.
    Steps can be plain text, HowToStep objects, or sections holding steps."""
    if isinstance(node, list):
        return [step for step in map(_instruction_text, node) if step]
    if not isinstance(node, dict):
        return node
    if steps := _instruction_text(node.get("itemListElement")):
        section = {"steps": steps}
        return {"section": node["name"], **section} if node.get("name") else section
    return node.get("text") or node.get("name")


def _structured_recipe_text(recipe: dict) -> str | None:
    """The recipe as compact JSON, or None if it has no ingredients or steps
    to work from (the page's own text is then the better source)."""
    kept = {field: recipe[field] for field in RECIPE_FIELDS if recipe.get(field)}
    if "recipeInstructions" in kept:
        kept["recipeInstructions"] = _instruction_text(kept["recipeInstructions"])
    if not any(kept.get(f) for f in ("recipeIngredient", "ingredients", "recipeInstructions")):
        return None
    # Not ASCII-escaped: "½" would otherwise be sent as "\u00bd".
    return json.dumps(kept, ensure_ascii=False)[:MAX_STRUCTURED_CHARS]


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
        # Inside the try: YouTube can list a transcript, then refuse to serve it.
        snippets = transcript.fetch()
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
    text = " ".join(snippet.text for snippet in snippets).strip()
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


def normalize_url(url: str) -> str:
    """A link as someone typed it, made complete: "recipes.com/soup" gets
    https://. Raises a 400 for one that can't be parsed."""
    url = url.strip()
    if "://" not in url:
        url = "https://" + url.removeprefix("//")
    try:
        # Both parsers are used on links later, and each rejects different ones.
        httpx.URL(url)
        urlparse(url)
    except (httpx.InvalidURL, ValueError):
        raise HTTPException(
            status_code=400, detail="That link doesn't look right. Check it and try again."
        )
    return url


def fetch_url_content(url: str) -> tuple[str, bool]:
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
    if recipe_data and (recipe_text := _structured_recipe_text(recipe_data)):
        return recipe_text, True

    content = trafilatura.extract(html, include_links=False, include_tables=False)
    if not content or not content.strip():
        raise HTTPException(
            status_code=400,
            detail="Could not extract recipe content from URL. Try pasting the recipe text into the description field instead.",
        )
    return content[:8000], False
