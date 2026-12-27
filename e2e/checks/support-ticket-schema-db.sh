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

S_COLUMNS="TicketComments has the agreed columns"
S_CASCADE="A comment belongs to a ticket and does not cascade"
S_INDEX="The comment list has an index for pagination"
S_AUDIT="Tickets has the audit columns"
S_SECOND="A second run applies nothing"
S_ROLE="The service role reads and writes comments"
S_MISSING="A comment for a missing ticket is rejected"

FIRST=0002_ticket_comments.sql
SECOND=0003_ticket_audit_fields.sql
AUTHOR=00000000-0000-0000-0000-0000000000aa

conn_field() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p" | head -n1; }
SUPPORT_RAW="$(sed -n "s/^SUPPORT_CONNECTION=//p" "$ENV_FILE" | head -n1)"
ROLE="$(conn_field "$SUPPORT_RAW" Username)"
PWVAR="$(conn_field "$SUPPORT_RAW" Password | sed -n 's/^\${\([A-Za-z0-9_]*\).*/\1/p')"
PW=""
[ -n "$PWVAR" ] && PW="$("${DC[@]}" exec -T postgres printenv "$PWVAR" 2>/dev/null | tr -d '\r')"
[ "$ROLE" = tsqr_support_app ] || fail "SUPPORT_CONNECTION has the Username '$ROLE', expected tsqr_support_app"
[ -n "$PW" ] || fail "postgres container has no value for ${PWVAR:-the support password}"

psql_db() {
  local db="$1"; shift
  "${DC[@]}" exec -T postgres sh -c 'db="$1"; shift; psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$db" -Atq "$@"' sh "$db" "$@"
}

as_role() {
  "${DC[@]}" exec -T -e PGPASSWORD="$PW" postgres psql -v ON_ERROR_STOP=1 -h postgres -U "$ROLE" -d tsqr_support -Atq -c "$1" 2>&1
}

has_row() { [ "$(psql_db tsqr_support -c "select count(*) from \"_SchemaVersions\" where scriptname = '$1'" 2>&1)" = "1" ]; }

snapshot() {
  psql_db tsqr_support -c 'select schemaversionsid, scriptname, applied from "_SchemaVersions" order by schemaversionsid' 2>&1
}

cols="$(psql_db tsqr_support -c "select column_name||'|'||data_type||'|'||coalesce(character_maximum_length::text,'')||'|'||is_nullable||'|'||coalesce(column_default,'') from information_schema.columns where table_schema = 'public' and table_name = 'ticketcomments' order by ordinal_position" 2>&1)"
want_cols="id|integer||NO|nextval('ticketcomments_id_seq'::regclass)
ticketid|integer||NO|
authormemberid|uuid||NO|
body|character varying|2000|NO|
createdat|timestamp without time zone||NO|now()"
[ "$cols" = "$want_cols" ] || fail "$S_COLUMNS: the columns of TicketComments are: $cols"

pk="$(psql_db tsqr_support -c "select string_agg(a.attname, ',' order by a.attnum) from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey) where i.indrelid = to_regclass('public.ticketcomments') and i.indisprimary" 2>&1)"
[ "$pk" = "id" ] || fail "$S_COLUMNS: the primary key of TicketComments is '$pk', expected id"

fk="$(psql_db tsqr_support -c "select confdeltype::text||'|'||pg_get_constraintdef(oid) from pg_constraint where conrelid = to_regclass('public.ticketcomments') and contype = 'f' order by oid" 2>&1)"
[ "$fk" = "a|FOREIGN KEY (ticketid) REFERENCES tickets(id)" ] \
  || fail "$S_CASCADE: the foreign keys of TicketComments are '$fk', expected NO ACTION to tickets(id)"

idx="$(psql_db tsqr_support -c "select coalesce(pg_get_indexdef(to_regclass('public.ix_ticketcomments_ticketid_createdat')::oid), '')" 2>&1)"
[ "$idx" = "CREATE INDEX ix_ticketcomments_ticketid_createdat ON public.ticketcomments USING btree (ticketid, createdat, id)" ] \
  || fail "$S_INDEX: the index is '$idx'"

aud="$(psql_db tsqr_support -c "select column_name||'|'||data_type||'|'||coalesce(character_maximum_length::text,'')||'|'||is_nullable from information_schema.columns where table_schema = 'public' and table_name = 'tickets' and column_name in ('resolvedby', 'closedby', 'lastmodifiedat', 'lastmodifiedby') order by column_name" 2>&1)"
want_aud="closedby|character varying|200|YES
lastmodifiedat|timestamp without time zone||YES
lastmodifiedby|character varying|200|YES
resolvedby|character varying|200|YES"
[ "$aud" = "$want_aud" ] || fail "$S_AUDIT: the audit columns of Tickets are: $aud"

for f in "$FIRST" "$SECOND"; do
  has_row "$f" || fail "$S_SECOND: tsqr_support has no row for $f"
done
before="$(snapshot)"
OUT="$("${DC[@]}" run --rm -T --no-deps migrate 2>&1)"; RC=$?
[ "$RC" -eq 0 ] || fail "$S_SECOND: migrate exited with $RC: $OUT"
printf '%s\n' "$OUT" | grep -q "migrate: tsqr_support: applied 0 scripts" \
  || fail "$S_SECOND: no 'applied 0 scripts' line for tsqr_support: $OUT"
[ "$before" = "$(snapshot)" ] || fail "$S_SECOND: rows of _SchemaVersions in tsqr_support changed"

if [ -z "$PW" ]; then
  fail "$S_ROLE: cannot connect as $ROLE without a password"
  fail "$S_MISSING: cannot connect as $ROLE without a password"
else
  rw_sql="begin;
with t as (insert into tickets (subject, category, description) values ('comment probe', 4, 'probe') returning id)
insert into ticketcomments (ticketid, authormemberid, body) select id, '$AUTHOR', 'comment probe' from t;
select count(*) from ticketcomments where body = 'comment probe';
update ticketcomments set body = 'comment probe 2' where body = 'comment probe';
select count(*) from ticketcomments where body = 'comment probe 2';
delete from ticketcomments where body = 'comment probe 2';
rollback;"
  out="$(as_role "$rw_sql")"; rc=$?
  [ "$rc" -eq 0 ] && [ "$out" = "$(printf '1\n1')" ] \
    || fail "$S_ROLE: the insert, select, update and delete as $ROLE did not all succeed: $out"
  left="$(psql_db tsqr_support -c "select (select count(*) from ticketcomments where body like 'comment probe%') + (select count(*) from tickets where subject = 'comment probe')" 2>&1)"
  [ "$left" = "0" ] || fail "$S_ROLE: the probe rows were not rolled back: $left left"

  out="$(as_role "insert into ticketcomments (ticketid, authormemberid, body) values ((select coalesce(max(id), 0) + 1 from tickets), '$AUTHOR', 'orphan comment');")"; rc=$?
  [ "$rc" -ne 0 ] || fail "$S_MISSING: the insert with a missing TicketId succeeded"
  printf '%s' "$out" | grep -q 'violates foreign key constraint' \
    || fail "$S_MISSING: the insert did not fail with a foreign key violation: $out"
fi

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: the support ticket comments and audit fields are present, linked, indexed and writable by the service role"
