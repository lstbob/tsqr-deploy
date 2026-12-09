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

SERVICES=(TOOL_LIB AUTHEO IDENTITY SUPPORT SOUP_KITCHEN COMMUNITIES LEARNING)
declare -A ROLE DB PWVAR PW

conn_field() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p" | head -n1; }

for s in "${SERVICES[@]}"; do
  raw="$(sed -n "s/^${s}_CONNECTION=//p" "$ENV_FILE" | head -n1)"
  ROLE[$s]="$(conn_field "$raw" Username)"
  DB[$s]="$(conn_field "$raw" Database)"
  PWVAR[$s]="$(conn_field "$raw" Password | sed -n 's/^\${\([A-Za-z0-9_]*\).*/\1/p')"
  [ -n "${ROLE[$s]}" ] || fail "$s has no Username in its connection string"
  [ -n "${PWVAR[$s]}" ] || fail "$s password is not a variable reference"
  PW[$s]="$("${DC[@]}" exec -T postgres printenv "${PWVAR[$s]:-NONE}" 2>/dev/null | tr -d '\r')"
  [ -n "${PW[$s]}" ] || fail "postgres container has no value for ${PWVAR[$s]:-$s password}"
done

pg_admin() {
  "${DC[@]}" exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1" -Atqc "$2"' sh "$1" "$2" 2>&1
}

as_role() {
  local role="$1" pass="$2" db="$3" sqltext="$4"
  "${DC[@]}" exec -T -e PGPASSWORD="$pass" postgres psql -h postgres -U "$role" -d "$db" -Atqc "$sqltext" 2>&1
}

for s in "${SERVICES[@]}"; do
  for t in "${SERVICES[@]}"; do
    out="$(as_role "${ROLE[$s]}" "${PW[$s]}" "${DB[$t]}" 'select 1')"
    rc=$?
    if [ "$s" = "$t" ]; then
      [ $rc -eq 0 ] || fail "${ROLE[$s]} cannot connect to its own database ${DB[$t]}: $out"
    else
      [ $rc -ne 0 ] || fail "${ROLE[$s]} connects to ${DB[$t]}"
    fi
  done
done

out="$(as_role "${ROLE[SOUP_KITCHEN]}" "${PW[SOUP_KITCHEN]}" "${DB[AUTHEO]}" 'select 1')"
printf '%s' "$out" | grep -qi 'permission denied' \
  || fail "soup-kitchen role on ${DB[AUTHEO]} was not refused with permission denied: $out"

for s in "${SERVICES[@]}"; do
  acl="$(pg_admin postgres "select coalesce(datacl::text,'') from pg_database where datname='${DB[$s]}'")"
  case "$acl" in
    "") fail "${DB[$s]} has the default ACL, so PUBLIC can connect" ;;
    *'{='*|*',='*) fail "${DB[$s]} grants rights to PUBLIC: $acl" ;;
  esac
done

owner="$(pg_admin postgres "select distinct pg_get_userbyid(datdba) from pg_database where datname in ('${DB[TOOL_LIB]}','${DB[AUTHEO]}','${DB[IDENTITY]}','${DB[SUPPORT]}','${DB[SOUP_KITCHEN]}','${DB[COMMUNITIES]}','${DB[LEARNING]}')")"
owner_count="$(printf '%s\n' "$owner" | grep -c .)"
[ "$owner_count" = "1" ] || fail "service databases have owners: $(printf '%s' "$owner" | tr '\n' ' ')"
pguser="$("${DC[@]}" exec -T postgres sh -c 'printf %s "$POSTGRES_USER"' 2>/dev/null)"
[ "$owner" != "$pguser" ] || fail "owner of the service databases is the superuser $pguser"
for s in "${SERVICES[@]}"; do
  [ "$owner" != "${ROLE[$s]}" ] || fail "owner role is the service role ${ROLE[$s]}"
done

out="$(as_role "${ROLE[LEARNING]}" "${PW[LEARNING]}" "${DB[LEARNING]}" 'select count(*) from decks')"
[ $? -eq 0 ] || fail "learning role cannot read decks: $out"
write_sql="begin;
insert into decks (communityid, ownersub, name) values (1, '00000000-0000-0000-0000-000000000001', 'role probe');
update decks set name = 'role probe 2' where name = 'role probe';
delete from decks where name = 'role probe 2';
rollback;"
out="$("${DC[@]}" exec -T -e PGPASSWORD="${PW[LEARNING]}" postgres psql -v ON_ERROR_STOP=1 -h postgres -U "${ROLE[LEARNING]}" -d "${DB[LEARNING]}" -Atq -c "$write_sql" 2>&1)"
[ $? -eq 0 ] || fail "learning role cannot insert, update and delete on decks: $out"
out="$(as_role "${ROLE[LEARNING]}" "${PW[LEARNING]}" "${DB[LEARNING]}" 'create table tsqr_role_probe(id int)')"
printf '%s' "$out" | grep -qi 'permission denied' \
  || fail "learning role CREATE TABLE was not refused with permission denied: $out"

"${DC[@]}" exec -T postgres bash /docker-entrypoint-initdb.d/01-create-dbs.sh >/dev/null 2>&1 \
  || fail "01-create-dbs.sh failed on a second run"
"${DC[@]}" exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -f /docker-entrypoint-initdb.d/29-service-roles.sql' >/dev/null 2>&1 \
  || fail "29-service-roles.sql failed on a second run"
count="$(pg_admin "${DB[AUTHEO]}" "select count(*) from users")"
[ "${count:-0}" -ge 1 ] 2>/dev/null || fail "admin user in ${DB[AUTHEO]} is gone after the second run: $count"

running="$("${DC[@]}" ps --services --status running 2>/dev/null)"
for svc in $running; do
  cid="$("${DC[@]}" ps -q "$svc")"
  status=""
  for _ in $(seq 0 30); do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")"
    [ "$status" = "starting" ] || break
    sleep 2
  done
  case "$status" in healthy|none) ;; *) fail "$svc health is $status" ;; esac
done

if [ -n "${TSQR_BASE_URL:-}" ]; then
  code="$(curl -s -o /dev/null -w '%{http_code}' "${TSQR_BASE_URL%/}/api/auth/health")"
  [ "$code" = "200" ] || fail "/api/auth/health returned $code"
fi

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: every service role is limited to its own database and every service is healthy"
