#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

exec python3 -I - "$ROOT" <<'PY'
import os, re, subprocess, sys, tempfile, stat

root = sys.argv[1]
failures = []
passed = []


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


SERVICES = ["TOOL_LIB", "AUTHEO", "IDENTITY", "SUPPORT", "SOUP_KITCHEN", "COMMUNITIES", "LEARNING"]
env_text = read(".env.example") or ""
envs = {}
for line in env_text.splitlines():
    if line.startswith("#") or "=" not in line:
        continue
    k, v = line.split("=", 1)
    envs[k.strip()] = v.strip()


def parse_conn(svc):
    raw = envs.get(f"{svc}_CONNECTION", "")
    return dict(p.split("=", 1) for p in raw.split(";") if "=" in p), raw


conns = {s: parse_conn(s) for s in SERVICES}
users = {s: conns[s][0].get("Username") for s in SERVICES}
dbs = {s: conns[s][0].get("Database") for s in SERVICES}
pwvars = {}
for s in SERVICES:
    m = re.search(r"\$\{(\w+)", conns[s][0].get("Password", ""))
    pwvars[s] = m.group(1) if m else None
all_pwvars = [v for v in pwvars.values() if v]

sql = read("infra/29-service-roles.sql")
sh = read("infra/01-create-dbs.sh")
compose = read("docker-compose.yml")
readme = read("README.md")


def owner_role():
    texts = (sql or "") + "\n" + (sh or "")
    found = set(re.findall(r'ALTER\s+DATABASE\s+\S+\s+OWNER\s+TO\s+"?(\w+)"?', texts, re.I))
    found |= set(re.findall(r'CREATE\s+DATABASE\s+\S+\s+(?:WITH\s+)?OWNER\s*=?\s*"?(\w+)"?', texts, re.I))
    return found


def q(name):
    return r'"?' + re.escape(name) + r'"?'


@scenario("Every connection string names its own role")
def _():
    n = "Every connection string names its own role"
    pg = envs.get("POSTGRES_USER")
    for s in SERVICES:
        check(n, bool(users[s]), f"{s}_CONNECTION has no Username")
        check(n, users[s] != pg, f"{s}_CONNECTION uses POSTGRES_USER {pg}")
    vals = [u for u in users.values() if u]
    check(n, len(set(vals)) == len(vals), "two services share a Username")


@scenario("The init script creates the roles from environment variables")
def _():
    n = "The init script creates the roles from environment variables"
    check(n, sh is not None, "infra/01-create-dbs.sh missing")
    for s in SERVICES:
        check(n, bool(pwvars[s]), f"{s}_CONNECTION password is not a variable reference")
    check(n, len(set(all_pwvars)) == len(all_pwvars), "services share a password variable")
    body = sh or ""
    check(n, re.search(r"CREATE\s+ROLE", body, re.I) and re.search(r"\bLOGIN\b", body, re.I),
          "script creates no login role")
    for s in SERVICES:
        u = users[s]
        check(n, bool(u) and (u in body or "$" in body), f"script does not handle role of {s}")
        if pwvars[s]:
            check(n, pwvars[s] in body, f"script does not read {pwvars[s]}")
    m = re.search(r"^  postgres:\n(.*?)(?=^  \S)", compose or "", re.S | re.M)
    pg_block = m.group(1) if m else ""
    for v in all_pwvars:
        check(n, v in pg_block, f"postgres service does not receive {v}")

    for target in all_pwvars:
        with tempfile.TemporaryDirectory() as d:
            stub = os.path.join(d, "psql")
            with open(stub, "w") as f:
                f.write("#!/bin/sh\ncat >/dev/null\nexit 0\n")
            os.chmod(stub, 0o755)
            env = {"PATH": d + os.pathsep + os.environ["PATH"], "POSTGRES_USER": "tsqr", "POSTGRES_PASSWORD": "x"}
            for v in all_pwvars:
                env[v] = "" if v == target else "secret-" + v
            for extra in ("TSQR_OWNER_PASSWORD",):
                env.setdefault(extra, "secret-" + extra)
            r = subprocess.run(["bash", os.path.join(root, "infra/01-create-dbs.sh")], env=env,
                               capture_output=True, text=True, stdin=subprocess.DEVNULL)
            check(n, r.returncode != 0, f"script exits 0 with empty {target}")
            check(n, target in (r.stdout + r.stderr), f"message does not name {target}")


