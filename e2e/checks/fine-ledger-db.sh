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

SCRIPT=34-tool-library-fine-accounts.sql
PROBE_EMAIL="fine-ledger-probe@example.invalid"
PROBE_TAG="FINE-LEDGER-PROBE"
PROBE_CONTAINER="fine-ledger-probe-$$"

S_ACCRUED="Each existing fine becomes one Accrued entry in EUR"
S_NOFINE="A loan without a fine gets no entry"
S_SECOND="A second run changes nothing"
S_ROLE="The tool-lib service role can use both tables"
S_NOROLE="The script runs on a database without the service role"

conn_field() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p" | head -n1; }
raw="$(sed -n "s/^TOOL_LIB_CONNECTION=//p" "$ENV_FILE" | head -n1)"
ROLE="$(conn_field "$raw" Username)"
DB="$(conn_field "$raw" Database)"
PWVAR="$(conn_field "$raw" Password | sed -n 's/^\${\([A-Za-z0-9_]*\).*/\1/p')"
[ -n "$ROLE" ] || fail "TOOL_LIB_CONNECTION has no Username"
[ -n "$DB" ] || fail "TOOL_LIB_CONNECTION has no Database"
PW=""
if [ -n "$PWVAR" ]; then
  PW="$("${DC[@]}" exec -T postgres printenv "$PWVAR" 2>/dev/null | tr -d '\r')"
fi
[ -n "$PW" ] || fail "postgres container has no value for the tool-lib service password"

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
begin;
delete from FineLedgerEntries where LoanId in (
  select l.Id from Loans l join InventoryItems i on i.Id = l.ItemId where i.SerialNumber = '$PROBE_TAG');
delete from FineLedgerEntries where FineAccountId in (
  select a.Id from FineAccounts a join Members m on m.Id = a.MemberId where m.Email = '$PROBE_EMAIL');
delete from FineAccounts where MemberId in (select Id from Members where Email = '$PROBE_EMAIL');
delete from Loans where ItemId in (select Id from InventoryItems where SerialNumber = '$PROBE_TAG');
delete from InventoryItems where SerialNumber = '$PROBE_TAG';
delete from Tools where Model = '$PROBE_TAG';
delete from Manufacturers where Name = '$PROBE_TAG';
delete from Members where Email = '$PROBE_EMAIL';
commit;
SQL
}

cleanup() {
  docker rm -f "$PROBE_CONTAINER" >/dev/null 2>&1 || true
  cleanup_probe || true
}
trap cleanup EXIT

if [ -n "$PW" ]; then
  cleanup_probe || true

  admin_sql >/dev/null <<SQL || fail "$S_ACCRUED: could not insert the probe rows"
begin;
insert into Members (FirstName, MiddleName, LastName, Age, Address, Email, PhoneNumber, Status, IsVerified, CommunityId)
values ('Fine', 'Ledger', 'Probe', 40, 'Probe street 1', '$PROBE_EMAIL', '000', 0, true, 1);
insert into Manufacturers (Name, CommunityId) values ('$PROBE_TAG', 1);
insert into Tools (Model, Description, ManufacturerId, ToolType, AmortizationRate, CommunityId)
select '$PROBE_TAG', 'probe', Id, 0, 0, 1 from Manufacturers where Name = '$PROBE_TAG';
insert into InventoryItems (ToolId, OriginalOwnerId, InitialAcquisitionDate, SerialNumber, Status, Condition, CommunityId)
select t.Id, m.Id, now(), '$PROBE_TAG', 0, 0, 1 from Tools t, Members m
where t.Model = '$PROBE_TAG' and m.Email = '$PROBE_EMAIL';
insert into Loans (MemberId, CheckoutDate, DueDate, ItemId, Status, ReturnedDate, FineAccrued, CommunityId)
select m.Id, '2026-11-10 09:00:00', '2026-11-15 09:00:00', i.Id, 2, '2026-11-20 10:00:00', 7.77, 1
from Members m, InventoryItems i where m.Email = '$PROBE_EMAIL' and i.SerialNumber = '$PROBE_TAG';
insert into Loans (MemberId, CheckoutDate, DueDate, ItemId, Status, ReturnedDate, FineAccrued, CommunityId)
select m.Id, '2026-11-20 09:00:00', '2026-11-30 12:00:00', i.Id, 0, NULL, 2.50, 1
from Members m, InventoryItems i where m.Email = '$PROBE_EMAIL' and i.SerialNumber = '$PROBE_TAG';
insert into Loans (MemberId, CheckoutDate, DueDate, ItemId, Status, ReturnedDate, FineAccrued, CommunityId)
select m.Id, '2026-11-10 09:00:00', '2026-11-15 09:00:00', i.Id, 2, '2026-11-14 10:00:00', 0, 1
from Members m, InventoryItems i where m.Email = '$PROBE_EMAIL' and i.SerialNumber = '$PROBE_TAG';
commit;
SQL

  ids="$(admin_sql <<SQL
