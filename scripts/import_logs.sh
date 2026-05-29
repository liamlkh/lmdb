#!/bin/bash
# Run CSV import using the project venv (avoids system Python missing deps).
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ ! -x .venv/bin/python ]]; then
  echo "Missing .venv — run:" >&2
  echo "  python3 -m venv .venv && .venv/bin/pip install supabase python-dotenv" >&2
  exit 1
fi

exec .venv/bin/python scripts/import_logs.py "$@"
