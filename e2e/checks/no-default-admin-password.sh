#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA="$(cd "$SCRIPT_DIR/../../infra" && pwd)"

hits="$(grep -rnF 'ChangeMe!123' "$INFRA"; grep -rnE '[0-9]+\.[A-Za-z0-9+/]{22}==\.[A-Za-z0-9+/]{43}=' "$INFRA")"
if [ -n "$hits" ]; then
  echo "FAIL: infra/ holds a default admin password or a stored password hash" >&2
  echo "$hits" >&2
  exit 1
fi
echo "PASS: infra/ holds no default admin password"
