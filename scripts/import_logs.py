#!/usr/bin/env python3
"""
Import film logs from CSV into lmdb (Supabase).

Creates locations that don't exist yet (matched by name, case-insensitive).

CSV headers (flexible names):
  title / film / movie          — required
  location / venue / cinema     — optional; created if missing
                                (Place starting with "Flight" → location name
                                 as given, type flight; Remark → note)
                                (Place that is only digits, or a single
                                 personal name → type residential)
  watched_date / date             — required (ISO, YYYY-MM-DD, Jun 16 2021, …)
  time / showtime               — optional (HH:MM; stored separately when set)
  house / screen                — optional
  my_seat / seat                — optional
  rating / score                — optional (0–10 in CSV → stored as 0–5)
  note / notes                  — optional
  release_year / year           — optional
  companions / with / with?     — optional, comma-separated names

TMDB (optional): set TMDB_API_KEY in .env to fill tmdb_id, poster_path,
and release_year from the top search hit (same as the app). Use --no-tmdb to skip.

Setup (once — Homebrew Python needs a venv):
  cd /path/to/lmdb
  python3 -m venv .venv
  .venv/bin/pip install supabase python-dotenv

Add to .env:
  SUPABASE_URL=...
  SUPABASE_PUBLISHABLE_KEY=...
  IMPORT_EMAIL=you@example.com
  IMPORT_PASSWORD=...
  TMDB_API_KEY=...   # optional, for poster/year enrichment

Usage (from repo root — prefer the project venv):
  .venv/bin/python scripts/import_logs.py path/to/logs.csv --dry-run
  .venv/bin/python scripts/import_logs.py path/to/logs.csv --overwrite

  ./scripts/import_logs.sh path/to/logs.csv   # same, via wrapper

  python3 scripts/import_logs.py …            # also OK: re-runs with
                                                # .venv/bin/python if deps
                                                # are missing and .venv exists

Re-runs skip rows that already exist (same title, watch date, and location).
Use --overwrite to update existing rows (e.g. fix watched_date / watched_time).
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_SCRIPTS = Path(__file__).resolve().parent
if str(_SCRIPTS) not in sys.path:
    sys.path.insert(0, str(_SCRIPTS))

from simplified_chinese_chars import contains_simplified_chinese  # noqa: E402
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
TIME_KEYS = {"time", "showtime", "start_time", "watched_time"}
YEAR_KEYS = {"release_year", "year"}
SEAT_KEYS = {"my_seat", "seat", "seats"}
HOUSE_KEYS = {"house", "screen", "auditorium"}
RATING_KEYS = {"rating", "score"}
NOTE_KEYS = {"note", "notes", "remark", "remarks"}
COMPANION_KEYS = {"companions", "companion", "with"}


def normalize_header(header: str) -> str:
    s = re.sub(r"\s+", "_", header.strip().lower())
    return re.sub(r"[^a-z0-9_]+", "", s)


def column_map(headers: list[str]) -> dict[str, int]:
    return {normalize_header(h): i for i, h in enumerate(headers)}


def cell(row: list[str], cmap: dict[str, int], keys: set[str]) -> str:
    for key in keys:
        idx = cmap.get(key)
        if idx is not None and idx < len(row):
            return row[idx].strip()
    return ""


def normalize_date_string(value: str) -> str:
    """Fix common CSV typos: 'Nov 14,2025', 'Feb 12. 2026'."""
    v = value.strip()
    v = re.sub(r"(\d)\.\s+", r"\1, ", v)
    v = re.sub(r",(\S)", r", \1", v)
    return v


def parse_date(value: str) -> str | None:
    if not value:
        return None
    value = normalize_date_string(value)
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
        "%b %d,%Y",
        "%b %d. %Y",
    ):
        try:
            return datetime.strptime(value, fmt).isoformat()
        except ValueError:
            continue
    return None


def parse_time(value: str) -> tuple[int, int] | None:
    if not value:
        return None
    value = value.strip().lstrip("~")
    if not value:
        return None
    for fmt in ("%H:%M", "%H:%M:%S", "%I:%M %p", "%I:%M%p"):
        try:
            t = datetime.strptime(value, fmt)
            return t.hour, t.minute
        except ValueError:
            continue
    m = re.match(r"^(\d{1,2}):(\d{2})$", value)
    if m:
        h, mi = int(m.group(1)), int(m.group(2))
        if 0 <= h <= 23 and 0 <= mi <= 59:
            return h, mi
    # Shorthand without colon: 2030 → 20:30; 130 → 13:00 (not 1:30)
    if value.isdigit() and len(value) == 4:
        h, mi = int(value[:2]), int(value[2:])
        if 0 <= h <= 23 and 0 <= mi <= 59:
            return h, mi
    if value.isdigit() and len(value) == 3:
        h2, m2 = int(value[:2]), int(value[2])
        if 10 <= h2 <= 23 and m2 == 0:
            return h2, 0
        h1, m1 = int(value[0]), int(value[1:])
        if 0 <= h1 <= 9 and 0 <= m1 <= 59:
            return h1, m1
    return None


def parse_watched_fields(date_str: str, time_str: str = "") -> tuple[str | None, str | None]:
    iso = parse_date(date_str)
    if not iso:
        return None, None
    date_part = iso[:10]
    tm = parse_time(time_str)
    time_part = f"{tm[0]:02d}:{tm[1]:02d}:00" if tm else None
    return date_part, time_part


def parse_rating(value: str) -> float | None:
    """CSV ratings are 0–10; lmdb stores 0–5 (halved)."""
    if not value:
        return None
    value = value.strip()
    m = re.match(r"^(\d+(?:\.\d+)?)\s*/\s*10$", value, re.IGNORECASE)
    if m:
        return max(0.0, min(5.0, float(m.group(1)) / 2))
    m = re.match(r"^(\d+(?:\.\d+)?)\s*/\s*5$", value)
    if m:
        return max(0.0, min(5.0, float(m.group(1))))
    try:
        return max(0.0, min(5.0, float(value) / 2))
    except ValueError:
        return None


def is_flight_location(name: str) -> bool:
    return name.strip().lower().startswith("flight")


# Substrings that suggest a commercial venue, not someone's home.
_VENUE_KEYWORDS = (
    "cinema",
    "cineplex",
    "theatre",
    "theater",
    "cine",
    "vip",
    "multiplex",
    "movies",
    "drive-in",
    "drive in",
    "imax",
    "forum",
    "scotiabank",
    "megaplex",
    "stage",
    "landmark",
    "regal",
    "amc",
    "colossus",
    "silvercity",
)


def looks_like_person_name(name: str) -> bool:
    """Single-word alphabetic names, e.g. Veronica, Marga — likely a home."""
    n = name.strip()
    if not n or " " in n:
        return False
    lower = n.lower()
    if any(kw in lower for kw in _VENUE_KEYWORDS):
        return False
    if not re.fullmatch(r"[A-Za-z][A-Za-z'-]{0,29}", n):
        return False
    return len(n) >= 2


def is_residential_location(name: str) -> bool:
    n = name.strip()
    if not n or is_flight_location(n):
        return False
    if re.fullmatch(r"\d+", n):
        return True
    return looks_like_person_name(n)


def infer_location_type(name: str) -> str:
    if is_flight_location(name):
        return "flight"
    if is_residential_location(name):
        return "residential"
    return "cinema"


def location_and_note(place: str, note: str) -> tuple[str | None, str | None]:
    """Return stripped location name and note. Flight rows keep both as-is."""
    place = place.strip()
    note = note.strip()
    return (place or None), (note or None)


def parse_companions(value: str) -> list[str]:
    if not value:
        return []
    return [p.strip() for p in re.split(r"[,;|]", value) if p.strip()]


_tmdb_cache: dict[str, dict | None] = {}


def tmdb_language_for_query(query: str) -> str:
    text = query.strip()
    if not text:
        return "en-US"

    hiragana = katakana = hangul = cjk = cyrillic = 0
    thai = arabic = devanagari = 0
    for ch in text:
        code = ord(ch)
        if 0x3040 <= code <= 0x309F:
            hiragana += 1
        elif 0x30A0 <= code <= 0x30FF:
            katakana += 1
        elif 0xAC00 <= code <= 0xD7AF:
            hangul += 1
        elif 0x4E00 <= code <= 0x9FFF or 0x3400 <= code <= 0x4DBF:
            cjk += 1
        elif 0x0400 <= code <= 0x04FF:
            cyrillic += 1
        elif 0x0E00 <= code <= 0x0E7F:
            thai += 1
        elif 0x0600 <= code <= 0x06FF or 0x0750 <= code <= 0x077F:
            arabic += 1
        elif 0x0900 <= code <= 0x097F:
            devanagari += 1

    if hiragana + katakana > 0:
        return "ja-JP"
    if hangul > 0:
        return "ko-KR"
    if cjk > 0:
        if contains_simplified_chinese(text):
            return "zh-CN"
        return "zh-TW"
    if cyrillic > 0:
        return "ru-RU"
    if thai > 0:
        return "th-TH"
    if arabic > 0:
        return "ar-SA"
    if devanagari > 0:
        return "hi-IN"
    return "en-US"


def tmdb_best_match(title: str, api_key: str) -> dict | None:
    key = title.strip().lower()
    if key in _tmdb_cache:
        return _tmdb_cache[key]

    query = urllib.parse.urlencode(
        {
            "api_key": api_key,
            "query": title,
            "language": tmdb_language_for_query(title),
        }
    )
    url = f"https://api.themoviedb.org/3/search/movie?{query}"
    req = urllib.request.Request(url, headers={"Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            body = json.loads(resp.read().decode())
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError):
        _tmdb_cache[key] = None
        return None

    results = body.get("results") or []
    match = results[0] if results else None
    _tmdb_cache[key] = match
    return match


def apply_tmdb(log_payload: dict, match: dict) -> None:
    log_payload["tmdb_id"] = match["id"]
    if match.get("poster_path"):
        log_payload["poster_path"] = match["poster_path"]
    release_date = match.get("release_date") or ""
    if release_date and "release_year" not in log_payload:
        year = release_date.split("-", 1)[0]
        if year.isdigit():
            log_payload["release_year"] = int(year)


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


def first_row(response, *, what: str = "row") -> dict:
    """First row from a PostgREST response (this supabase-py has no .single())."""
    data = response.data or []
    if not data:
        raise RuntimeError(f"Expected one {what}, got none")
    return data[0]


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
        loc_type = infer_location_type(name)
        if loc_type in ("flight", "residential"):
            client.table("locations").update({"type": loc_type}).eq("id", loc_id).execute()
        return loc_id, False

    loc_type = infer_location_type(name)
    inserted = (
        client.table("locations")
        .insert({"name": name.strip(), "type": loc_type})
        .select("id")
        .execute()
    )
    loc_id = first_row(inserted, what="location")["id"]
    cache[key] = loc_id
    return loc_id, True


def day_from_watched_date(watched_date: str | None) -> str | None:
    if not watched_date:
        return None
    return watched_date[:10]


def day_from_date_cell(date_str: str) -> str | None:
    iso = parse_date(date_str)
    return iso[:10] if iso else None


def log_dedup_key(
    title: str,
    day: str | None,
    location_id: str | None,
) -> tuple[str, str | None, str | None]:
    return (title.strip().lower(), day, location_id)


def fetch_existing_logs(
    client, user_id: str
) -> dict[tuple[str, str | None, str | None], str]:
    rows = (
        client.table("logs")
        .select("id,title,watched_date,location_id")
        .eq("user_id", user_id)
        .execute()
        .data
        or []
    )
    out: dict[tuple[str, str | None, str | None], str] = {}
    for r in rows:
        out[
            log_dedup_key(
                r["title"],
                day_from_watched_date(r.get("watched_date")),
                r.get("location_id"),
            )
        ] = r["id"]
    return out


def _logs_on_day(
    client,
    user_id: str,
    title: str,
    day: str,
    location_id: str | None,
    *,
    match_location: bool,
) -> list[dict]:
    q = (
        client.table("logs")
        .select("id")
        .eq("user_id", user_id)
        .ilike("title", title.strip())
        .eq("watched_date", day)
    )
    if match_location:
        if location_id:
            q = q.eq("location_id", location_id)
        else:
            q = q.is_("location_id", "null")
    return q.limit(2).execute().data or []


def find_existing_log_id(
    client,
    user_id: str,
    title: str,
    day: str | None,
    location_id: str | None,
    cache: dict[tuple[str, str | None, str | None], str],
) -> str | None:
    key = log_dedup_key(title, day, location_id)
    if key in cache:
        return cache[key]
    if not day:
        return None

    rows = _logs_on_day(
        client, user_id, title, day, location_id, match_location=True
    )
    if len(rows) != 1:
        rows = _logs_on_day(
            client, user_id, title, day, location_id, match_location=False
        )
    if len(rows) == 1:
        cache[key] = rows[0]["id"]
        return rows[0]["id"]
    return None


def upsert_companion(client, user_id: str, name: str) -> str:
    row = (
        client.table("companions")
        .upsert({"user_id": user_id, "name": name}, on_conflict="user_id,name")
        .select("id")
        .execute()
    )
    return first_row(row, what="companion")["id"]


def main() -> None:
    parser = argparse.ArgumentParser(description="Import lmdb logs from CSV")
    parser.add_argument("csv_path", type=Path, help="Path to CSV file")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Parse and preview only; no database writes",
    )
    parser.add_argument(
        "--no-tmdb",
        action="store_true",
        help="Do not call TMDB (skip poster/year enrichment)",
    )
    parser.add_argument(
        "--overwrite",
        "--update",
        action="store_true",
        help="Update existing rows (ratings, times, etc.) instead of skipping",
    )
    args = parser.parse_args()

    if not args.csv_path.is_file():
        sys.exit(f"File not found: {args.csv_path}")

    load_env()
    tmdb_key = None if args.no_tmdb else os.getenv("TMDB_API_KEY")
    if tmdb_key and not tmdb_key.strip():
        tmdb_key = None
    client, user_id = get_client()
    location_cache = fetch_locations(client)
    existing_logs = fetch_existing_logs(client, user_id)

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
    tmdb_matched = 0
    skipped = 0
    skipped_existing = 0
    updated_logs = 0
    skipped_no_tmdb = 0
    errors: list[str] = []
    warnings: list[str] = []

    mode = "DRY RUN — " if args.dry_run else ""
    tmdb_note = (
        "TMDB enrichment on"
        if tmdb_key
        else "TMDB off" + (" (--no-tmdb)" if args.no_tmdb else "; set TMDB_API_KEY in .env")
    )
    print(f"{mode}Importing {len(data_rows)} rows as user {user_id} ({tmdb_note})")
    if not args.overwrite and not args.dry_run:
        print("→ Pass --overwrite to update ratings, times, and other fields on existing logs.\n")
    else:
        print()

    for line_no, raw in enumerate(data_rows, start=2):
        if not any(c.strip() for c in raw):
            continue

        title = cell(raw, cmap, TITLE_KEYS)
        if not title:
            skipped += 1
            continue

        location_name, note = location_and_note(
            cell(raw, cmap, LOCATION_KEYS),
            cell(raw, cmap, NOTE_KEYS),
        )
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
                        client, location_name, location_cache, dry_run=False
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

        watched_date, watched_time = parse_watched_fields(
            cell(raw, cmap, DATE_KEYS),
            cell(raw, cmap, TIME_KEYS),
        )
        if watched_date:
            log_payload["watched_date"] = watched_date
            if watched_time:
                log_payload["watched_time"] = watched_time

        year = cell(raw, cmap, YEAR_KEYS)
        if year.isdigit():
            log_payload["release_year"] = int(year)

        house = cell(raw, cmap, HOUSE_KEYS)
        if house:
            log_payload["house"] = house

        seat = cell(raw, cmap, SEAT_KEYS)
        if seat:
            log_payload["my_seat"] = seat

        rating_raw = cell(raw, cmap, RATING_KEYS)
        rating = parse_rating(rating_raw)
        if rating is not None:
            log_payload["rating"] = rating

        if note:
            log_payload["note"] = note

        companions = parse_companions(cell(raw, cmap, COMPANION_KEYS))

        if not watched_date:
            date_raw = cell(raw, cmap, DATE_KEYS)
            if date_raw:
                errors.append(
                    f"Line {line_no} “{title}”: could not parse date “{date_raw}”"
                )
            else:
                errors.append(f"Line {line_no} “{title}”: missing date")
            continue

        date_str = cell(raw, cmap, DATE_KEYS)
        day_key = day_from_date_cell(date_str) or day_from_watched_date(watched_date)
        dedup_key = log_dedup_key(title, day_key, location_id)
        existing_id = existing_logs.get(dedup_key)
        if args.overwrite and not args.dry_run and existing_id is None:
            existing_id = find_existing_log_id(
                client, user_id, title, day_key, location_id, existing_logs
            )
        if existing_id is not None:
            if args.overwrite and not args.dry_run:
                tmdb_match = None
                if tmdb_key:
                    tmdb_match = tmdb_best_match(title, tmdb_key)
                    if tmdb_match:
                        tmdb_matched += 1
                    time.sleep(0.05)
                update_payload: dict = {"watched_date": watched_date}
                if watched_time:
                    update_payload["watched_time"] = watched_time
                else:
                    update_payload["watched_time"] = None
                for field in (
                    "title",
                    "location_id",
                    "house",
                    "my_seat",
                    "note",
                    "release_year",
                ):
                    if field in log_payload:
                        update_payload[field] = log_payload[field]
                if "rating" in log_payload:
                    update_payload["rating"] = log_payload["rating"]
                elif rating_raw.strip():
                    warnings.append(
                        f"Line {line_no} “{title}”: could not parse rating “{rating_raw}”"
                    )
                if tmdb_match:
                    apply_tmdb(update_payload, tmdb_match)
                try:
                    client.table("logs").update(update_payload).eq(
                        "id", existing_id
                    ).execute()
                    updated_logs += 1
                except Exception as e:
                    errors.append(f"Line {line_no} “{title}” (update): {e}")
                continue
            skipped_existing += 1
            if args.dry_run:
                loc = f" @ {location_name}" if location_name else ""
                when = f" ({watched[11:16]})" if watched and len(watched) > 16 else ""
                date = f" ({watched[:10]}{when})" if watched else ""
                rt = f" ★{rating}" if rating is not None else ""
                tag = " [overwrite]" if args.overwrite else " [exists]"
                print(f"  ⊘ {title}{loc}{date}{rt}{tag}")
            continue

        tmdb_match = None
        if tmdb_key:
            tmdb_match = tmdb_best_match(title, tmdb_key)
            if tmdb_match:
                tmdb_matched += 1
            time.sleep(0.05)

        if args.dry_run:
            loc = f" @ {location_name}" if location_name else ""
            when = f" {watched[11:16]}" if watched and len(watched) > 16 else ""
            date = f" ({watched[:10]}{when})" if watched else ""
            with_ = f" w/ {', '.join(companions)}" if companions else ""
            tmdb = ""
            if tmdb_key:
                if tmdb_match:
                    yr = (tmdb_match.get("release_date") or "")[:4]
                    tmdb = f" [tmdb:{tmdb_match['id']}"
                    if yr:
                        tmdb += f" {yr}"
                    tmdb += "]"
                else:
                    tmdb = " [tmdb:—]"
            print(f"  • {title}{loc}{date}{with_}{tmdb}")
            created_logs += 1
            continue

        if tmdb_match:
            apply_tmdb(log_payload, tmdb_match)
        if "tmdb_id" not in log_payload:
            warnings.append(
                f"Line {line_no} “{title}”: no TMDB match — skipped insert "
                "(add the film manually in the app if needed)"
            )
            skipped_no_tmdb += 1
            continue

        try:
            inserted = (
                client.table("logs")
                .insert(log_payload)
                .select("id")
                .execute()
            )
            log_id = first_row(inserted, what="log")["id"]
            created_logs += 1
            existing_logs[dedup_key] = log_id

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
    if updated_logs:
        print(f"Updated:    {updated_logs} existing")
    print(f"Locations:  {created_locations} created")
    print(f"Companions: {linked_companions} links")
    if tmdb_key:
        print(f"TMDB:       {tmdb_matched} matched")
    if skipped:
        print(f"Skipped:    {skipped} (empty title)")
    if skipped_existing:
        print(f"Existing:   {skipped_existing} already logged (skipped)")
    if skipped_no_tmdb:
        print(f"No TMDB:    {skipped_no_tmdb} skipped (no match for insert)")
    if warnings:
        print(f"\nWarnings ({len(warnings)}):")
        for w in warnings:
            print(f"  - {w}")
    if errors:
        print(f"\nErrors ({len(errors)}):")
        for err in errors:
            print(f"  - {err}")
        sys.exit(1)


if __name__ == "__main__":
    main()
