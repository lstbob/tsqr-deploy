#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "FAIL: migrations: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

exec python3 -I - "$ROOT" <<'PY'
import os, re, sys
import yaml

root = sys.argv[1]
failures = []
passed = []
DBS = ["tsqr_tool_library", "tsqr_autheo", "tsqr_support", "tsqr_identity",
       "tsqr_soup_kitchen", "tsqr_communities", "tsqr_learning"]
GATED = ["tool-lib", "autheo", "identity", "support", "soup-kitchen", "communities", "learning"]
NAME = re.compile(r"^[0-9]{4}_[A-Za-z0-9_-]+\.sql$")
FROM_DIGEST = re.compile(r"@sha256:[0-9a-f]{64}")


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


def load_yaml(rel):
    text = read(rel)
    return None if text is None else yaml.safe_load(text)


def compose():
    return (load_yaml("docker-compose.yml") or {}).get("services") or {}


def keys(value):
    if isinstance(value, dict):
        return list(value)
    return [str(v).split("=")[0] for v in (value or [])]


def strip_sql(text):
    text = re.sub(r"--[^\n]*", "", text)
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"\$([A-Za-z_]*)\$.*?\$\1\$", "''", text, flags=re.S)
    return re.sub(r"'(?:[^']|'')*'", "''", text)


def lint_sql(text):
    problems = []
    plain = strip_sql(text)
    for stmt in plain.split(";"):
        s = " ".join(stmt.split())
        if re.search(r"\bCREATE\b", s, re.I) and not re.search(r"\bIF NOT EXISTS\b|\bOR REPLACE\b", s, re.I):
            problems.append(f"CREATE without IF NOT EXISTS or OR REPLACE: {s[:60]}")
        if re.search(r"\bADD COLUMN\b", s, re.I) and not re.search(r"\bADD COLUMN IF NOT EXISTS\b", s, re.I):
            problems.append(f"ADD COLUMN without IF NOT EXISTS: {s[:60]}")
        m = re.match(r"(DROP|TRUNCATE|DELETE)\b", s, re.I) or re.search(r"\b(DELETE)\s+FROM\b", s, re.I)
        if m:
            problems.append(f"forbidden statement {m.group(1).upper()}")
        if re.search(r"\bALTER\b.*\bDROP\b", s, re.I):
            problems.append("forbidden ALTER ... DROP")
    return problems


def sql_files(db):
    d = os.path.join(root, "migrations", db)
    if not os.path.isdir(d):
        return []
    return sorted(f for f in os.listdir(d) if f.endswith(".sql"))


N = "The runner is a DbUp console project with a non-root image"


@scenario(N)
def _():
    csproj = [f for f in (os.listdir(os.path.join(root, "migrate")) if os.path.isdir(os.path.join(root, "migrate")) else []) if f.endswith(".csproj")]
    check(N, len(csproj) == 1, "migrate/ does not hold exactly one .csproj")
    if csproj:
        text = read("migrate/" + csproj[0]) or ""
        check(N, re.search(r"<TargetFramework>\s*net11\.0\s*</TargetFramework>", text), "the project does not target net11.0")
        check(N, re.search(r'<PackageReference\s+Include="dbup-postgresql"', text, re.I), "the project does not reference dbup-postgresql")
    df = read("migrate/Dockerfile")
    check(N, df is not None, "migrate/Dockerfile is missing")
    if df is None:
        return
    lines = [l.strip() for l in df.splitlines() if l.strip() and not l.strip().startswith("#")]
    froms = [l for l in lines if re.match(r"FROM\s", l, re.I)]
    check(N, len(froms) >= 1, "no FROM line")
    for l in froms:
        check(N, FROM_DIGEST.search(l), f"FROM is not pinned by a sha256 digest: {l}")
    last = froms and lines.index(froms[-1])
    users = [l for l in lines[last:] if re.match(r"USER\s", l, re.I)] if froms else []
    check(N, users and re.fullmatch(r"USER\s+\$\{?APP_UID\}?", users[-1], re.I), "the last stage does not end with USER $APP_UID")


