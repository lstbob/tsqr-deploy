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
svc_block() { awk -v s="$1" '/^  [A-Za-z0-9_-]+:[[:space:]]*$/ { in_s = ($1 == s":") } in_s' "$COMPOSE"; }
svc_block autheo | grep -qE '^[[:space:]]*Email__PasswordResetUrl' \
  || fail "The reset and confirmation links stay configured: autheo lacks Email__PasswordResetUrl"
svc_block identity | grep -qE '^[[:space:]]*Email__ConfirmationUrl' \
  || fail "The reset and confirmation links stay configured: identity lacks Email__ConfirmationUrl"

# REQ-4: the check fails when a log flag returns
sed 's|^\([[:space:]]*\)Email__PasswordResetUrl:.*|&\n\1Email__LogResetToken: "true"|' "$COMPOSE" > "$tmp/compose.yml"
grep -q 'Email__LogResetToken: "true"' "$tmp/compose.yml" || fail "selftest could not build the copy"
out="$(bash "$CHECK" "$tmp/compose.yml" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "The check fails when a log flag returns: exit code is 0"
case "$out" in *FAIL*) ;; *) fail "The check fails when a log flag returns: no FAIL printed" ;; esac

# REQ-4: list syntax is found
printf 'services:\n  a:\n    environment:\n      - Email__LogResetToken=true\n' > "$tmp/list.yml"
bash "$CHECK" "$tmp/list.yml" >/dev/null 2>&1 && fail "The check fails on the list form"
printf 'services:\n  a:\n    environment:\n      - "Email__LogConfirmationToken=true"\n' > "$tmp/list2.yml"
bash "$CHECK" "$tmp/list2.yml" >/dev/null 2>&1 && fail "The check fails on the quoted list form"

# REQ-4: a missing file fails
bash "$CHECK" "$tmp/missing.yml" >/dev/null 2>&1 && fail "The check fails when a compose file is missing"

# REQ-4: comment lines are ignored
printf '# Email__LogResetToken: "true"\n' > "$tmp/comment.yml"
bash "$CHECK" "$tmp/comment.yml" >/dev/null 2>&1 || fail "The check ignores comment lines"

# REQ-4: the check passes on the repository
out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The check passes on the compose files of the repository: exit code $rc"
case "$out" in *PASS*) ;; *) fail "The check passes on the compose files of the repository: no PASS printed" ;; esac

[ "$failed" -eq 0 ] && echo "PASS: no-token-logging-flags check behaves as specified"
exit "$failed"
