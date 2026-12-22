#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DIR="${1:-$ROOT/migrations}"

if [ -n "${BISHOP_COMPOSE_PROJECT:-}" ]; then
  DC=(docker compose -p "$BISHOP_COMPOSE_PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/e2e/compose.e2e.yml")
  [ -n "${BISHOP_DEPLOY_ENV:-}" ] && DC+=(--env-file "$BISHOP_DEPLOY_ENV")
else
  DC=(docker compose -f "$ROOT/docker-compose.yml")
fi

RUN=("${DC[@]}" run --rm -T --no-deps)
[ -n "${1:-}" ] && RUN+=(-v "$DIR:/probe:ro" -e MIGRATIONS_DIR=/probe)
RUN+=(migrate)

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

dbs=()
for d in "$DIR"/*/; do
  [ -d "$d" ] && dbs+=("$(basename "$d")")
done

psql_db() {
  local db="$1"; shift
  "${DC[@]}" exec -T postgres sh -c 'db="$1"; shift; psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$db" -Atq "$@"' sh "$db" "$@"
}

snapshot() {
  local db
  for db in "${dbs[@]}"; do
    echo "== $db"
    psql_db "$db" -c 'select schemaversionsid, scriptname, applied from "_SchemaVersions" order by schemaversionsid' || return 1
  done
}

out="$("${RUN[@]}" 2>&1)" || fail "run 1 exited non-zero: $out"
before="$(snapshot)" || fail "cannot read _SchemaVersions"

out="$("${RUN[@]}" 2>&1)" || fail "run 2 exited non-zero: $out"
for db in "${dbs[@]}"; do
  printf '%s\n' "$out" | grep -q "migrate: $db: applied 0 scripts" || fail "run 2 applied a script in $db: $out"
done
[ "$before" = "$(snapshot)" ] || fail "run 2 changed _SchemaVersions"
echo "PASS: second run applied nothing"

for db in "${dbs[@]}"; do
  for f in "$DIR/$db/"[0-9][0-9][0-9][0-9]_*.sql; do
    [ -e "$f" ] || continue
    psql_db "$db" -c "delete from \"_SchemaVersions\" where scriptname = '$(basename "$f")'" >/dev/null \
      || fail "cannot remove the journal row of $db/$(basename "$f")"
  done
done

out="$("${RUN[@]}" 2>&1)" || fail "run 3 (scripts applied a second time) exited non-zero: $out"
for db in "${dbs[@]}"; do
  for f in "$DIR/$db/"[0-9][0-9][0-9][0-9]_*.sql; do
    [ -e "$f" ] || continue
    name="$(basename "$f")"
    [ "$(psql_db "$db" -c "select count(*) from \"_SchemaVersions\" where scriptname = '$name'")" = "1" ] \
      || fail "$db/$name has no journal row after run 3"
  done
done
echo "PASS: every script ran twice without error"
