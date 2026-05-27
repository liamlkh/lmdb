#!/usr/bin/env python3
"""
Import film logs from CSV into lmdb (Supabase).

Creates locations that don't exist yet (matched by name, case-insensitive).

CSV headers (flexible names):
  title / film / movie          — required
  location / venue / cinema     — optional; created if missing
  watched_at / date             — optional (ISO, YYYY-MM-DD, DD/MM/YYYY, …)
  house / screen                — optional
  my_seat / seat                — optional
  rating / score                — optional (0–5 or "4/5")
  note / notes                  — optional
  release_year / year           — optional
  companions / with             — optional, comma-separated names

Setup (once — Homebrew Python needs a venv):
  cd /path/to/lmdb
  python3 -m venv .venv
  .venv/bin/pip install supabase python-dotenv

Add to .env:
  SUPABASE_URL=...
  SUPABASE_PUBLISHABLE_KEY=...
  IMPORT_EMAIL=you@example.com
  IMPORT_PASSWORD=...

Usage:
  python3 scripts/import_logs.py path/to/logs.csv --dry-run
  python3 scripts/import_logs.py path/to/logs.csv
  (uses .venv automatically if present)
"""

from __future__ import annotations

import argparse
import csv
import os
import re
import sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_VENV_PYTHON = ROOT / ".venv" / "bin" / "python"


def _ensure_deps() -> None:
    try:
        import supabase  # noqa: F401
        import dotenv  # noqa: F401
    except ImportError:
        if _VENV_PYTHON.is_file():
            os.execv(str(_VENV_PYTHON), [str(_VENV_PYTHON), *sys.argv])
        print(
            "Dependencies missing. Either:\n"
            "  .venv/bin/python scripts/import_logs.py …\n"
            "or set up the venv:\n"
            "  python3 -m venv .venv\n"
            "  .venv/bin/pip install supabase python-dotenv",
            file=sys.stderr,
        )
        sys.exit(1)


_ensure_deps()
from dotenv import load_dotenv  # noqa: E402
from supabase import create_client  # noqa: E402

TITLE_KEYS = {"title", "film", "movie", "name"}
LOCATION_KEYS = {"location", "location_name", "venue", "cinema", "place"}
DATE_KEYS = {"watched_at", "date", "watched", "seen_at"}
YEAR_KEYS = {"release_year", "year"}
SEAT_KEYS = {"my_seat", "seat", "seats"}
HOUSE_KEYS = {"house", "screen", "auditorium"}
RATING_KEYS = {"rating", "score"}
NOTE_KEYS = {"note", "notes"}
COMPANION_KEYS = {"companions", "companion", "with"}


def normalize_header(header: str) -> str:
    return re.sub(r"\s+", "_", header.strip().lower())


def column_map(headers: list[str]) -> dict[str, int]:
    return {normalize_header(h): i for i, h in enumerate(headers)}


def cell(row: list[str], cmap: dict[str, int], keys: set[str]) -> str:
    for key in keys:
        idx = cmap.get(key)
        if idx is not None and idx < len(row):
            return row[idx].strip()
    return ""


def parse_date(value: str) -> str | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).isoformat()
    except ValueError:
        pass
    for fmt in (
        "%Y-%m-%d",
        "%d/%m/%Y",
        "%d-%m-%Y",
        "%m/%d/%Y",
        "%Y/%m/%d",
        "%d %b %Y",
        "%b %d, %Y",
    ):
        try:
            return datetime.strptime(value, fmt).isoformat()
        except ValueError:
            continue
    return None


def parse_rating(value: str) -> float | None:
    if not value:
        return None
    try:
        return max(0.0, min(5.0, float(value)))
    except ValueError:
        pass
    m = re.match(r"^(\d+(?:\.\d+)?)\s*/\s*5$", value.strip())
    if m:
        return max(0.0, min(5.0, float(m.group(1))))
    return None


def parse_companions(value: str) -> list[str]:
    if not value:
        return []
    return [p.strip() for p in re.split(r"[,;|]", value) if p.strip()]


def load_env() -> None:
    env_path = ROOT / ".env"
    if env_path.exists():
        load_dotenv(env_path)
    else:
        load_dotenv()


def get_client():
    url = os.getenv("SUPABASE_URL")
    key = os.getenv("SUPABASE_ANON_KEY") or os.getenv("SUPABASE_PUBLISHABLE_KEY")
    email = os.getenv("IMPORT_EMAIL")
    password = os.getenv("IMPORT_PASSWORD")

    if not url or not key:
        sys.exit("Missing SUPABASE_URL or SUPABASE_ANON_KEY / SUPABASE_PUBLISHABLE_KEY in .env")

    client = create_client(url, key)

    if email and password:
        client.auth.sign_in_with_password({"email": email, "password": password})
        user = client.auth.get_user().user
        if not user:
            sys.exit("Sign-in failed — check IMPORT_EMAIL / IMPORT_PASSWORD in .env")
        return client, user.id

    sys.exit(
        "Add IMPORT_EMAIL and IMPORT_PASSWORD to .env (your lmdb login), then re-run."
    )


