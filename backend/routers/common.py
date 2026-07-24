"""Validation shared by the date-windowed routers (calendar, habits)."""
import re

from fastapi import HTTPException

DATE_PATTERN = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def validate_date_range(start: str, end: str) -> None:
    if not (DATE_PATTERN.match(start) and DATE_PATTERN.match(end)):
        raise HTTPException(status_code=400, detail="Dates must be YYYY-MM-DD")
    if start >= end:
        raise HTTPException(status_code=400, detail="start must be before end")
