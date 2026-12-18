#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if ! command -v docker >/dev/null 2>&1; then
  echo "FAIL: docker is not available" >&2
  exit 1
fi

if [ -n "${BISHOP_COMPOSE_PROJECT:-}" ]; then
  DC=(docker compose -p "$BISHOP_COMPOSE_PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/e2e/compose.e2e.yml")
  [ -n "${BISHOP_DEPLOY_ENV:-}" ] && DC+=(--env-file "$BISHOP_DEPLOY_ENV")
else
  DC=(docker compose -f "$ROOT/docker-compose.yml")
fi

ENV_FILE="${BISHOP_DEPLOY_ENV:-$ROOT/.env}"
[ -f "$ENV_FILE" ] || ENV_FILE="$ROOT/.env.example"

failures=()
fail() { failures+=("$1"); }

SCRIPT=35-autheo-login-attempts.sql
PROBE_KEY="login-attempts-probe@example.invalid"

S_SECOND="A second run changes nothing"
S_ROLE="The autheo service role can use the table"
S_CHECK="The table rejects a negative failure count"

conn_field() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p" | head -n1; }
raw="$(sed -n "s/^AUTHEO_CONNECTION=//p" "$ENV_FILE" | head -n1)"
ROLE="$(conn_field "$raw" Username)"
DB="$(conn_field "$raw" Database)"
PWVAR="$(conn_field "$raw" Password | sed -n 's/^\${\([A-Za-z0-9_]*\).*/\1/p')"
[ -n "$ROLE" ] || fail "AUTHEO_CONNECTION has no Username"
[ -n "$DB" ] || fail "AUTHEO_CONNECTION has no Database"
PW=""
if [ -n "$PWVAR" ]; then
  PW="$("${DC[@]}" exec -T postgres printenv "$PWVAR" 2>/dev/null | tr -d '\r')"
fi
[ -n "$PW" ] || fail "postgres container has no value for the autheo service password"

admin_sql() {
  "${DC[@]}" exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1" -Atq' sh "$DB"
}

role_sql() {
  "${DC[@]}" exec -T -e PGPASSWORD="$PW" postgres psql -v ON_ERROR_STOP=1 -h postgres -U "$ROLE" -d "$DB" -Atq
}

run_script() {
  "${DC[@]}" exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -q -f "/docker-entrypoint-initdb.d/$1"' sh "$SCRIPT" 2>&1
}

cleanup_probe() {
  admin_sql >/dev/null 2>&1 <<SQL
delete from login_attempts where email_key = '$PROBE_KEY';
SQL
}

trap 'cleanup_probe || true' EXIT

if [ -n "$PW" ]; then
  cleanup_probe || true

  before="$(admin_sql <<SQL
select count(*) from login_attempts;
SQL
)"
  out="$(run_script)"; rc=$?
  [ $rc -eq 0 ] || fail "$S_SECOND: run exited with $rc: $out"
  after="$(admin_sql <<SQL
select count(*) from login_attempts;
SQL
)"
  [ "$before" = "$after" ] || fail "$S_SECOND: row count changed from $before to $after"
  exists="$(admin_sql <<SQL
select to_regclass('login_attempts') is not null;
SQL
)"
  [ "$exists" = "t" ] || fail "$S_SECOND: login_attempts does not exist: $exists"

  out="$(role_sql 2>&1 <<SQL
begin;
insert into login_attempts (email_key, failures, window_start, locked_until)
values ('$PROBE_KEY', 1, now(), NULL);
select email_key, failures, window_start, locked_until from login_attempts where email_key = '$PROBE_KEY';
update login_attempts set failures = 2, locked_until = now() where email_key = '$PROBE_KEY';
delete from login_attempts where email_key = '$PROBE_KEY';
rollback;
SQL
)"; rc=$?
  [ $rc -eq 0 ] || fail "$S_ROLE: $ROLE cannot read, insert, update or delete login_attempts: $out"

  out="$(admin_sql 2>&1 <<SQL
begin;
insert into login_attempts (email_key, failures, window_start, locked_until)
values ('$PROBE_KEY', -1, now(), NULL);
rollback;
SQL
)"; rc=$?
  [ $rc -ne 0 ] && [[ "$out" == *ck_login_attempts_failures* ]] \
    || fail "$S_CHECK: a row with failures -1 was not rejected by ck_login_attempts_failures: $out"
fi

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: autheo login attempts database checks (3 scenarios with the stack)"
