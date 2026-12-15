#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

exec python3 -I - "$ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
failures = []
passed = []
SCRIPT = "infra/34-tool-library-fine-accounts.sql"
ROLE = "tsqr_tool_lib_app"


def read(rel):
    try:
        with open(os.path.join(root, rel), encoding="utf-8") as f:
            return f.read()
    except OSError:
        return None


def scenario(name):
    def deco(fn):
        before = len(failures)
        try:
            fn()
        except Exception as exc:
            failures.append(f"{name}: {exc!r}")
        if len(failures) == before:
            passed.append(name)
        return fn
    return deco


def check(name, cond, msg):
    if not cond:
        failures.append(f"{name}: {msg}")


def strip_comments(text):
    return re.sub(r"--[^\n]*", "", text)


sql = read(SCRIPT)
body = strip_comments(sql or "")
statements = [s.strip() for s in body.split(";")]
compose = read("docker-compose.yml")
readme = read("README.md")


def table_block(table):
    m = re.search(r"CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+" + table + r"\s*\((.*?)\)\s*;", body, re.S | re.I)
    return m.group(1) if m else ""


def has_column(block, col):
    return re.search(r"^\s*" + col + r"\s+\S", block, re.M) is not None


def has_fk(block, col, target):
    inline = r"^\s*" + col + r"\s+[^\n]*REFERENCES\s+" + target + r"\s*\(\s*Id\s*\)"
    table_level = r"FOREIGN\s+KEY\s*\(\s*" + col + r"\s*\)\s*REFERENCES\s+" + target + r"\s*\(\s*Id\s*\)"
    return re.search(inline, block, re.M | re.I) is not None or re.search(table_level, block, re.I) is not None


def grant_facts(text):
    privs_on_tables = set()
    privs_on_seqs = set()
    for privs, objs, role in re.findall(r"\bGRANT\s+(.*?)\s+ON\s+(.*?)\s+TO\s+(\w+)\s*;", text, re.S | re.I):
        if role.lower() != ROLE:
            continue
        names = {n.lower() for n in re.findall(r"\w+", objs)}
        found = {p.upper() for p in re.findall(r"\w+", privs)}
        if {"fineaccounts", "fineledgerentries"} <= names:
            privs_on_tables |= found
        if {"fineaccounts_id_seq", "fineledgerentries_id_seq"} <= names:
            privs_on_seqs |= found
    return privs_on_tables, privs_on_seqs


GUARD = r"IF\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+pg_roles\s+WHERE\s+rolname\s*=\s*'tsqr_tool_lib_app'\s*\)\s*THEN(.*?)END\s+IF\s*;"


@scenario("The script defines the two tables and their indexes")
def _():
    n = "The script defines the two tables and their indexes"
    check(n, sql is not None, f"{SCRIPT} missing")
    check(n, re.search(r"\\connect\s+tsqr_tool_library\b", body), "script does not connect to tsqr_tool_library")

    accounts = table_block("FineAccounts")
    check(n, bool(accounts), "script does not create FineAccounts")
    for col in ("Id", "MemberId", "CommunityId"):
        check(n, has_column(accounts, col), f"FineAccounts has no column {col}")
    check(n, re.search(r"^\s*Currency\s+CHAR\(3\)", accounts, re.M | re.I),
          "FineAccounts has no column Currency CHAR(3)")
    check(n, has_fk(accounts, "MemberId", "Members"), "FineAccounts.MemberId has no foreign key to Members(Id)")
    check(n, re.search(r"UNIQUE\s*\(\s*CommunityId\s*,\s*MemberId\s*\)", accounts, re.I),
          "FineAccounts has no unique key on (CommunityId, MemberId)")

    entries = table_block("FineLedgerEntries")
    check(n, bool(entries), "script does not create FineLedgerEntries")
    for col in ("Id", "FineAccountId", "Kind", "Amount", "LoanId", "Reason", "RecordedBy", "RecordedAt"):
        check(n, has_column(entries, col), f"FineLedgerEntries has no column {col}")
    check(n, has_fk(entries, "FineAccountId", "FineAccounts"),
          "FineLedgerEntries.FineAccountId has no foreign key to FineAccounts(Id)")
    check(n, has_fk(entries, "LoanId", "Loans"), "FineLedgerEntries.LoanId has no foreign key to Loans(Id)")
    check(n, re.search(r"CHECK\s*\(\s*Kind\s+BETWEEN\s+1\s+AND\s+3\s*\)", entries, re.I)
          or re.search(r"CHECK\s*\(\s*Kind\s*>=\s*1\s+AND\s+Kind\s*<=\s*3\s*\)", entries, re.I),
          "Kind is not limited to 1 to 3")
    check(n, re.search(r"CHECK\s*\(\s*Amount\s*>\s*0\s*\)", entries, re.I), "Amount is not checked to be above 0")

    check(n, re.search(r"CREATE\s+UNIQUE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+\w+\s+ON\s+FineLedgerEntries\s*\(\s*LoanId\s*\)\s*WHERE\s+Kind\s*=\s*1\s*;",
                       body, re.I),
          "no unique partial index on FineLedgerEntries (LoanId) where Kind = 1")
    check(n, re.search(r"CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+\w+\s+ON\s+FineLedgerEntries\s*\(\s*FineAccountId\s*\)\s*;",
                       body, re.I),
          "no index on FineLedgerEntries (FineAccountId)")
    creates = re.findall(r"\bCREATE\s+(?:UNIQUE\s+)?(?:TABLE|INDEX)\b[^;]*", body, re.I)
    check(n, len(creates) >= 4, "script creates fewer than four tables and indexes")
    for stmt in creates:
        check(n, re.match(r"CREATE\s+(?:UNIQUE\s+)?(?:TABLE|INDEX)\s+IF\s+NOT\s+EXISTS\b", stmt, re.I),
              f"CREATE without IF NOT EXISTS: {stmt.strip()[:60]}")


