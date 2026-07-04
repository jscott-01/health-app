"""One-time (or occasional) download of USDA FoodData Central's Foundation dataset —
the generic whole-food data (raw meats, produce, dairy, grains, etc.), as opposed to
Branded Foods (huge, changes monthly) or SR Legacy (excluded on manual review — mostly
not useful for this app's purposes compared to Foundation's more curated data).

Foundation grows slowly via new lab analyses, so this only needs to be re-run
occasionally, not on every deploy.

Usage:
    cd backend && source .venv/bin/activate
    python scripts/download_usda_data.py

Writes backend/data/usda_common_foods.json.
"""

import json
import os
import sys
import time
from pathlib import Path

import httpx
from dotenv import load_dotenv

load_dotenv()

USDA_LIST_URL = "https://api.nal.usda.gov/fdc/v1/foods/list"
OUTPUT_PATH = Path(__file__).parent.parent / "data" / "usda_common_foods.json"
PAGE_SIZE = 200  # USDA's documented upper limit for /foods/list

# Stable USDA nutrient numbers — more robust than matching on name strings, which vary
# (e.g. two separate "Energy" entries exist, in kJ and kcal; 208 is unambiguously kcal).
# calories has two possible codes: SR Legacy-style items use 208 ("Energy", kcal); most
# Foundation items instead report 957 ("Energy (Atwater General Factors)", also kcal) and
# don't have 208 at all — without checking both, ~75% of Foundation items came back with
# no calorie value.
NUTRIENT_NUMBERS = {
    "calories": ("208", "957"),
    "fat": ("204",),
    "protein": ("203",),
    "carbs": ("205",),
    "saturated_fat": ("606",),
    "cholesterol": ("601",),
    "sodium": ("307",),
    "fiber": ("291",),
    "sugar": ("269",),
}


def _fetch_page(api_key: str, data_type: str, page_number: int) -> list[dict]:
    resp = httpx.get(
        USDA_LIST_URL,
        params={
            "api_key": api_key,
            "dataType": data_type,
            "pageSize": PAGE_SIZE,
            "pageNumber": page_number,
        },
        timeout=30.0,
    )
    resp.raise_for_status()
    return resp.json()


def _extract_food(raw: dict) -> dict:
    # A handful of records are missing "amount" on nutrients we don't care about
    # (e.g. Vitamin A) — .get() so those don't take down the whole download.
    nutrients_by_number = {n["number"]: n["amount"] for n in raw.get("foodNutrients", []) if "amount" in n}
    return {
        "fdc_id": raw["fdcId"],
        "description": raw["description"],
        "data_type": raw["dataType"],
        "per_100g": {
            key: next((nutrients_by_number[n] for n in numbers if n in nutrients_by_number), None)
            for key, numbers in NUTRIENT_NUMBERS.items()
        },
    }


def download_dataset(api_key: str, data_type: str) -> list[dict]:
    foods: list[dict] = []
    page_number = 1
    while True:
        page = _fetch_page(api_key, data_type, page_number)
        if not page:
            break
        foods.extend(_extract_food(f) for f in page)
        print(f"  {data_type}: page {page_number} -> {len(page)} items (total {len(foods)})")
        if len(page) < PAGE_SIZE:
            break  # last page
        page_number += 1
        time.sleep(0.2)  # stay well under USDA's rate limit, no need to hammer it
    return foods


def main() -> None:
    api_key = os.environ.get("USDA_API_KEY")
    if not api_key:
        print("USDA_API_KEY not set in backend/.env — aborting.", file=sys.stderr)
        sys.exit(1)

    all_foods: list[dict] = []
    for data_type in ["Foundation"]:
        print(f"Downloading {data_type}...")
        all_foods.extend(download_dataset(api_key, data_type))

    OUTPUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT_PATH.write_text(json.dumps(all_foods, indent=2))
    print(f"\nWrote {len(all_foods)} items to {OUTPUT_PATH}")


if __name__ == "__main__":
    main()
