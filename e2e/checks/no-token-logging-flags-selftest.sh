#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$SCRIPT_DIR/no-token-logging-flags.sh"
COMPOSE="$ROOT/docker-compose.yml"
E2E_COMPOSE="$ROOT/e2e/compose.e2e.yml"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# REQ-1
grep -hE '^[[:space:]]*Email__LogResetToken' "$COMPOSE" "$E2E_COMPOSE" >/dev/null \
  && fail "The stack does not log the password-reset token"

# REQ-2
grep -hE '^[[:space:]]*Email__LogConfirmationToken' "$COMPOSE" "$E2E_COMPOSE" >/dev/null \
  && fail "The stack does not log the email-confirmation token"

# REQ-3
grep -qE '^[[:space:]]*Email__PasswordResetUrl' "$COMPOSE" \
  || fail "The reset and confirmation links stay configured: Email__PasswordResetUrl missing"
grep -qE '^[[:space:]]*Email__ConfirmationUrl' "$COMPOSE" \
  || fail "The reset and confirmation links stay configured: Email__ConfirmationUrl missing"

# REQ-4: the check fails when a log flag returns
sed 's|^\([[:space:]]*\)Email__PasswordResetUrl:.*|&\n\1Email__LogResetToken: "true"|' "$COMPOSE" > "$tmp/compose.yml"
grep -q 'Email__LogResetToken: "true"' "$tmp/compose.yml" || fail "selftest could not build the copy"
out="$(bash "$CHECK" "$tmp/compose.yml" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "The check fails when a log flag returns: exit code is 0"
case "$out" in *FAIL*) ;; *) fail "The check fails when a log flag returns: no FAIL printed" ;; esac

# REQ-4: comment lines are ignored
printf '# Email__LogResetToken: "true"\n' > "$tmp/comment.yml"
bash "$CHECK" "$tmp/comment.yml" >/dev/null 2>&1 || fail "The check ignores comment lines"

# REQ-4: the check passes on the repository
out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The check passes on the compose files of the repository: exit code $rc"
case "$out" in *PASS*) ;; *) fail "The check passes on the compose files of the repository: no PASS printed" ;; esac

[ "$failed" -eq 0 ] && echo "PASS: no-token-logging-flags check behaves as specified"
exit "$failed"
