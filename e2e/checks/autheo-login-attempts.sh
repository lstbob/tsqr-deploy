#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

exec python3 -I - "$ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
failures = []
passed = []
SCRIPT = "infra/35-autheo-login-attempts.sql"
ROLE = "tsqr_autheo_app"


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
compose = read("docker-compose.yml")
readme = read("README.md")


def table_block(table):
    m = re.search(r"CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+" + table + r"\s*\((.*?)\)\s*;", body, re.S | re.I)
    return m.group(1) if m else ""


GUARD = r"IF\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+pg_roles\s+WHERE\s+rolname\s*=\s*'tsqr_autheo_app'\s*\)\s*THEN(.*?)END\s+IF\s*;"


@scenario("The script defines the table")
def _():
    n = "The script defines the table"
    check(n, sql is not None, f"{SCRIPT} missing")
    check(n, re.search(r"\\connect\s+tsqr_autheo\b", body), "script does not connect to tsqr_autheo")
    block = table_block("login_attempts")
    check(n, bool(block), "script does not create login_attempts")
    check(n, re.search(r"email_key\s+TEXT\s+PRIMARY\s+KEY", block, re.I), "email_key is not TEXT PRIMARY KEY")
    check(n, re.search(r"failures\s+INTEGER\s+NOT\s+NULL", block, re.I), "failures is not INTEGER NOT NULL")
    check(n, re.search(r"window_start\s+TIMESTAMPTZ\s+NOT\s+NULL", block, re.I),
          "window_start is not TIMESTAMPTZ NOT NULL")
    locked = re.search(r"^\s*locked_until\s+TIMESTAMPTZ[^\n]*", block, re.M | re.I)
    check(n, locked is not None, "locked_until is not a TIMESTAMPTZ column")
    check(n, locked is None or not re.search(r"NOT\s+NULL", locked.group(0), re.I), "locked_until must allow NULL")
    check(n, re.search(r"CHECK\s*\(\s*failures\s*>=\s*0\s*\)", block, re.I), "failures is not checked to be 0 or more")
    creates = re.findall(r"\bCREATE\s+(?:UNIQUE\s+)?(?:TABLE|INDEX)\b[^;]*", body, re.I)
    check(n, len(creates) >= 1, "script creates no table")
    for stmt in creates:
        check(n, re.match(r"CREATE\s+(?:UNIQUE\s+)?(?:TABLE|INDEX)\s+IF\s+NOT\s+EXISTS\b", stmt, re.I),
              f"CREATE without IF NOT EXISTS: {stmt.strip()[:60]}")


@scenario("The script only adds objects")
def _():
    n = "The script only adds objects"
    check(n, sql is not None, f"{SCRIPT} missing")
    check(n, not re.search(r"\bDROP\b", body, re.I), "script contains DROP")
    check(n, not re.search(r"\bTRUNCATE\b", body, re.I), "script contains TRUNCATE")
    check(n, not re.search(r"\bDELETE\s+FROM\b", body, re.I), "script contains DELETE FROM")
    check(n, not re.search(r"\bINSERT\s+INTO\b", body, re.I), "script contains INSERT INTO")
    check(n, not re.search(r"\bUPDATE\s+\w+\s+SET\b", body, re.I), "script contains UPDATE ... SET")


@scenario("The grant to the service role is guarded")
def _():
    n = "The grant to the service role is guarded"
    check(n, sql is not None, f"{SCRIPT} missing")
    guard = re.search(GUARD, body, re.S | re.I)
    check(n, guard is not None, "no block that runs only when tsqr_autheo_app exists in pg_roles")
    guarded = guard.group(1) if guard else ""
    outside = re.sub(GUARD, "", body, flags=re.S | re.I)
    check(n, not re.search(r"\bGRANT\b[^;]*\b" + ROLE + r"\b", outside, re.I),
          "a grant to tsqr_autheo_app runs outside the pg_roles guard")
    privs = set()
    for p, objs in re.findall(r"\bGRANT\s+(.*?)\s+ON\s+(.*?)\s+TO\s+" + ROLE + r"\s*;", guarded, re.S | re.I):
        if "login_attempts" in {w.lower() for w in re.findall(r"\w+", objs)}:
            privs |= {w.upper() for w in re.findall(r"\w+", p)}
    check(n, {"SELECT", "INSERT", "UPDATE", "DELETE"} <= privs,
          f"grant on login_attempts to {ROLE} is missing SELECT, INSERT, UPDATE or DELETE")


@scenario("The script is mounted and documented")
def _():
    n = "The script is mounted and documented"
    check(n, re.search(r"\./infra/35-autheo-login-attempts\.sql:/docker-entrypoint-initdb\.d/35-autheo-login-attempts\.sql",
                       compose or ""),
          "docker-compose.yml does not mount infra/35-autheo-login-attempts.sql into /docker-entrypoint-initdb.d/")
    m = re.search(r"Upgrading an existing database volume(.*?)(?=^## )", readme or "", re.S | re.M)
    section = m.group(1) if m else ""
    check(n, bool(section), "README has no upgrade section")
    a = section.find("34-tool-library-fine-accounts.sql")
    b = section.find("35-autheo-login-attempts.sql")
    check(n, b >= 0, "README upgrade steps do not list 35-autheo-login-attempts.sql")
    check(n, a >= 0 and b > a, "README does not list 35-autheo-login-attempts.sql after 34-tool-library-fine-accounts.sql")


if failures:
    for f in failures:
        print("FAIL: " + f, file=sys.stderr)
    sys.exit(1)
print("PASS: autheo login attempts checks (" + str(len(passed)) + " scenarios)")
PY
