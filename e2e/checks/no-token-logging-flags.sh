#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if [ "$#" -gt 0 ]; then
  files=("$@")
else
  files=("$ROOT/docker-compose.yml" "$ROOT/e2e/compose.e2e.yml")
fi

hits=""
for f in "${files[@]}"; do
  [ -f "$f" ] || { echo "FAIL: $f not found" >&2; exit 1; }
  found="$(grep -nE '^[[:space:]]*(-[[:space:]]*)?["'"'"']?(Email__LogResetToken|Email__LogConfirmationToken)["'"'"']?[[:space:]]*[:=]' "$f" | sed "s|^|$f:|")"
  [ -n "$found" ] && hits="$hits$found"$'\n'
done

if [ -n "$hits" ]; then
  echo "FAIL: a compose file sets a token logging flag" >&2
  printf '%s' "$hits" >&2
  exit 1
fi
echo "PASS: no compose file sets a token logging flag"
