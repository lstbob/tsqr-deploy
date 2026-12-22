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

failures=()
fail() { failures+=("$1"); }

DBS=(tsqr_tool_library tsqr_autheo tsqr_support tsqr_identity tsqr_soup_kitchen tsqr_communities tsqr_learning)
BASELINE=/docker-entrypoint-initdb.d/99-schema-baseline.sh
FIRST=0001_comment_schema_versions.sql

S_START="The stack start applies and journals every new script"
S_SECOND="A second run applies nothing"
S_NEW="An existing volume gets only the new script"
S_LISTED="A baseline name is never executed"
S_FAIL="A failing script is rolled back and stops the run"
S_NOTABLE="A database without the version table is rejected before any write"
S_NODB="A folder for a missing database is rejected before any write"
S_NAME="A script with an invalid name is rejected before any write"
S_WAIT="The runner waits for Postgres to accept connections"
S_TWICE="The CI procedure passes on the repository migrations"
S_IDEM="CI fails when a script is not idempotent"
S_RESTORE="A failed CI procedure keeps the journal rows"
S_TIMEOUT="A script that runs longer than the limit is stopped"
S_ROLE="The service role still cannot touch the version table"

WORK="$(mktemp -d)"
chmod 755 "$WORK"

psql_db() {
  local db="$1"; shift
  "${DC[@]}" exec -T postgres sh -c 'db="$1"; shift; psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$db" -Atq "$@"' sh "$db" "$@"
}

wait_postgres() {
  local i
  for i in $(seq 1 60); do
    "${DC[@]}" exec -T postgres sh -c 'pg_isready -q -h 127.0.0.1 -U "$POSTGRES_USER"' >/dev/null 2>&1 && return 0
    sleep 2
  done
  return 1
}

OUT=""
RC=0
run_migrate() {
  if [ -n "${1:-}" ]; then
    OUT="$("${DC[@]}" run --rm -T --no-deps -v "$1:/probe:ro" -e MIGRATIONS_DIR=/probe migrate 2>&1)"; RC=$?
  else
    OUT="$("${DC[@]}" run --rm -T --no-deps migrate 2>&1)"; RC=$?
  fi
}

mk_probe() {
  local dir="$WORK/$1"
  rm -rf "$dir"
  mkdir -p "$dir/tsqr_support" "$dir/tsqr_autheo"
  cp "$ROOT/migrations/tsqr_support/"* "$dir/tsqr_support/"
  cp "$ROOT/migrations/tsqr_autheo/"* "$dir/tsqr_autheo/"
  echo "$dir"
}

seal() { chmod -R a+rX "$1"; }

journal() { psql_db "$1" -c 'select scriptname from "_SchemaVersions" order by scriptname' 2>&1 | LC_ALL=C sort; }

