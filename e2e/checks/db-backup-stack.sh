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

BASE_URL="${TSQR_BASE_URL:-http://localhost:5000}"
DIR=/var/lib/postgresql/data
failures=()
fail() { failures+=("$1"); }
finish() {
  if [ "${#failures[@]}" -gt 0 ]; then
    for f in "${failures[@]}"; do echo "FAIL: $f" >&2; done
    echo "FAIL"
    exit 1
  fi
  echo "PASS"
  exit 0
}

bk() { "${DC[@]}" exec -T backup "$@"; }
sql() {
  local db="$1"; shift
  "${DC[@]}" exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$1" -v ON_ERROR_STOP=1 -Atqc "$2"' sh "$db" "$*"
}

wait_healthy() {
  local svc="$1" limit="$2" cid health i
  for ((i = 0; i < limit; i += 5)); do
    cid="$("${DC[@]}" ps -q "$svc" 2>/dev/null)"
    health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cid" 2>/dev/null)"
    [ "$health" = "healthy" ] && return 0
    sleep 5
  done
  return 1
}

"${DC[@]}" up -d --wait backup >/dev/null 2>&1 || fail "backup did not start with up -d --wait backup"

if [ "${#failures[@]}" -eq 0 ]; then
  uid="$(bk id -u 2>/dev/null | tr -d '\r')"
  if ! [[ "$uid" =~ ^[0-9]+$ ]] || [ "$uid" = "0" ]; then
    fail "backup runs as uid ${uid:-unknown}"
  fi
  wait_healthy backup 180 || fail "backup health does not become healthy after the first backup"

  sql tsqr_communities 'DROP TABLE IF EXISTS backup_probe; CREATE TABLE backup_probe(id int primary key, note text); INSERT INTO backup_probe VALUES (1, $$probe$$)' >/dev/null 2>&1 \
    || fail "probe table could not be created"
  users_before="$(sql tsqr_autheo 'SELECT count(*) FROM users' 2>/dev/null | tr -d '\r')"
  [[ "$users_before" =~ ^[0-9]+$ ]] || fail "cannot count users in tsqr_autheo"

  bk bash /usr/local/bin/db-backup.sh --once >/dev/null 2>&1 || fail "db-backup.sh --once failed in the backup container"

  newest="$(bk bash -c "ls -1d $DIR/[0-9]*T*Z 2>/dev/null | sort | tail -n 1" 2>/dev/null | tr -d '\r')"
  [ -n "$newest" ] || fail "no backup set exists"
  if [ -n "$newest" ]; then
    count="$(bk bash -c "ls -1 '$newest'/*.dump 2>/dev/null | wc -l" 2>/dev/null | tr -d '\r ')"
    [ "$count" = "7" ] || fail "newest set holds $count dump files, expected 7"
    bk bash -c "for f in '$newest'/*.dump; do pg_restore --list \"\$f\" >/dev/null || exit 1; done" >/dev/null 2>&1 \
      || fail "pg_restore --list cannot read every dump"

    sql tsqr_communities 'DROP TABLE backup_probe' >/dev/null 2>&1 || fail "probe table could not be dropped"
    stamp="$(basename "$newest")"
    "${DC[@]}" stop backup >/dev/null 2>&1 || fail "backup did not stop before the restore"
    "${DC[@]}" run --rm --no-deps -T --entrypoint bash backup -c "for f in $DIR/$stamp/*.dump; do db=\$(basename \"\$f\" .dump); pg_restore --clean --if-exists --no-password -d \"\$db\" \"\$f\" || exit 1; done" >/dev/null 2>&1 \
      || fail "the runbook restore commands failed"
    sets_after="$("${DC[@]}" run --rm --no-deps -T --entrypoint bash backup -c "ls -1 $DIR | grep -cE '^[0-9]{8}T[0-9]{6}Z\$'" 2>/dev/null | tr -d '\r ')"
    [[ "$sets_after" =~ ^[0-9]+$ ]] && [ "$sets_after" -ge 1 ] || fail "backup sets are gone after the restore"

    rows="$(sql tsqr_communities 'SELECT count(*) FROM backup_probe' 2>/dev/null | tr -d '\r')"
    [ "$rows" = "1" ] || fail "probe table has '${rows:-no}' rows after the restore, expected 1"
    users_after="$(sql tsqr_autheo 'SELECT count(*) FROM users' 2>/dev/null | tr -d '\r')"
    [ "$users_after" = "$users_before" ] || fail "users in tsqr_autheo are '$users_after' after the restore, expected '$users_before'"

    "${DC[@]}" restart autheo >/dev/null 2>&1 || fail "autheo did not restart"
    wait_healthy autheo 180 || fail "autheo is not healthy after the restore"

    code=000
    for _ in $(seq 1 24); do
      code="$(curl -s -o /dev/null -w '%{http_code}' "$BASE_URL/api/auth/health" 2>/dev/null)"
      [ "$code" = "200" ] && break
      sleep 5
    done
    [ "$code" = "200" ] || fail "gateway /api/auth/health answers $code after the restore, expected 200"

    sql tsqr_communities 'DROP TABLE IF EXISTS backup_probe' >/dev/null 2>&1
    "${DC[@]}" up -d --wait backup >/dev/null 2>&1 || fail "backup did not start again after the restore"
  fi
fi

finish