select m.Id || '|' || (select l.Id from Loans l where l.MemberId = m.Id and l.FineAccrued = 7.77)
  || '|' || (select l.Id from Loans l where l.MemberId = m.Id and l.FineAccrued = 2.50)
  || '|' || (select l.Id from Loans l where l.MemberId = m.Id and l.FineAccrued = 0)
from Members m where m.Email = '$PROBE_EMAIL';
SQL
)"
  IFS='|' read -r MEMBER LOAN_A LOAN_B LOAN_C <<< "$ids"
  if [ -z "${MEMBER:-}" ] || [ -z "${LOAN_A:-}" ] || [ -z "${LOAN_B:-}" ] || [ -z "${LOAN_C:-}" ]; then
    fail "$S_ACCRUED: probe member or loans are missing: $ids"
    MEMBER=""
  fi
fi

if [ -n "${MEMBER:-}" ]; then
  out="$(run_script)"; rc=$?
  [ $rc -eq 0 ] || fail "$S_ACCRUED: first run exited with $rc: $out"

  acc="$(admin_sql <<SQL
select count(*) || '|' || coalesce(min(trim(Currency)), '') from FineAccounts where MemberId = $MEMBER and CommunityId = 1;
SQL
)"
  [ "$acc" = "1|EUR" ] || fail "$S_ACCRUED: member has FineAccounts $acc, want one row with EUR"

  entry_a="$(admin_sql <<SQL
select count(*) || '|' || coalesce(min(Kind)::text, '') || '|' || coalesce(min(Amount)::text, '') || '|'
  || coalesce(min(to_char(RecordedAt, 'YYYY-MM-DD HH24:MI:SS')), '')
from FineLedgerEntries where LoanId = $LOAN_A;
SQL
)"
  [ "$entry_a" = "1|1|7.77|2026-11-20 10:00:00" ] \
    || fail "$S_ACCRUED: returned loan has entries $entry_a, want one Accrued entry of 7.77 on 2026-11-20 10:00:00"

  entry_b="$(admin_sql <<SQL
select count(*) || '|' || coalesce(min(Kind)::text, '') || '|' || coalesce(min(Amount)::text, '') || '|'
  || coalesce(min(to_char(RecordedAt, 'YYYY-MM-DD HH24:MI:SS')), '')
from FineLedgerEntries where LoanId = $LOAN_B;
SQL
)"
  [ "$entry_b" = "1|1|2.50|2026-11-30 12:00:00" ] \
    || fail "$S_ACCRUED: loan not returned has entries $entry_b, want one Accrued entry of 2.50 on its due date 2026-11-30 12:00:00"

  zero="$(admin_sql <<SQL
select count(*) from FineLedgerEntries where LoanId = $LOAN_C;
SQL
)"
  [ "$zero" = "0" ] || fail "$S_NOFINE: loan with FineAccrued 0 has $zero ledger entries"

  counts_sql="select (select count(*) from FineAccounts) || '|' || (select count(*) from FineLedgerEntries);"
  before="$(admin_sql <<SQL
