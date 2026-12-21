#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

exec python3 -I - "$ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
failures = []
passed = []
DBS = ["tsqr_tool_library", "tsqr_autheo", "tsqr_support", "tsqr_identity",
       "tsqr_soup_kitchen", "tsqr_communities", "tsqr_learning"]
BASELINE = "99-schema-baseline.sh"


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
    return re.sub(r"(?m)(^|\s)(--|#)[^\n]*", r"\1", text)


def infra_files():
    d = os.path.join(root, "infra")
    return sorted(f for f in os.listdir(d) if os.path.isfile(os.path.join(d, f)))


def expected_manifest(db):
    names = {"01-create-dbs.sh"}
    for f in infra_files():
        if f == BASELINE:
            continue
        text = read("infra/" + f) or ""
        for m in re.finditer(r"\\connect\s+(\w+)|--dbname[=\s]+(\w+)", text):
            if (m.group(1) or m.group(2)) == db:
                names.add(f)
    return sorted(names)


def manifest(db):
    text = read(f"migrations/{db}/baseline.txt")
    return None if text is None else text.split("\n")


N = "The ADR chooses DbUp"


@scenario(N)
def _():
    adr = read("docs/adr/0001-migration-runner.md")
    check(N, adr is not None, "docs/adr/0001-migration-runner.md is missing")
    if adr is None:
        return
    check(N, "DbUp" in adr, "the ADR does not name DbUp")
    check(N, "FluentMigrator" in adr, "the ADR does not name FluentMigrator")
    check(N, re.search(r"(?i)because|reason|rejected", adr) is not None,
          "the ADR states no reason")
    check(N, re.search(r"(?i)(choose|chosen|decision|accepted)", adr) is not None,
          "the ADR states no decision")


N = "Every database has a manifest of the legacy init scripts"


@scenario(N)
def _():
    listed = set()
    for db in DBS:
        lines = manifest(db)
        check(N, lines is not None, f"migrations/{db}/baseline.txt is missing")
        if lines is None:
            continue
        if lines and lines[-1] == "":
            lines = lines[:-1]
        want = expected_manifest(db)
        check(N, lines == want, f"{db}: baseline.txt is {lines}, want {want}")
        check(N, lines == sorted(lines, key=lambda s: s.encode()),
              f"{db}: baseline.txt is not in C-locale order")
        for name in lines:
            check(N, os.path.isfile(os.path.join(root, "infra", name)),
                  f"{db}: {name} is not a file in infra")
        listed.update(lines)
    for f in infra_files():
        if f != BASELINE:
            check(N, f in listed, f"infra/{f} is in no baseline.txt")


N = "The baseline script and the manifests are mounted"


@scenario(N)
def _():
    compose = read("docker-compose.yml") or ""
    m = re.search(r"(?ms)^  postgres:\n(.*?)(?=^  \S|\Z)", compose)
    check(N, m is not None, "docker-compose.yml has no postgres service")
    block = m.group(1) if m else ""
    check(N, re.search(
        r"-\s*[\"']?\./infra/99-schema-baseline\.sh:/docker-entrypoint-initdb\.d/99-schema-baseline\.sh:ro[\"']?\s*$",
        block, re.M) is not None, "99-schema-baseline.sh is not mounted read-only")
    check(N, re.search(r"-\s*[\"']?\./migrations:/migrations:ro[\"']?\s*$", block, re.M) is not None,
          "./migrations is not mounted read-only at /migrations")


N = "The baseline script only adds"


@scenario(N)
def _():
    raw = read("infra/" + BASELINE)
    check(N, raw is not None, f"infra/{BASELINE} is missing")
    if raw is None:
        return
    body = strip_comments(raw)
    for m in re.finditer(r"(?i)\bCREATE\s+(?:UNIQUE\s+)?(?:TABLE|INDEX|SEQUENCE|SCHEMA|EXTENSION|VIEW)\b(.{0,40})", body, re.S):
        check(N, re.match(r"\s+IF\s+NOT\s+EXISTS\b", m.group(1), re.I) is not None,
              f"CREATE without IF NOT EXISTS: {m.group(0)[:60]!r}")
    check(N, re.search(r"(?i)\bCREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\b", body) is not None,
          "the script creates no table with IF NOT EXISTS")
    inserts = list(re.finditer(r"(?i)\bINSERT\s+INTO\b([^;]*)", body))
    check(N, len(inserts) > 0, "the script has no INSERT statement")
    for m in inserts:
        check(N, re.search(r"(?i)ON\s+CONFLICT\b[^;]*\bDO\s+NOTHING\b", m.group(1)) is not None,
              f"INSERT without ON CONFLICT DO NOTHING: {m.group(0)[:60]!r}")
    for word in ("DROP", "TRUNCATE", "DELETE", "UPDATE"):
        check(N, re.search(r"(?i)\b" + word + r"\b", body) is None,
              f"the script has a {word} statement")


N = "The README documents the baseline step"


@scenario(N)
def _():
    readme = read("README.md") or ""
    m = re.search(r"(?ms)^## Upgrading an existing database volume\n(.*?)(?=^## |\Z)", readme)
    check(N, m is not None, "README.md has no upgrade section")
    sec = m.group(1) if m else ""
    last = sec.rfind("41-autheo-community-membership.sql")
    pos = sec.find("99-schema-baseline.sh")
    check(N, pos >= 0, "the upgrade section does not run 99-schema-baseline.sh")
    check(N, last >= 0 and pos > last, "99-schema-baseline.sh does not come after the retrofit scripts")
    check(N, "docs/adr/0001-migration-runner.md" in sec, "the upgrade section does not refer to the ADR")


if failures:
    for message in failures:
        print(f"FAIL: {message}", file=sys.stderr)
    sys.exit(1)
print(f"PASS: schema baseline checks ({len(passed)} scenarios)")
PY
