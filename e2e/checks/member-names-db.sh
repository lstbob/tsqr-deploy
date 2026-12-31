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

S_USERNAMES="UserNames has the agreed columns"
S_MEMBERNAMES="MemberNames belongs to a member"
S_INBOX="The inbox table is the same as in identity"
S_IDENTITY="The name from identity wins for a member with an account"
S_STAFF="The staff name is used when identity sent no name"
S_EMPTY="An empty name is not a name"
S_LEGACY="The legacy name is the last source"
S_SEED="An existing member has the same name as in Members"
S_ONEROW="The view has one row for each member"
S_INSERT="A member can be inserted without name, age and address"
S_ROLE="The service role reads and writes the new tables and reads the view"
S_SECOND="A second run applies nothing"
S_DATA="The script changes no existing data"

SCRIPT=0002_member_names.sql
DB=tsqr_tool_library
PROBE="member-names-probe"

conn_field() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p" | head -n1; }
RAW="$(sed -n "s/^TOOL_LIB_CONNECTION=//p" "$ENV_FILE" | head -n1)"
ROLE="$(conn_field "$RAW" Username)"
PWVAR="$(conn_field "$RAW" Password | sed -n 's/^\${\([A-Za-z0-9_]*\).*/\1/p')"
PW=""
[ -n "$PWVAR" ] && PW="$("${DC[@]}" exec -T postgres printenv "$PWVAR" 2>/dev/null | tr -d '\r')"
[ "$ROLE" = tsqr_tool_lib_app ] || fail "TOOL_LIB_CONNECTION has the Username '$ROLE', expected tsqr_tool_lib_app"
[ -n "$PW" ] || fail "postgres container has no value for ${PWVAR:-the tool-lib password}"

psql_db() {
  local db="$1"; shift
  "${DC[@]}" exec -T postgres sh -c 'db="$1"; shift; psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$db" -Atq "$@"' sh "$db" "$@"
}
q() { psql_db "$DB" -c "$1" 2>&1; }
as_role() {
  "${DC[@]}" exec -T -e PGPASSWORD="$PW" postgres psql -v ON_ERROR_STOP=1 -h postgres -U "$ROLE" -d "$DB" -Atq -c "$1" 2>&1
}

cleanup() {
  q "delete from UserNames where UserId::text like 'aaaaaaaa-0000-0000-0000-0000000000%';
delete from MemberNames where MemberId in (select Id from Members where Email like '$PROBE-%');
delete from MemberAccounts where MemberId in (select Id from Members where Email like '$PROBE-%');
delete from Members where Email like '$PROBE-%';" >/dev/null 2>&1
}
for t in UserNames MemberNames processed_integration_events; do
  case "$t" in
    UserNames) own="UserId::text like 'aaaaaaaa-0000-0000-0000-0000000000%'" ;;
    MemberNames) own="MemberId in (select Id from Members where Email like '$PROBE-%')" ;;
    *) own="false" ;;
  esac
  [ "$(q "select to_regclass('public.$t') is not null")" = "t" ] || continue
  n="$(q "select count(*) from $t where not ($own)")"
  if [ "$n" != "0" ]; then
    echo "FAIL: $t in $DB holds rows that this check did not create ($n). The check drops this table, so it stops." >&2
    exit 1
  fi
done

trap cleanup EXIT
cleanup

new_member() {
  q "insert into Members (FirstName, MiddleName, LastName, Age, Address, Email, PhoneNumber, Status, IsVerified, CommunityId)
values ('$1', '$2', '$3', 30, 'Probe street 1', '$PROBE-$4@example.invalid', '000', 0, true, 1) returning Id;" | head -n1
}

has_table() { [ "$(q "select count(*) from information_schema.tables where table_schema = 'public' and table_name = '$1'")" = "1" ]; }

cols="$(q "select column_name||'|'||data_type||'|'||coalesce(character_maximum_length::text,'')||'|'||is_nullable||'|'||coalesce(column_default,'') from information_schema.columns where table_schema = 'public' and table_name = 'usernames' order by ordinal_position")"
want="userid|uuid||NO|
fullname|character varying|302|NO|
nameversion|integer||NO|0"
[ "$cols" = "$want" ] || fail "$S_USERNAMES: the columns of UserNames are: $cols"
pk="$(q "select pg_get_constraintdef(oid) from pg_constraint where conrelid = to_regclass('public.usernames') and contype = 'p'")"
[ "$pk" = "PRIMARY KEY (userid)" ] || fail "$S_USERNAMES: the primary key of UserNames is '$pk'"