$counts_sql
SQL
)"
  out="$(run_script)"; rc=$?
  [ $rc -eq 0 ] || fail "$S_SECOND: second run exited with $rc: $out"
  after="$(admin_sql <<SQL
$counts_sql
SQL
)"
  [ "$before" = "$after" ] || fail "$S_SECOND: row counts changed from $before to $after"

  out="$(role_sql 2>&1 <<SQL
begin;
select count(*) from FineAccounts;
select count(*) from FineLedgerEntries;
insert into FineAccounts (MemberId, CommunityId, Currency) values ($MEMBER, 999, 'EUR');
update FineAccounts set Currency = 'EUR' where MemberId = $MEMBER and CommunityId = 999;
insert into FineLedgerEntries (FineAccountId, Kind, Amount, LoanId, Reason, RecordedAt)
select Id, 2, 1.00, NULL, 'role probe', now() from FineAccounts where MemberId = $MEMBER and CommunityId = 999;
update FineLedgerEntries set Reason = 'role probe 2' where Reason = 'role probe';
delete from FineLedgerEntries where Reason = 'role probe 2';
delete from FineAccounts where MemberId = $MEMBER and CommunityId = 999;
select nextval('fineaccounts_id_seq');
select nextval('fineledgerentries_id_seq');
rollback;
SQL
)"; rc=$?
  [ $rc -eq 0 ] || fail "$S_ROLE: $ROLE cannot read, insert, update, delete or use the sequences: $out"
fi

IMAGE="$(sed -n 's/^ *image: *//p' "$ROOT/docker-compose.yml" | grep '^postgres:' | head -n1)"
[ -n "$IMAGE" ] || fail "$S_NOROLE: docker-compose.yml names no postgres image"

if [ -n "$IMAGE" ]; then
  if ! docker run -d --name "$PROBE_CONTAINER" -e POSTGRES_PASSWORD=probe "$IMAGE" >/dev/null 2>&1; then
    fail "$S_NOROLE: could not start a PostgreSQL container from $IMAGE"
  else
    ready=0
    for _ in $(seq 1 120); do
      if [ "$(docker logs "$PROBE_CONTAINER" 2>&1 | grep -c 'database system is ready to accept connections')" -ge 2 ]; then
        ready=1
        break
      fi
      sleep 1
    done
    if [ $ready -ne 1 ]; then
      fail "$S_NOROLE: the PostgreSQL container did not start"
    else
      docker exec "$PROBE_CONTAINER" psql -v ON_ERROR_STOP=1 -q -U postgres -d postgres \
        -c "create database $DB" >/dev/null 2>&1 \
        || fail "$S_NOROLE: could not create database $DB in the probe container"
      docker exec -i "$PROBE_CONTAINER" psql -v ON_ERROR_STOP=1 -q -U postgres -d postgres \
        < "$ROOT/infra/02-tool-library.sql" >/dev/null 2>&1 \
        || fail "$S_NOROLE: could not load infra/02-tool-library.sql into the probe container"
      roles="$(docker exec "$PROBE_CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres -Atq \
        -c "select count(*) from pg_roles where rolname = '$ROLE'" 2>/dev/null)"
      [ "$roles" = "0" ] || fail "$S_NOROLE: the probe container already has the role $ROLE"
      out="$(docker exec -i "$PROBE_CONTAINER" psql -v ON_ERROR_STOP=1 -q -U postgres -d postgres \
        < "$ROOT/infra/$SCRIPT" 2>&1)"; rc=$?
      [ $rc -eq 0 ] || fail "$S_NOROLE: the script exited with $rc without the role: $out"
      tables="$(docker exec "$PROBE_CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d "$DB" -Atq \
        -c "select to_regclass('FineAccounts') is not null and to_regclass('FineLedgerEntries') is not null" 2>/dev/null)"
      [ "$tables" = "t" ] || fail "$S_NOROLE: the script did not create both tables: $tables"
    fi
  fi
fi

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: fine ledger database checks (5 scenarios with the stack and 1 with a throwaway PostgreSQL container)"