has_row() { [ "$(psql_db "$1" -c "select count(*) from \"_SchemaVersions\" where scriptname = '$2'" 2>&1)" = "1" ]; }

dump_all() {
  local db
  for db in "${DBS[@]}"; do
    echo "== $db"
    psql_db "$db" -c 'select schemaversionsid, scriptname, applied from "_SchemaVersions" order by schemaversionsid' 2>&1
  done
}

cleanup() {
  psql_db tsqr_autheo -c "delete from \"_SchemaVersions\" where scriptname ~ '^(8|9)[0-9]{3}_probe'" >/dev/null 2>&1
  psql_db tsqr_support -c "drop table if exists migrate_probe, migrate_probe_create; delete from \"_SchemaVersions\" where scriptname ~ '^(8|9)[0-9]{3}_probe' or scriptname = '0002_probe_listed.sql'" >/dev/null 2>&1
  "${DC[@]}" start postgres >/dev/null 2>&1
  wait_postgres
  "${DC[@]}" exec -T postgres bash "$BASELINE" >/dev/null 2>&1
  "${DC[@]}" run --rm -T --no-deps migrate >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

for db in "${DBS[@]}"; do
  want="$( { tr -d '\r' < "$ROOT/migrations/$db/baseline.txt"; ls "$ROOT/migrations/$db" | grep -E '^[0-9]{4}_.+\.sql$'; } | sed '/^$/d' | LC_ALL=C sort)"
  [ -f "$ROOT/migrations/$db/$FIRST" ] || fail "$S_START: $db lacks $FIRST"
  got="$(journal "$db")"
  [ "$got" = "$want" ] || fail "$S_START: $db holds different scriptname values than baseline.txt plus its NNNN_name.sql files"
  has_row "$db" "$FIRST" || fail "$S_START: $db has no row $FIRST"
  expected="$(sed -n "s/.*IS '\(.*\)';.*/\1/p" "$ROOT/migrations/$db/$FIRST" 2>/dev/null | head -n1)"
  comment="$(psql_db "$db" -c "select obj_description('public.\"_SchemaVersions\"'::regclass, 'pg_class')" 2>&1)"
  if [ -z "$expected" ] || [ "$comment" != "$expected" ]; then
    fail "$S_START: $db has the table comment '$comment', expected '$expected'"
  fi
done

before="$(dump_all)"
sleep 2
run_migrate
[ "$RC" -eq 0 ] || fail "$S_SECOND: migrate exited with $RC: $OUT"
for db in "${DBS[@]}"; do
  printf '%s\n' "$OUT" | grep -q "migrate: $db: applied 0 scripts" || fail "$S_SECOND: no 'applied 0 scripts' line for $db: $OUT"
done
[ "$before" = "$(dump_all)" ] || fail "$S_SECOND: rows of _SchemaVersions changed"

dir="$(mk_probe new)"
echo 'SELECT 1;' > "$dir/tsqr_support/9001_probe_new.sql"
seal "$dir"
before="$(journal tsqr_support)"
run_migrate "$dir"
[ "$RC" -eq 0 ] || fail "$S_NEW: migrate exited with $RC: $OUT"
printf '%s\n' "$OUT" | grep -q "migrate: tsqr_support: applied 1 scripts" || fail "$S_NEW: no 'applied 1 scripts' line: $OUT"
added="$(comm -13 <(printf '%s\n' "$before") <(journal tsqr_support))"
[ "$added" = "9001_probe_new.sql" ] || fail "$S_NEW: new rows are '$added'"
psql_db tsqr_support -c "delete from \"_SchemaVersions\" where scriptname = '9001_probe_new.sql'" >/dev/null 2>&1

dir="$(mk_probe listed)"
printf '0002_probe_listed.sql\n' >> "$dir/tsqr_support/baseline.txt"
echo 'SELECT 1/0;' > "$dir/tsqr_support/0002_probe_listed.sql"
seal "$dir"
run_migrate "$dir"
[ "$RC" -eq 0 ] || fail "$S_LISTED: migrate exited with $RC: $OUT"
has_row tsqr_support 0002_probe_listed.sql && fail "$S_LISTED: the runner added a row for 0002_probe_listed.sql"
psql_db tsqr_support -c "delete from \"_SchemaVersions\" where scriptname = '0002_probe_listed.sql'" >/dev/null 2>&1

dir="$(mk_probe fail)"
echo 'SELECT 1/0;' > "$dir/tsqr_support/8001_probe_fail.sql"
echo 'CREATE TABLE migrate_probe_create (id int);' > "$dir/tsqr_support/8002_probe_create.sql"
seal "$dir"
run_migrate "$dir"
[ "$RC" -ne 0 ] || fail "$S_FAIL: migrate exited with 0"
printf '%s\n' "$OUT" | grep -q 'tsqr_support' || fail "$S_FAIL: the output does not name tsqr_support: $OUT"
printf '%s\n' "$OUT" | grep -q '8001_probe_fail.sql' || fail "$S_FAIL: the output does not name 8001_probe_fail.sql: $OUT"
for f in 8001_probe_fail.sql 8002_probe_create.sql; do
  has_row tsqr_support "$f" && fail "$S_FAIL: $f has a row"
done
[ "$(psql_db tsqr_support -c "select to_regclass('public.migrate_probe_create') is null" 2>&1)" = "t" ] \
  || fail "$S_FAIL: the table of 8002_probe_create.sql exists"

psql_db tsqr_autheo -c "delete from \"_SchemaVersions\" where scriptname = '$FIRST'" >/dev/null 2>&1 \
  || fail "$S_NOTABLE: could not remove the row from tsqr_autheo"
psql_db tsqr_learning -c 'drop table "_SchemaVersions"' >/dev/null 2>&1 \
  || fail "$S_NOTABLE: could not drop the table in tsqr_learning"
run_migrate
[ "$RC" -ne 0 ] || fail "$S_NOTABLE: migrate exited with 0"
printf '%s\n' "$OUT" | grep -q 'tsqr_learning' || fail "$S_NOTABLE: the output does not name tsqr_learning: $OUT"
[ "$(psql_db tsqr_learning -c "select to_regclass('public.\"_SchemaVersions\"') is null" 2>&1)" = "t" ] \
  || fail "$S_NOTABLE: the table exists again in tsqr_learning"
has_row tsqr_autheo "$FIRST" && fail "$S_NOTABLE: tsqr_autheo has the row $FIRST again"
"${DC[@]}" exec -T postgres bash "$BASELINE" >/dev/null 2>&1
run_migrate >/dev/null 2>&1

for missing in tsqr_missing tsqr_zz_missing; do
  dir="$(mk_probe nodb)"
  mkdir "$dir/$missing"
  printf '01-create-dbs.sh\n' > "$dir/$missing/baseline.txt"
  echo 'SELECT 1;' > "$dir/tsqr_autheo/9001_probe_new.sql"
  echo 'SELECT 1;' > "$dir/tsqr_support/9001_probe_new.sql"
  seal "$dir"
  run_migrate "$dir"
  [ "$RC" -ne 0 ] || fail "$S_NODB: migrate exited with 0 for $missing"
  printf '%s\n' "$OUT" | grep -q "$missing" || fail "$S_NODB: the output does not name $missing: $OUT"
  has_row tsqr_autheo 9001_probe_new.sql && fail "$S_NODB: the new script of tsqr_autheo has a row for $missing"
  has_row tsqr_support 9001_probe_new.sql && fail "$S_NODB: the new script of tsqr_support has a row for $missing"
  psql_db tsqr_autheo -c "delete from \"_SchemaVersions\" where scriptname = '9001_probe_new.sql'" >/dev/null 2>&1
  psql_db tsqr_support -c "delete from \"_SchemaVersions\" where scriptname = '9001_probe_new.sql'" >/dev/null 2>&1
done

dir="$(mk_probe badname)"
echo 'SELECT 1;' > "$dir/tsqr_autheo/9001_probe_new.sql"
echo 'SELECT 1;' > "$dir/tsqr_support/probe.sql"
seal "$dir"
run_migrate "$dir"
[ "$RC" -ne 0 ] || fail "$S_NAME: migrate exited with 0"
printf '%s\n' "$OUT" | grep -q 'probe\.sql' || fail "$S_NAME: the output does not name probe.sql: $OUT"
has_row tsqr_autheo 9001_probe_new.sql && fail "$S_NAME: 9001_probe_new.sql has a row"
psql_db tsqr_autheo -c "delete from \"_SchemaVersions\" where scriptname = '9001_probe_new.sql'" >/dev/null 2>&1

dir="$(mk_probe timeout)"
echo 'SELECT pg_sleep(5);' > "$dir/tsqr_support/9001_probe_slow.sql"
seal "$dir"
out="$("${DC[@]}" run --rm -T --no-deps -v "$dir:/probe:ro" -e MIGRATIONS_DIR=/probe -e MIGRATE_SCRIPT_TIMEOUT_SECONDS=1 migrate 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "$S_TIMEOUT: migrate exited with 0"
printf '%s\n' "$out" | grep -q '9001_probe_slow.sql' || fail "$S_TIMEOUT: the output does not name 9001_probe_slow.sql: $out"
has_row tsqr_support 9001_probe_slow.sql && fail "$S_TIMEOUT: 9001_probe_slow.sql has a row"

"${DC[@]}" stop postgres >/dev/null 2>&1 || fail "$S_WAIT: could not stop postgres"
( "${DC[@]}" run --rm -T --no-deps migrate >"$WORK/wait.out" 2>&1; echo $? > "$WORK/wait.rc" ) &
waiter=$!
sleep 8
"${DC[@]}" start postgres >/dev/null 2>&1 || fail "$S_WAIT: could not start postgres"
wait "$waiter"
[ "$(cat "$WORK/wait.rc" 2>/dev/null)" = "0" ] || fail "$S_WAIT: migrate exited with $(cat "$WORK/wait.rc" 2>/dev/null): $(cat "$WORK/wait.out" 2>/dev/null)"
wait_postgres || fail "$S_WAIT: postgres did not become ready"

out="$(bash "$ROOT/scripts/migrate-twice.sh" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "$S_TWICE: migrate-twice.sh exited with $rc: $out"
for db in "${DBS[@]}"; do
  for f in "$ROOT/migrations/$db/"[0-9][0-9][0-9][0-9]_*.sql; do
    [ -e "$f" ] || continue
    has_row "$db" "$(basename "$f")" || fail "$S_TWICE: $db has no row for $(basename "$f")"
  done
done

dir="$(mk_probe idem)"
echo 'CREATE TABLE migrate_probe (id int);' > "$dir/tsqr_support/9001_probe_not_idempotent.sql"
echo 'SELECT 1;' > "$dir/tsqr_support/9002_probe_later.sql"
seal "$dir"
out="$(bash "$ROOT/scripts/migrate-twice.sh" "$dir" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "$S_IDEM: migrate-twice.sh exited with 0"
printf '%s\n' "$out" | grep -q '9001_probe_not_idempotent.sql' || fail "$S_IDEM: the output does not name 9001_probe_not_idempotent.sql: $out"
for f in "$FIRST" 9001_probe_not_idempotent.sql 9002_probe_later.sql; do
  has_row tsqr_support "$f" || fail "$S_RESTORE: tsqr_support has no row for $f"
done
has_row tsqr_autheo "$FIRST" || fail "$S_RESTORE: tsqr_autheo has no row for $FIRST"
run_migrate "$dir"
[ "$RC" -eq 0 ] || fail "$S_RESTORE: the next migrate run exited with $RC: $OUT"
psql_db tsqr_support -c 'drop table if exists migrate_probe' >/dev/null 2>&1
psql_db tsqr_support -c "delete from \"_SchemaVersions\" where scriptname in ('9001_probe_not_idempotent.sql', '9002_probe_later.sql')" >/dev/null 2>&1

for db in "${DBS[@]}"; do
  role="${db}_app"
  [ "$db" = tsqr_tool_library ] && role=tsqr_tool_lib_app
  priv="$(psql_db "$db" -c "select count(*) from unnest(array['SELECT','INSERT','UPDATE','DELETE']) p where has_table_privilege('$role', 'public.\"_SchemaVersions\"', p)" 2>&1)"
  [ "$priv" = "0" ] || fail "$S_ROLE: $role has $priv of SELECT, INSERT, UPDATE, DELETE on _SchemaVersions in $db"
done

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: migrations database checks (15 scenarios with the stack)"