cols="$(q "select column_name||'|'||data_type||'|'||coalesce(character_maximum_length::text,'')||'|'||is_nullable||'|'||coalesce(column_default,'') from information_schema.columns where table_schema = 'public' and table_name = 'membernames' order by ordinal_position")"
want="memberid|integer||NO|
fullname|character varying|302|NO|"
[ "$cols" = "$want" ] || fail "$S_MEMBERNAMES: the columns of MemberNames are: $cols"
pk="$(q "select pg_get_constraintdef(oid) from pg_constraint where conrelid = to_regclass('public.membernames') and contype = 'p'")"
[ "$pk" = "PRIMARY KEY (memberid)" ] || fail "$S_MEMBERNAMES: the primary key of MemberNames is '$pk'"
fk="$(q "select pg_get_constraintdef(oid) from pg_constraint where conrelid = to_regclass('public.membernames') and contype = 'f'")"
[ "$fk" = "FOREIGN KEY (memberid) REFERENCES members(id)" ] || fail "$S_MEMBERNAMES: the foreign keys of MemberNames are '$fk'"

inbox_sql="select 'col|'||column_name||'|'||data_type||'|'||is_nullable||'|'||coalesce(column_default,'') from information_schema.columns where table_schema = 'public' and table_name = 'processed_integration_events' union all select 'pk|'||pg_get_constraintdef(oid) from pg_constraint where conrelid = to_regclass('public.processed_integration_events') and contype = 'p' order by 1"
mine="$(q "$inbox_sql")"
theirs="$(psql_db tsqr_identity -c "$inbox_sql" 2>&1)"
[ -n "$mine" ] && printf '%s' "$mine" | grep -q '^col|' || fail "$S_INBOX: processed_integration_events is missing in $DB: $mine"
[ "$mine" = "$theirs" ] || fail "$S_INBOX: the table differs from tsqr_identity: [$mine] vs [$theirs]"
printf '%s' "$mine" | grep -q '^pk|PRIMARY KEY (event_id, consumer)$' || fail "$S_INBOX: the primary key is not (event_id, consumer): $mine"

U1=aaaaaaaa-0000-0000-0000-000000000001
U2=aaaaaaaa-0000-0000-0000-000000000002
U3=aaaaaaaa-0000-0000-0000-000000000003
U4=aaaaaaaa-0000-0000-0000-000000000004

display() { q "select FullName from MemberDisplayNames where MemberId = $1"; }

M1="$(new_member Ann '' Lee m1)"
M2="$(new_member Ann '' Lee m2)"
M3="$(new_member Ann '' Lee m3)"
M4="$(new_member Ann '' Lee m4)"
M5="$(new_member Ann '' Lee m5)"
M6="$(new_member Ann Marie Lee m6)"
M7="$(new_member '' '' '' m7)"

if ! has_table usernames || ! has_table membernames; then
  for s in "$S_IDENTITY" "$S_STAFF" "$S_EMPTY" "$S_ONEROW"; do fail "$s: UserNames or MemberNames does not exist"; done
else
  q "insert into MemberNames (MemberId, FullName) values ($M1, 'Anna L'), ($M2, 'Anna L'), ($M3, 'Anna L'), ($M4, 'Anna L');
insert into MemberAccounts (MemberId, AuthSubject) values ($M1, '$U1'), ($M3, '$U3'), ($M4, '$U4');
insert into UserNames (UserId, FullName) values ('$U1', 'Anna Lee-Smith'), ('$U3', '   '), ('$U4', '');" >/dev/null || fail "could not insert the probe name rows"
  got="$(display "$M1")"; [ "$got" = "Anna Lee-Smith" ] || fail "$S_IDENTITY: FullName is '$got'"
  got="$(display "$M2")"; [ "$got" = "Anna L" ] || fail "$S_STAFF: FullName is '$got'"
  got="$(display "$M3")"; [ "$got" = "Anna L" ] || fail "$S_EMPTY: FullName for spaces is '$got'"
  got="$(display "$M4")"; [ "$got" = "Anna L" ] || fail "$S_EMPTY: FullName for empty text is '$got'"
  got="$(q "select count(*) from MemberDisplayNames d join Members m on m.Id = d.MemberId")"
  total="$(q "select count(*) from Members")"
  all="$(q "select count(*) from MemberDisplayNames")"
  nulls="$(q "select count(*) from MemberDisplayNames where FullName is null")"
  [ "$all" = "$total" ] && [ "$got" = "$total" ] || fail "$S_ONEROW: the view has $all rows, Members has $total"
  [ "$nulls" = "0" ] || fail "$S_ONEROW: $nulls FullName values are NULL"
  got="$(q "select count(distinct MemberId) from MemberDisplayNames")"
  [ "$got" = "$total" ] || fail "$S_ONEROW: the view has $got distinct members, Members has $total"
  got="$(display "$M7")"; [ "$got" = "" ] || fail "$S_ONEROW: a member without any name shows '$got'"
fi

got="$(display "$M5")"; [ "$got" = "Ann Lee" ] || fail "$S_LEGACY: FullName is '$got'"
got="$(display "$M6")"; [ "$got" = "Ann Marie Lee" ] || fail "$S_LEGACY: FullName with a middle name is '$got'"

