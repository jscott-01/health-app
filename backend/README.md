# Health API (FastAPI)

REST backend for the HealthApp iOS client: food items and combos, the
meal-plan calendar, habits, and the AI-backed helpers. Backed by SQLite.

## Run

```bash
cd health-app/backend
python -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r requirements.txt
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

- Interactive docs: http://127.0.0.1:8000/docs
- Status check: http://127.0.0.1:8000/status

`--host 0.0.0.0` is important if you want to hit the API from a physical iPhone
(the simulator can use `127.0.0.1` directly).

The AI endpoints need `ANTHROPIC_API_KEY` in `backend/.env`. `AI_BURST_LIMIT`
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
| GET    | `/health?source=` | List items and combos, oldest first |
| POST   | `/health` | Create one |
| GET    | `/health/{id}` | Get one |
| PATCH  | `/health/{id}` | Update; an explicit `null` clears a value, an omitted key leaves it |
| DELETE | `/health/{id}` | Delete one |
| GET    | `/calendar?start&end` | Meal-plan slots/day counts in `[start, end)` (dates `YYYY-MM-DD`) |
| PUT    | `/calendar` | Replace the `[start, end)` range with the payload's slots/day counts |
| GET    | `/habits/structure` | Habit categories, in display order |
| PUT    | `/habits/structure` | Replace all categories |
| GET    | `/habits/days?start&end` | Checks and notes in `[start, end)` |
| PUT    | `/habits/days` | Replace the `[start, end)` range of checks and notes |
| GET    | `/habits/category-stats?name&subcategory=` | Stored check/note counts for a category |
| POST   | `/nutrition/estimate` | AI nutrition estimate for a list of ingredients |
| POST   | `/combo/generate` | AI recipe from a description, URL, video or photo |
| POST   | `/combo/edit` | AI edit of an existing recipe |
| GET    | `/barcode/{code}` | Open Food Facts lookup |

The calendar and habits APIs are deliberately windowed: the app only ever
fetches and saves the visible week plus a small buffer, never full history, so
those tables are indexed on `date`.

### Example

```bash
curl -X POST http://127.0.0.1:8000/health \
  -H "Content-Type: application/json" \
  -d '{"title": "milk"}'
```

## Files

- `main.py` — app setup, CORS, router registration
- `routers/` — `health`, `calendar`, `habits`, `ai`
- `models.py` — SQLModel tables + request/response schemas
- `database.py` — engine, startup migrations, daily backup, per-request session
- `seed_library.py`, `data/`, `scripts/` — library recipe and USDA food data
- `tests/` — pytest suite

The SQLite file `health.db` is created automatically on first run, and copied
to `backups/` on the first startup of each day (newest 14 kept).