@scenario("The script only adds objects and rows")
def _():
    n = "The script only adds objects and rows"
    check(n, sql is not None, f"{SCRIPT} missing")
    check(n, not re.search(r"\bDROP\b", body, re.I), "script contains DROP")
    check(n, not re.search(r"\bTRUNCATE\b", body, re.I), "script contains TRUNCATE")
    check(n, not re.search(r"\bDELETE\s+FROM\b", body, re.I), "script contains DELETE FROM")
    inserts = 0
    for s in statements:
        if re.search(r"\bINSERT\s+INTO\b", s, re.I):
            inserts += 1
            check(n, re.search(r"ON\s+CONFLICT\s*(\([^)]*\)\s*)?DO\s+NOTHING\s*$", s, re.I),
                  "INSERT does not end with ON CONFLICT ... DO NOTHING")
    check(n, inserts >= 1, "script has no INSERT statement")


@scenario("The grant to the service role is guarded")
def _():
    n = "The grant to the service role is guarded"
    check(n, sql is not None, f"{SCRIPT} missing")
    guard = re.search(GUARD, body, re.S | re.I)
    check(n, guard is not None, "no block that runs only when tsqr_tool_lib_app exists in pg_roles")
    guarded = guard.group(1) if guard else ""
    outside = re.sub(GUARD, "", body, flags=re.S | re.I)
    check(n, not re.search(r"\bGRANT\b[^;]*\b" + ROLE + r"\b", outside, re.I),
          "a grant to tsqr_tool_lib_app runs outside the pg_roles guard")
    tables, seqs = grant_facts(guarded)
    check(n, {"SELECT", "INSERT", "UPDATE", "DELETE"} <= tables,
          f"grant on FineAccounts and FineLedgerEntries to {ROLE} is missing SELECT, INSERT, UPDATE or DELETE")
    check(n, {"USAGE", "SELECT"} <= seqs,
          f"grant on the id sequences to {ROLE} is missing USAGE or SELECT")


@scenario("The script is mounted and documented")
def _():
    n = "The script is mounted and documented"
    check(n, re.search(r"\./infra/34-tool-library-fine-accounts\.sql:/docker-entrypoint-initdb\.d/34-tool-library-fine-accounts\.sql",
                       compose or ""),
          "docker-compose.yml does not mount infra/34-tool-library-fine-accounts.sql into /docker-entrypoint-initdb.d/")
    m = re.search(r"Upgrading an existing database volume(.*?)(?=^## )", readme or "", re.S | re.M)
    section = m.group(1) if m else ""
    check(n, bool(section), "README has no upgrade section")
    a = section.find("33-soup-kitchen-volunteer-subject.sql")
    b = section.find("34-tool-library-fine-accounts.sql")
    check(n, b >= 0, "README upgrade steps do not list 34-tool-library-fine-accounts.sql")
    check(n, a >= 0 and b > a, "README does not list 34-tool-library-fine-accounts.sql after 33-soup-kitchen-volunteer-subject.sql")


if failures:
    for f in failures:
        print("FAIL: " + f, file=sys.stderr)
    sys.exit(1)
print("PASS: fine ledger checks (" + str(len(passed)) + " scenarios)")
PY