def fetch_locations(client) -> dict[str, str]:
    rows = client.table("locations").select("id,name").execute().data or []
    return {r["name"].strip().lower(): r["id"] for r in rows}


def find_or_create_location(
    client,
    name: str,
    cache: dict[str, str],
    *,
    dry_run: bool,
) -> tuple[str | None, bool]:
    key = name.strip().lower()
    if not key:
        return None, False
    if key in cache:
        return cache[key], False

    if dry_run:
        return None, True

    existing = (
        client.table("locations")
        .select("id,name")
        .ilike("name", name.strip())
        .limit(1)
        .execute()
    )
    if existing.data:
        loc_id = existing.data[0]["id"]
        cache[key] = loc_id
        return loc_id, False

    inserted = (
        client.table("locations")
        .insert({"name": name.strip(), "type": "cinema"})
        .select("id")
        .single()
        .execute()
    )
    loc_id = inserted.data["id"]
    cache[key] = loc_id
    return loc_id, True


def upsert_companion(client, user_id: str, name: str) -> str:
    row = (
        client.table("companions")
        .upsert({"user_id": user_id, "name": name}, on_conflict="user_id,name")
        .select("id")
        .single()
        .execute()
    )
    return row.data["id"]


def main() -> None:
    parser = argparse.ArgumentParser(description="Import lmdb logs from CSV")
    parser.add_argument("csv_path", type=Path, help="Path to CSV file")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Parse and preview only; no database writes",
    )
    args = parser.parse_args()

    if not args.csv_path.is_file():
        sys.exit(f"File not found: {args.csv_path}")

    load_env()
    client, user_id = get_client()
    location_cache = fetch_locations(client)

    with args.csv_path.open(newline="", encoding="utf-8-sig") as f:
        reader = csv.reader(f)
        rows = list(reader)

    if not rows:
        sys.exit("CSV is empty")

    headers = rows[0]
    cmap = column_map(headers)
    if not any(k in cmap for k in TITLE_KEYS):
        sys.exit(f"No title column found. Headers: {headers}")

    data_rows = rows[1:]
    created_logs = 0
    created_locations = 0
    linked_companions = 0
    skipped = 0
    errors: list[str] = []

    print(f"{'DRY RUN — ' if args.dry_run else ''}Importing {len(data_rows)} rows as user {user_id}\n")

    for line_no, raw in enumerate(data_rows, start=2):
        if not any(c.strip() for c in raw):
            continue

        title = cell(raw, cmap, TITLE_KEYS)
        if not title:
            skipped += 1
            continue

        location_name = cell(raw, cmap, LOCATION_KEYS) or None
        location_id = None
        loc_created = False

        if location_name:
            if args.dry_run:
                key = location_name.strip().lower()
                if key not in location_cache:
                    loc_created = True
                    print(f"  [new location] {location_name}")
            else:
                try:
                    location_id, loc_created = find_or_create_location(
                        client, location_name, location_cache
                    )
                    if loc_created:
                        created_locations += 1
                except Exception as e:
                    errors.append(f"Line {line_no} location “{location_name}”: {e}")
                    continue

        log_payload = {
            "user_id": user_id,
            "title": title,
            "location_id": location_id,
        }

        watched = parse_date(cell(raw, cmap, DATE_KEYS))
        if watched:
            log_payload["watched_at"] = watched

        year = cell(raw, cmap, YEAR_KEYS)
        if year.isdigit():
            log_payload["release_year"] = int(year)

        house = cell(raw, cmap, HOUSE_KEYS)
        if house:
            log_payload["house"] = house

        seat = cell(raw, cmap, SEAT_KEYS)
        if seat:
            log_payload["my_seat"] = seat

        rating = parse_rating(cell(raw, cmap, RATING_KEYS))
        if rating is not None:
            log_payload["rating"] = rating

        note = cell(raw, cmap, NOTE_KEYS)
        if note:
            log_payload["note"] = note

        companions = parse_companions(cell(raw, cmap, COMPANION_KEYS))

        if args.dry_run:
            loc = f" @ {location_name}" if location_name else ""
            date = f" ({watched[:10]})" if watched else ""
            print(f"  • {title}{loc}{date}")
            created_logs += 1
            continue

        try:
            inserted = (
                client.table("logs")
                .insert(log_payload)
                .select("id")
                .single()
                .execute()
            )
            log_id = inserted.data["id"]
            created_logs += 1

            if companions:
                links = []
                for name in companions:
                    cid = upsert_companion(client, user_id, name)
                    links.append({"log_id": log_id, "companion_id": cid})
                    linked_companions += 1
                client.table("log_companions").insert(links).execute()
        except Exception as e:
            errors.append(f"Line {line_no} “{title}”: {e}")

    print()
    print(f"Logs:       {created_logs} inserted")
    print(f"Locations:  {created_locations} created")
    print(f"Companions: {linked_companions} links")
    if skipped:
        print(f"Skipped:    {skipped} (empty title)")
    if errors:
        print(f"\nErrors ({len(errors)}):")
        for err in errors:
            print(f"  - {err}")
        sys.exit(1)


if __name__ == "__main__":
    main()
