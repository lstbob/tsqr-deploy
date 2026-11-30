#!/usr/bin/env bash
set -uo pipefail

BASE="${TSQR_BASE_URL:?TSQR_BASE_URL is not set}"
BASE="${BASE%/}"
EMAIL="${TSQR_ADMIN_EMAIL:-admin@townssquare.local}"
PASSWORD="${TSQR_ADMIN_PASSWORD:?TSQR_ADMIN_PASSWORD is not set}"

status="$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/auth/health")"
if [ "$status" != "200" ]; then
  echo "/api/auth/health returned $status" >&2
  exit 1
fi

body="$(python3 -c 'import json,sys; print(json.dumps({"email": sys.argv[1], "password": sys.argv[2]}))' "$EMAIL" "$PASSWORD")"
out="$(mktemp)"
trap 'rm -f "$out"' EXIT
status="$(curl -s -o "$out" -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d "$body" "$BASE/api/auth/login")"
if [ "$status" != "200" ]; then
  echo "admin sign-in returned $status" >&2
  exit 1
fi

python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1])).get("accessToken") else 1)' "$out" \
  || { echo "sign-in response has no accessToken" >&2; exit 1; }