bad="$(q "select count(*) from Members m left join MemberDisplayNames d on d.MemberId = m.Id where m.Email not like '$PROBE-%' and d.FullName is distinct from concat_ws(' ', nullif(m.FirstName, ''), nullif(m.MiddleName, ''), nullif(m.LastName, ''))")"
seeded="$(q "select count(*) from Members where Email not like '$PROBE-%'")"
[ "$bad" = "0" ] || fail "$S_SEED: $bad members differ from their name in Members: $bad"
[ "${seeded:-0}" -gt 0 ] 2>/dev/null || fail "$S_SEED: no seeded members exist"

if [ -z "$PW" ]; then
  fail "$S_INSERT: cannot connect as $ROLE without a password"
  fail "$S_ROLE: cannot connect as $ROLE without a password"
else
  out="$(as_role "begin;
with i as (insert into Members (Email, PhoneNumber, Status, IsVerified, CommunityId) values ('$PROBE-ins@example.invalid', '000', 0, true, 1) returning FirstName, MiddleName, LastName, Address, Age)
select format('%s|%s|%s|%s|%s', FirstName, MiddleName, LastName, Address, Age) from i;
rollback;")"
  [ "$out" = "||||0" ] || fail "$S_INSERT: the insert as $ROLE gave '$out'"

  out="$(as_role "begin;
insert into Members (Email, PhoneNumber, Status, IsVerified, CommunityId) values ('$PROBE-rw@example.invalid', '000', 0, true, 1);
insert into UserNames (UserId, FullName) values ('aaaaaaaa-0000-0000-0000-0000000000f1', 'rw probe');
insert into MemberNames (MemberId, FullName) select Id, 'rw probe' from Members where Email = '$PROBE-rw@example.invalid';
insert into processed_integration_events (event_id, consumer) values ('aaaaaaaa-0000-0000-0000-0000000000f2', 'probe');
select count(*) from UserNames where FullName = 'rw probe';
select count(*) from MemberNames where FullName = 'rw probe';
select count(*) from processed_integration_events where consumer = 'probe';
update UserNames set FullName = 'rw probe 2', NameVersion = 1 where UserId = 'aaaaaaaa-0000-0000-0000-0000000000f1';
update MemberNames set FullName = 'rw probe 2' where FullName = 'rw probe';
update processed_integration_events set consumer = 'probe2' where consumer = 'probe';
select FullName from MemberDisplayNames where MemberId = (select Id from Members where Email = '$PROBE-rw@example.invalid');
delete from processed_integration_events where consumer = 'probe2';
delete from MemberNames where FullName = 'rw probe 2';
delete from UserNames where FullName = 'rw probe 2';
rollback;")"; rc=$?
  [ "$rc" -eq 0 ] && [ "$out" = "$(printf '1\n1\n1\nrw probe 2')" ] \
    || fail "$S_ROLE: the statements as $ROLE did not all succeed: $out"
fi
cleanup

has_row() { [ "$(psql_db tsqr_tool_library -c "select count(*) from \"_SchemaVersions\" where scriptname = '$SCRIPT'" 2>&1)" = "1" ]; }
snapshot() { psql_db tsqr_tool_library -c "select schemaversionsid, scriptname, applied from \"_SchemaVersions\" where scriptname = '$SCRIPT'" 2>&1; }

has_row || fail "$S_SECOND: tsqr_tool_library has no row for $SCRIPT"
before="$(snapshot)"
OUT="$("${DC[@]}" run --rm -T --no-deps migrate 2>&1)"; RC=$?
[ "$RC" -eq 0 ] || fail "$S_SECOND: migrate exited with $RC: $OUT"
printf '%s\n' "$OUT" | grep -q "migrate: tsqr_tool_library: applied 0 scripts" \
  || fail "$S_SECOND: no 'applied 0 scripts' line for tsqr_tool_library: $OUT"
[ "$before" = "$(snapshot)" ] || fail "$S_SECOND: the row of $SCRIPT changed"

MD="$(new_member Data Keep Probe data)"
members_hash() { q "select count(*)||'|'||coalesce(md5(string_agg(m::text, E'\n' order by Id)), '') from Members m"; }
q "drop view if exists MemberDisplayNames;
drop table if exists MemberNames;
drop table if exists UserNames;
drop table if exists processed_integration_events;
alter table Members alter column FirstName drop default, alter column MiddleName drop default, alter column LastName drop default, alter column Address drop default, alter column Age drop default;
delete from \"_SchemaVersions\" where scriptname = '$SCRIPT';" >/dev/null || fail "$S_DATA: could not reset the state before the script"
hash_before="$(members_hash)"
OUT="$("${DC[@]}" run --rm -T --no-deps migrate 2>&1)"; RC=$?
[ "$RC" -eq 0 ] || fail "$S_DATA: migrate exited with $RC: $OUT"
has_row || fail "$S_DATA: $SCRIPT was not applied"
[ "$hash_before" = "$(members_hash)" ] || fail "$S_DATA: the rows of Members changed"
for t in UserNames MemberNames processed_integration_events; do
  n="$(q "select count(*) from $t")"
  [ "$n" = "0" ] || fail "$S_DATA: $t holds $n rows after the script"
done

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: the Tool Library member name tables, the view and the defaults are present, readable and additive"
