#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="$ROOT/.env"
SECRETS_XCCONFIG="$ROOT/ios/Flutter/Secrets.xcconfig"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing .env — add GOOGLE_PLACES_API_KEY first." >&2
  exit 1
fi

KEY="$(grep -E '^GOOGLE_PLACES_API_KEY=' "$ENV_FILE" | head -1 | cut -d= -f2- | tr -d '"' | tr -d "'")"
if [[ -z "$KEY" ]]; then
  echo "GOOGLE_PLACES_API_KEY is empty in .env" >&2
  exit 1
fi

cat > "$SECRETS_XCCONFIG" <<EOF
GOOGLE_MAPS_API_KEY=$KEY
EOF

echo "Wrote ios/Flutter/Secrets.xcconfig from .env"
