#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${TSQR_BASE_URL:?TSQR_BASE_URL is not set}"

failed=0
for check in "$SCRIPT_DIR"/checks/*.sh; do
  name="$(basename "$check" .sh)"
  if bash "$check"; then
    echo "PASS $name"
  else
    echo "FAIL $name"
    failed=1
  fi
done
exit "$failed"