@scenario("Connect rights are limited to the owning role")
def _():
    n = "Connect rights are limited to the owning role"
    check(n, sql is not None, "infra/29-service-roles.sql missing")
    body = sql or ""
    owners = owner_role()
    for s in SERVICES:
        db, role = dbs[s], users[s]
        if not db or not role:
            failures.append(f"{n}: {s} has no database or role")
            continue
        check(n, re.search(r"REVOKE\s+(?:ALL|CONNECT)[^;]*ON\s+DATABASE\s+" + q(db) + r"\s+FROM\s+PUBLIC", body, re.I),
              f"CONNECT not revoked from PUBLIC on {db}")
        grants = re.findall(r"GRANT\s+([^;]*?)\s+ON\s+DATABASE\s+" + q(db) + r"\s+TO\s+([^;]+);", body, re.I)
        granted = set()
        for priv, targets in grants:
            if re.search(r"CONNECT|ALL", priv, re.I):
                granted |= {t.strip().strip('"') for t in targets.split(",")}
        check(n, role in granted, f"CONNECT on {db} not granted to {role}")
        others = {users[o] for o in SERVICES if o != s}
        check(n, not (granted & others), f"CONNECT on {db} granted to another service role")
        check(n, "PUBLIC" not in granted, f"CONNECT on {db} granted to PUBLIC")


@scenario("The owner role is separate from the service roles")
def _():
    n = "The owner role is separate from the service roles"
    owners = owner_role()
    check(n, len(owners) == 1, f"expected exactly one owner role, found {sorted(owners)}")
    check(n, "tsqr" not in owners and envs.get("POSTGRES_USER") not in owners, "owner is POSTGRES_USER")
    owner = next(iter(owners)) if owners else None
    body = (sql or "")
    for s in SERVICES:
        if owner:
            check(n, re.search(r"ALTER\s+DATABASE\s+" + q(dbs[s]) + r"\s+OWNER\s+TO\s+" + q(owner), body, re.I)
                  or re.search(r"CREATE\s+DATABASE\s+\S*" + re.escape(dbs[s]) + r"\S*\s+(?:WITH\s+)?OWNER", (sh or ""), re.I),
                  f"{dbs[s]} is not owned by {owner}")
            check(n, owner not in conns[s][1], f"{s}_CONNECTION uses the owner role")
            check(n, users[s] != owner, f"{s} role is the owner role")


@scenario("Service roles get data rights and no DDL rights")
def _():
    n = "Service roles get data rights and no DDL rights"
    body = sql or ""
    check(n, sql is not None, "infra/29-service-roles.sql missing")
    check(n, re.search(r"GRANT\s+SELECT\s*,\s*INSERT\s*,\s*UPDATE\s*,\s*DELETE\s+ON\s+ALL\s+TABLES\s+IN\s+SCHEMA", body, re.I),
          "no SELECT, INSERT, UPDATE, DELETE on all tables")
    check(n, re.search(r"GRANT\s+[^;]*USAGE[^;]*ON\s+ALL\s+SEQUENCES\s+IN\s+SCHEMA", body, re.I),
          "no USAGE on all sequences")
    check(n, re.search(r"ALTER\s+DEFAULT\s+PRIVILEGES[^;]*GRANT[^;]*ON\s+TABLES", body, re.I),
          "no default privileges for tables")
    check(n, re.search(r"ALTER\s+DEFAULT\s+PRIVILEGES[^;]*GRANT[^;]*ON\s+SEQUENCES", body, re.I),
          "no default privileges for sequences")
    for s in SERVICES:
        role = users[s]
        if role:
            check(n, role in body, f"{role} not mentioned")
    for stmt in re.findall(r"GRANT\s+[^;]*;", body, re.I):
        if re.search(r"\bON\s+(SCHEMA|DATABASE)\b", stmt, re.I) and re.search(r"\b(CREATE|ALL)\b", stmt, re.I):
            for role in users.values():
                check(n, not (role and role in stmt), f"service role gets CREATE/ALL: {stmt.strip()[:80]}")


@scenario("The new SQL file is mounted and documented")
def _():
    n = "The new SQL file is mounted and documented"
    check(n, re.search(r"\./infra/29-service-roles\.sql:/docker-entrypoint-initdb\.d/29-service-roles\.sql", compose or ""),
          "docker-compose.yml does not mount infra/29-service-roles.sql")
    m = re.search(r"Upgrading an existing database volume(.*?)(?=^## )", readme or "", re.S | re.M)
    section = m.group(1) if m else ""
    check(n, bool(section), "README has no upgrade section")
    a, b = section.find("01-create-dbs.sh"), section.find("29-service-roles.sql")
    check(n, b >= 0, "README upgrade steps do not list 29-service-roles.sql")
    check(n, a >= 0 and b > a, "README does not list 29-service-roles.sql after 01-create-dbs.sh")


if failures:
    for f in failures:
        print("FAIL: " + f, file=sys.stderr)
    sys.exit(1)
print("PASS: service role checks (" + str(len(passed)) + " scenarios)")
PY