N = "The migrate service is a hardened one-shot service on the data network"


@scenario(N)
def _():
    svc = compose().get("migrate")
    check(N, svc is not None, "service migrate is missing")
    if svc is None:
        return
    build = svc.get("build")
    ctx = build.get("context") if isinstance(build, dict) else build
    check(N, ctx in ("./migrate", "migrate", "./migrate/"), f"build context is {ctx!r}")
    check(N, "./migrations:/migrations:ro" in [str(v) for v in svc.get("volumes") or []], "./migrations is not mounted read-only at /migrations")
    check(N, "TSQR_OWNER_PASSWORD" in keys(svc.get("environment")), "TSQR_OWNER_PASSWORD is not passed")
    dep = svc.get("depends_on")
    check(N, isinstance(dep, dict) and (dep.get("postgres") or {}).get("condition") == "service_healthy", "does not depend on postgres with service_healthy")
    check(N, keys(svc.get("networks")) == ["data"], f"networks are {svc.get('networks')!r}")
    check(N, not svc.get("ports"), "publishes a port")
    check(N, svc.get("restart") == "no", f"restart is {svc.get('restart')!r}")
    check(N, str(svc.get("user")) == "1654:1654", f"user is {svc.get('user')!r}")
    check(N, svc.get("read_only") is True, "read_only is not true")
    check(N, "ALL" in [str(c).upper() for c in svc.get("cap_drop") or []], "cap_drop does not contain ALL")
    check(N, "no-new-privileges:true" in [str(c) for c in svc.get("security_opt") or []], "no-new-privileges is not set")
    check(N, svc.get("mem_limit") not in (None, ""), "mem_limit is missing")
    tmpfs = svc.get("tmpfs")
    tmpfs = [tmpfs] if isinstance(tmpfs, str) else (tmpfs or [])
    check(N, any(str(t).split(":")[0] == "/tmp" for t in tmpfs), "no tmpfs at /tmp")


N = "Every database service waits for the migrations"


@scenario(N)
def _():
    services = compose()
    for name in GATED:
        dep = (services.get(name) or {}).get("depends_on")
        ok = isinstance(dep, dict) and (dep.get("migrate") or {}).get("condition") == "service_completed_successfully"
        check(N, ok, f"{name} does not depend on migrate with service_completed_successfully")


N = "The init scripts still build a fresh volume"


@scenario(N)
def _():
    vols = [str(v) for v in (compose().get("postgres") or {}).get("volumes") or []]
    infra = os.path.join(root, "infra")
    files = sorted(f for f in os.listdir(infra) if os.path.isfile(os.path.join(infra, f)))
    check(N, "99-schema-baseline.sh" in files, "infra/99-schema-baseline.sh is missing")
    check(N, files, "infra has no files")
    for f in files:
        want = f"./infra/{f}:/docker-entrypoint-initdb.d/{f}:ro"
        check(N, want in vols, f"{want} is not mounted")


N = "Every migration script is named, new and additive"


@scenario(N)
def _():
    for db in DBS:
        check(N, "0001_comment_schema_versions.sql" in sql_files(db), f"{db} lacks 0001_comment_schema_versions.sql")
        baseline = set((read(f"migrations/{db}/baseline.txt") or "").split("\n"))
        numbers = {}
        for f in sql_files(db):
            check(N, NAME.match(f), f"{db}/{f} does not match NNNN_name.sql")
            check(N, f not in baseline, f"{db}/{f} is listed in baseline.txt")
            numbers.setdefault(f[:4], []).append(f)
            for p in lint_sql(read(f"migrations/{db}/{f}") or ""):
                failures.append(f"{N}: {db}/{f}: {p}")
        for num, fs in numbers.items():
            check(N, len(fs) == 1, f"{db} uses the number {num} twice: {fs}")


N = "The two scripts are new, named and additive"


