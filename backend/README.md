# Health API (FastAPI)

REST backend for the HealthApp iOS client: food items and combos, the
meal-plan calendar, and the AI-backed helpers. Backed by SQLite.

## Run

Use Python 3.12, the version the tests run on. The `python3` that comes with
macOS can be too old.

```bash
cd backend
python3.12 -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r requirements.txt
uvicorn main:app --reload --host 127.0.0.1 --port 8000
```

- Interactive docs: http://127.0.0.1:8000/docs
- Status check: http://127.0.0.1:8000/status

`--host 127.0.0.1` keeps the server reachable from this Mac only, which is all
the simulator needs. To use a physical iPhone, start it with `--host 0.0.0.0`
and set `baseURL` in `HealthApp/APIService.swift` to the Mac's LAN address.
Installing on a real device also needs a signing team; `Signing.xcconfig` in the
repo's root explains where to put it.
There are no accounts, so anyone on the same network can then read and change
the data: do that only on a network you trust.

The AI endpoints need `ANTHROPIC_API_KEY` in `backend/.env`, and their usage is
billed to that Anthropic account. `AI_BURST_LIMIT`
(per minute, default 10) and `AI_DAILY_LIMIT` (per UTC day, default 100) cap
usage per client.

## Test

```bash
pip install -r requirements-dev.txt
python -m pytest
```

Tests run against a throwaway SQLite file (see `tests/conftest.py`) and never
touch `health.db`, the network, or the Anthropic API.

## Endpoints

| Method | Path | Purpose |
|--------|------|---------|
| GET    | `/health?source=` | List items and combos in their stored order (oldest first until reordered) |
| PUT    | `/health/order` | Store the list order from `{"ids": [...]}` |
| POST   | `/health` | Create one |
| GET    | `/health/{id}` | Get one |
| PATCH  | `/health/{id}` | Update; an omitted key is left alone, and `null` clears a nutrition value (other fields reject it) |
| DELETE | `/health/{id}` | Archive one; startup removes archived foods that no meal holds |
| GET    | `/calendar?start&end` | Meal-plan slots (foods and one-off entries) and day counts in `[start, end)` (dates `YYYY-MM-DD`) |
| PUT    | `/calendar` | Replace the `[start, end)` range with the payload's slots/day counts |
| POST   | `/nutrition/estimate` | AI nutrition estimate for a list of ingredients |
| POST   | `/meal/estimate` | AI name and nutrition for a one-off meal, from a description and/or photo |
| POST   | `/combo/generate` | AI recipe from a description, URL, video, or photo |
| POST   | `/combo/edit` | AI edit of an existing recipe |

The calendar API is deliberately windowed: the app only ever fetches and saves
the visible week plus a small buffer, never full history, so both tables are
indexed on `date`.

### Example

```bash
curl -X POST http://127.0.0.1:8000/health \
  -H "Content-Type: application/json" \
  -d '{"title": "milk"}'
```

## Files

- `main.py` — app setup, router registration
- `routers/` — `health`, `calendar`, `ai`
- `recipe_sources.py` — reads recipe text from web pages and video captions
- `models.py` — SQLModel tables + request/response schemas
- `database.py` — engine, startup migrations, daily backup, per-request session
- `tests/` — pytest suite

The SQLite file `health.db` is created automatically on first run, and copied
to `backups/` on the first startup of each day (newest 14 kept).
