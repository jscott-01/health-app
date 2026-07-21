# Healths API (FastAPI)

A minimal REST backend with full CRUD over a `healths` table, backed by SQLite.

## Run

```bash
cd health-app/backend
python -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r requirements.txt
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

- Interactive docs: http://127.0.0.1:8000/docs
- Health check: http://127.0.0.1:8000/health

`--host 0.0.0.0` is important if you want to hit the API from a physical iPhone
(the simulator can use `127.0.0.1` directly).

## Endpoints

| Method | Path           | Purpose                |
|--------|----------------|------------------------|
| GET    | `/healths`       | List all healths         |
| POST   | `/healths`       | Create a health          |
| GET    | `/healths/{id}`  | Get one health           |
| PATCH  | `/healths/{id}`  | Update title / is_done |
| DELETE | `/healths/{id}`  | Delete a health          |
| GET    | `/calendar?start&end` | Meal-plan slots/day counts in `[start, end)` (dates `YYYY-MM-DD`) |
| PUT    | `/calendar`      | Replace the `[start, end)` range with the payload's slots/day counts |

The calendar API is deliberately windowed: the app only ever fetches and saves
the visible week plus a small buffer, never full history, so both tables are
indexed on `date`.

### Example

```bash
curl -X POST http://127.0.0.1:8000/healths \
  -H "Content-Type: application/json" \
  -d '{"title": "milk"}'
```

## Files

- `main.py` — app, routes, CORS
- `models.py` — SQLModel table + request/response schemas
- `database.py` — engine + per-request session

The SQLite file `healths.db` is created automatically on first run.