@scenario(N)
def _():
    baseline = set((read("migrations/tsqr_support/baseline.txt") or "").split("\n"))
    for f in ["0002_ticket_comments.sql", "0003_ticket_audit_fields.sql"]:
        text = read(f"migrations/tsqr_support/{f}")
        check(N, text is not None, f"migrations/tsqr_support/{f} is missing")
        check(N, NAME.match(f), f"{f} does not match NNNN_name.sql")
        check(N, f not in baseline, f"{f} is listed in baseline.txt")
        if text is None:
            continue
        for p in lint_sql(text):
            failures.append(f"{N}: {f}: {p}")
        plain = strip_sql(text)
        check(N, not re.search(r"\b(DROP|TRUNCATE|DELETE)\b", plain, re.I), f"{f} holds DROP, TRUNCATE or DELETE")


N = "The script is new, named and additive"


@scenario(N)
def _():
    f = "0002_member_names.sql"
    text = read(f"migrations/tsqr_tool_library/{f}")
    check(N, text is not None, f"migrations/tsqr_tool_library/{f} is missing")
    check(N, NAME.match(f), f"{f} does not match NNNN_name.sql")
    baseline = set((read("migrations/tsqr_tool_library/baseline.txt") or "").split("\n"))
    check(N, f not in baseline, f"{f} is listed in baseline.txt")
    if text is None:
        return
    for p in lint_sql(text):
        failures.append(f"{N}: {f}: {p}")
    plain = strip_sql(text)
    check(N, re.search(r"\bCREATE\b", plain, re.I), f"{f} holds no CREATE")
    check(N, not re.search(r"\b(DROP|TRUNCATE|DELETE)\b", plain, re.I), f"{f} holds DROP, TRUNCATE or DELETE")


N = "CI applies the migrations to a real Postgres"


@scenario(N)
def _():
    wf = load_yaml(".github/workflows/ci.yml") or {}
    job = (wf.get("jobs") or {}).get("migrations")
    check(N, job is not None, "job migrations is missing")
    if job is None:
        return
    steps = job.get("steps") or []
    runs = [str(s.get("run", "")) for s in steps]
    check(N, any(re.search(r"docker compose.*\bup\b.*\bpostgres\b", r) for r in runs), "no step starts the service postgres")
    check(N, not any(re.search(r"docker compose.*\bup\b.*(--no-recreate|external)", r) for r in runs), "reuses a volume")
    check(N, any("scripts/migrate-twice.sh" in r for r in runs), "no step runs scripts/migrate-twice.sh")
    check(N, any("e2e/checks/migrations-db.sh" in r for r in runs), "no step runs e2e/checks/migrations-db.sh")
    check(N, any(str(s.get("if", "")).strip().strip("${} ") == "always()" and re.search(r"docker compose.*\bdown\b", str(s.get("run", ""))) for s in steps),
          "no always() step runs docker compose down")


N = "The migrations are documented and kept up to date"


@scenario(N)
def _():
    readme = read("README.md") or ""
    check(N, re.search(r"\bmigrate\b", readme), "README does not describe the migrate service")
    check(N, "NNNN_name.sql" in readme and "migrations/<" in readme, "README does not describe how to add a script")
    check(N, re.search(r"(?i)\bmigrations\b.{0,40}\bjob\b|\bjob\b.{0,40}\bmigrations\b", readme), "README does not describe the migrations CI job")
    check(N, re.search(r"(?is)baseline.{0,300}before.{0,40}migrate|before.{0,40}migrate.{0,300}baseline", readme), "README does not say that the baseline step runs before migrate")
    dep = load_yaml(".github/dependabot.yml") or {}
    got = {(u.get("package-ecosystem"), u.get("directory"), u.get("target-branch")) for u in dep.get("updates") or []}
    for eco in ("docker", "nuget"):
        check(N, (eco, "/migrate", "develop") in got, f"dependabot lacks {eco} for /migrate on develop")


if failures:
    for m in failures:
        print("FAIL: " + m, file=sys.stderr)
    sys.exit(1)
print(f"PASS: migrations static checks ({len(passed)} scenarios)")
PY
