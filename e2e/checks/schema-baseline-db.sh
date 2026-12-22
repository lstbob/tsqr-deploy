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

S_FRESH="A fresh stack records the baseline in every database"
S_REBUILD="An existing stack without the version table gets the same rows"
S_SECOND="A second run changes nothing"
S_EXTRA="A row that is not in the baseline stays"
S_MISSING="A manifest for a missing database is rejected before any write"
S_OWNER="The owner of the version table is tsqr_owner"
S_ROLE="The service role cannot touch the version table"

TMPDIR_IN=""
cleanup() {
  [ -n "$TMPDIR_IN" ] && "${DC[@]}" exec -T postgres rm -rf "$TMPDIR_IN" >/dev/null 2>&1
  psql_db tsqr_support -c "delete from \"_SchemaVersions\" where scriptname = '0001_probe.sql'" >/dev/null 2>&1
  "${DC[@]}" exec -T postgres bash "$BASELINE" >/dev/null 2>&1
  "${DC[@]}" run --rm -T --no-deps migrate >/dev/null 2>&1
}
trap cleanup EXIT

psql_db() {
  local db="$1"; shift
  "${DC[@]}" exec -T postgres sh -c 'db="$1"; shift; psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$db" -Atq "$@"' sh "$db" "$@"
}

run_baseline() {
  "${DC[@]}" exec -T postgres bash "$BASELINE" 2>&1
}

manifest_lines() {
  "${DC[@]}" exec -T postgres sh -c 'cat "/migrations/$1/baseline.txt"' sh "$1" 2>/dev/null | tr -d '\r'
}

names() {
  psql_db "$1" -c 'select scriptname from "_SchemaVersions" order by scriptname' 2>/dev/null | LC_ALL=C sort
}

want() {
  manifest_lines "$1" | LC_ALL=C sort
}

want_all() {
  { want "$1"; ls "$ROOT/migrations/$1" 2>/dev/null | grep -E '^[0-9]{4}_.+\.sql$'; } | LC_ALL=C sort
}

dump_all() {
  local db
  for db in "${DBS[@]}"; do
    echo "== $db"
    psql_db "$db" -c 'select schemaversionsid, scriptname, applied from "_SchemaVersions" order by schemaversionsid' 2>&1
  done
}

for db in "${DBS[@]}"; do
  cols="$(psql_db "$db" -c "select string_agg(column_name, ',' order by column_name) from information_schema.columns where table_name = '_SchemaVersions'" 2>&1)"
  [ "$cols" = "applied,schemaversionsid,scriptname" ] \
    || fail "$S_FRESH: $db has the columns '$cols'"
  w="$(want "$db")"
  [ -n "$w" ] || fail "$S_FRESH: /migrations/$db/baseline.txt is empty or missing in the postgres container"
  got="$(names "$db")"
  [ "$got" = "$(want_all "$db")" ] || fail "$S_FRESH: $db holds different scriptname values than its baseline.txt and its NNNN_name.sql files"
done

psql_db tsqr_autheo -c 'drop table "_SchemaVersions"' >/dev/null 2>&1 \
  || fail "$S_REBUILD: could not drop the table in tsqr_autheo"
out="$(run_baseline)"; rc=$?
[ $rc -eq 0 ] || fail "$S_REBUILD: the script exited with $rc: $out"
[ "$(names tsqr_autheo)" = "$(want tsqr_autheo)" ] \
  || fail "$S_REBUILD: tsqr_autheo does not hold the lines of its baseline.txt"

before="$(dump_all)"
sleep 2
out="$(run_baseline)"; rc=$?
[ $rc -eq 0 ] || fail "$S_SECOND: the script exited with $rc: $out"
after="$(dump_all)"
[ "$before" = "$after" ] || fail "$S_SECOND: rows of _SchemaVersions changed"

psql_db tsqr_support -c "insert into \"_SchemaVersions\" (scriptname) values ('0001_probe.sql')" >/dev/null 2>&1 \
  || fail "$S_EXTRA: could not insert the probe row"
out="$(run_baseline)"; rc=$?
[ $rc -eq 0 ] || fail "$S_EXTRA: the script exited with $rc: $out"
n="$(psql_db tsqr_support -c "select count(*) from \"_SchemaVersions\" where scriptname = '0001_probe.sql'" 2>&1)"
[ "$n" = "1" ] || fail "$S_EXTRA: the row 0001_probe.sql is gone from tsqr_support"

psql_db tsqr_learning -c 'drop table "_SchemaVersions"' >/dev/null 2>&1 \
  || fail "$S_MISSING: could not drop the table in tsqr_learning"
TMPDIR_IN="$("${DC[@]}" exec -T postgres mktemp -d 2>/dev/null | tr -d '\r')"
if [ -z "$TMPDIR_IN" ]; then
  fail "$S_MISSING: could not create a temporary directory"
else
  "${DC[@]}" exec -T postgres sh -c 'cp -r /migrations/. "$1" && mkdir "$1/tsqr_missing" && printf "01-create-dbs.sh\n" > "$1/tsqr_missing/baseline.txt"' sh "$TMPDIR_IN" \
    || fail "$S_MISSING: could not prepare the temporary migrations directory"
  out="$("${DC[@]}" exec -T -e MIGRATIONS_DIR="$TMPDIR_IN" postgres bash "$BASELINE" 2>&1)"; rc=$?
  [ $rc -ne 0 ] || fail "$S_MISSING: the script exited with 0"
  printf '%s' "$out" | grep -q 'tsqr_missing' || fail "$S_MISSING: the output does not name tsqr_missing: $out"
  ex="$(psql_db tsqr_learning -c "select to_regclass('public.\"_SchemaVersions\"') is not null" 2>&1)"
  [ "$ex" = "f" ] || fail "$S_MISSING: the table exists in tsqr_learning after the rejected run: $ex"
fi
run_baseline >/dev/null

for db in "${DBS[@]}"; do
  owner="$(psql_db "$db" -c "select tableowner from pg_tables where tablename = '_SchemaVersions'" 2>&1)"
  [ "$owner" = "tsqr_owner" ] || fail "$S_OWNER: $db has the owner '$owner'"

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
echo "PASS: schema baseline database checks (7 scenarios with the stack)"
