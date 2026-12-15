#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if ! python3 -I -c 'import yaml' 2>/dev/null; then
  echo "FAIL: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

bash "$ROOT/e2e/checks/compose-hardening.sh" > "$WORK/hardening.txt" 2>&1

python3 -I - "$ROOT" "$WORK" <<'PY'
import datetime
import os
import re
import subprocess
import sys
import time

import yaml

root, work = sys.argv[1], sys.argv[2]
failures = []


def fail(msg):
    failures.append(msg)


def read(rel):
    p = os.path.join(root, rel)
    if not os.path.isfile(p):
        fail(f"{rel} is missing")
        return ""
    with open(p, encoding="utf-8") as h:
        return h.read()


class Loader(yaml.SafeLoader):
    pass


def _tagged(loader, suffix, node):
    if isinstance(node, yaml.SequenceNode):
        value = loader.construct_sequence(node, deep=True)
    elif isinstance(node, yaml.MappingNode):
        value = loader.construct_mapping(node, deep=True)
    else:
        value = loader.construct_scalar(node)
    if suffix == "reset":
        return [] if isinstance(node, yaml.SequenceNode) else None
    return value


Loader.add_multi_constructor("!", _tagged)


def load(rel):
    text = read(rel)
    return (yaml.load(text, Loader=Loader) or {}) if text else {}


def section(text, title, level=2):
    m = re.search(r"^" + "#" * level + r"\s+" + re.escape(title) + r"\s*$", text, re.M)
    if not m:
        return None
    rest = text[m.end():]
    nxt = re.search(r"^#{1," + str(level) + r"}\s", rest, re.M)
    return rest[: nxt.start()] if nxt else rest


def paragraphs(text):
    return re.split(r"\n\s*\n", text)


compose = load("docker-compose.yml")
e2e = load("e2e/compose.e2e.yml")
services = compose.get("services") or {}
svc = services.get("backup")
if svc is None:
    fail("REQ-1: docker-compose.yml has no service backup")
    svc = {}
pg = services.get("postgres") or {}

# REQ-1 / REQ-2 / REQ-4
if not svc.get("image") or svc.get("image") != pg.get("image"):
    fail(f"REQ-1: backup image '{svc.get('image')}' is not the postgres image '{pg.get('image')}'")
nets = svc.get("networks") or []
if "data" not in (nets if isinstance(nets, (list, dict)) else []):
    fail("REQ-1: backup is not on the network data")
vols = [str(v) for v in svc.get("volumes") or []]
if not any(v.split(":")[0] == "pgbackups" for v in vols):
    fail("REQ-2: backup does not mount the named volume pgbackups")
if any(v.split(":")[0] == "pgdata" for v in vols):
    fail("REQ-2: backup mounts pgdata")
top = compose.get("volumes") or {}
if "pgbackups" not in top:
    fail("REQ-2: volume pgbackups is not declared at the top level")
if "pgdata" not in top:
    fail("REQ-2: volume pgdata is not declared")
dep = svc.get("depends_on") or {}
if not isinstance(dep, dict) or (dep.get("postgres") or {}).get("condition") != "service_healthy":
    fail("REQ-4: backup does not wait for postgres with service_healthy")

# REQ-3
if "PASS" not in open(os.path.join(work, "hardening.txt")).read():
    fail("REQ-3: compose-hardening.sh does not print PASS")
if not re.match(r"^[1-9]\d*(:\d+)?$", str(svc.get("user", ""))):
    fail("REQ-3: backup has no non-root user")
if svc.get("read_only") is not True:
    fail("REQ-3: backup root filesystem is not read-only")
if "ALL" not in [str(c).upper() for c in svc.get("cap_drop") or []]:
    fail("REQ-3: backup does not drop all capabilities")
if svc.get("cap_add"):
    fail("REQ-3: backup adds capabilities")
if "no-new-privileges:true" not in [str(s) for s in svc.get("security_opt") or []]:
    fail("REQ-3: backup lacks no-new-privileges:true")
if not svc.get("mem_limit"):
    fail("REQ-3: backup has no memory limit")
if svc.get("restart") != "unless-stopped":
    fail("REQ-3: backup restart policy is not unless-stopped")
tm = svc.get("tmpfs") or []
if isinstance(tm, str):
    tm = [tm]
if not any(str(t).split(":")[0] == "/tmp" for t in tm):
    fail("REQ-3: backup has no tmpfs at /tmp")

# REQ-5 / REQ-6
env = svc.get("environment") or {}
if isinstance(env, list):
    env = dict(e.split("=", 1) for e in env if "=" in e)
if not re.search(r"\$\{POSTGRES_USER[}:?-]", str(env.get("PGUSER", ""))):
    fail("REQ-5: PGUSER is not read from POSTGRES_USER")
if not re.search(r"\$\{POSTGRES_PASSWORD[}:?-]", str(env.get("PGPASSWORD", ""))):
    fail("REQ-5: PGPASSWORD is not read from POSTGRES_PASSWORD")
if "${BACKUP_INTERVAL_SECONDS:-86400}" not in str(env.get("BACKUP_INTERVAL_SECONDS", "")):
    fail("REQ-6: default 86400 for BACKUP_INTERVAL_SECONDS is missing")
if "${BACKUP_RETENTION_COUNT:-7}" not in str(env.get("BACKUP_RETENTION_COUNT", "")):
    fail("REQ-6: default 7 for BACKUP_RETENTION_COUNT is missing")

# REQ-20
example = read(".env.example")
for var in ("BACKUP_INTERVAL_SECONDS", "BACKUP_RETENTION_COUNT"):
    if not re.search(r"^" + var + r"=\d+\s*$", example, re.M):
        fail(f"REQ-20: .env.example has no line {var}=<number>")

# REQ-19
for rel in ("docker-compose.yml", "e2e/compose.e2e.yml", ".env.example", "README.md", "scripts/db-backup.sh"):
    p = os.path.join(root, rel)
    if not os.path.isfile(p):
        if rel == "scripts/db-backup.sh":
            fail(f"REQ-19: {rel} is missing")
        continue
    for line in open(p, encoding="utf-8").read().splitlines():
        m = re.search(r"PGPASSWORD\s*[=:]\s*[\"']?([^\s\"'`|;]*)", line)
        if not m:
            continue
        v = m.group(1)
        if v == "" or v.startswith(("$", "<", "CHANGE_ME_", "...", "{")):
            continue
        fail(f"REQ-19: {rel} holds a literal PGPASSWORD: {line.strip()}")

# REQ-17
o = (e2e.get("services") or {}).get("backup")
if o is None:
    fail("REQ-17: compose.e2e.yml has no backup override")
else:
    if "container_name" not in o or o["container_name"] is not None:
        fail("REQ-17: compose.e2e.yml does not reset backup container_name")
    blk = re.search(r"^  backup:\n((?:    .*\n?)*)", read("e2e/compose.e2e.yml"), re.M)
    if "container_name: !reset" not in (blk.group(1) if blk else ""):
        fail("REQ-17: backup override lacks container_name: !reset")
    for key in ("user", "read_only", "cap_drop", "security_opt", "mem_limit", "tmpfs", "restart", "healthcheck"):
        if key in o:
            fail(f"REQ-3: compose.e2e.yml changes hardening key {key} of backup")

# REQ-12 (compose side)
test = (svc.get("healthcheck") or {}).get("test")
test_s = " ".join(test) if isinstance(test, list) else str(test or "")
if "db-backup.sh" not in test_s or "--check" not in test_s:
    fail("REQ-12: backup health check does not run db-backup.sh --check")
if re.search(r"\b(curl|wget)\b", test_s):
    fail("REQ-12: backup health check uses curl or wget")

# REQ-13 / REQ-14
readme = read("README.md")
bk = section(readme, "Backup and restore")
if bk is None:
    fail("REQ-13: README.md has no section 'Backup and restore'")
    bk = ""
else:
    for needle in ("docker compose down", "docker volume rm", "pgdata", "pg_restore", "docker compose up"):
        if needle not in bk:
            fail(f"REQ-13: runbook lacks '{needle}'")
    pos = [bk.find("docker compose down"), bk.find("docker volume rm"), bk.find("docker compose up"),
           bk.find("pg_restore"), bk.rfind("docker compose up")]
    if all(i >= 0 for i in pos) and not (pos[0] < pos[1] < pos[2] < pos[3] < pos[4]):
        fail("REQ-13: runbook steps are not in the order down, volume rm, up postgres, pg_restore, up")
    if not any("down -v" in p and "pgbackups" in p for p in paragraphs(bk)):
        fail("REQ-13: runbook does not warn that 'docker compose down -v' deletes pgbackups")
    m = re.search(r"^#{2,6}\s+Restore test\s*$", bk, re.M)
    if not m:
        fail("REQ-14: section has no 'Restore test' record")
    else:
        rest = bk[m.end():]
        n = re.search(r"^#{1,6}\s", rest, re.M)
        rt = rest[: n.start()] if n else rest
        d = re.search(r"\b(\d{4})-(\d{2})-(\d{2})\b", rt)
        ok = False
        if d:
            try:
                datetime.date(int(d.group(1)), int(d.group(2)), int(d.group(3)))
                ok = True
            except ValueError:
                pass
        if not ok:
            fail("REQ-14: Restore test record has no valid date YYYY-MM-DD")
        if not re.search(r"(?i)result", rt):
            fail("REQ-14: Restore test record has no result")
stopping = section(readme, "Stopping") or ""
if not any("down -v" in p and "pgbackups" in p for p in paragraphs(stopping)) \
        and not re.search(r"down -v[^\n]*pgbackups|pgbackups[^\n]*down -v", stopping):
    fail("REQ-13: README 'Stopping' does not warn that down -v deletes pgbackups")

# REQ-18
sec = read("SECURITY.md")
if not any("pgbackups" in p and "pgdata" in p and re.search(r"full copy", p, re.I)
           and re.search(r"sensitive", p, re.I) and re.search(r"same", p, re.I)
           for p in paragraphs(sec)):
    fail("REQ-18: SECURITY.md lacks a paragraph that says pgbackups holds a full copy of the sensitive data and needs the same protection as pgdata")

# Script behaviour with fake psql and pg_dump
script = os.path.join(root, "scripts", "db-backup.sh")
bindir = os.path.join(work, "bin")
os.makedirs(bindir)
with open(os.path.join(bindir, "psql"), "w") as h:
    h.write('#!/usr/bin/env bash\nprintf \'%s\\n\' "$*" >> "$FAKE_PSQL_LOG"\nprintf \'%s\\n\' $FAKE_DBS\n')
with open(os.path.join(bindir, "pg_dump"), "w") as h:
    h.write(
        '#!/usr/bin/env bash\n'
        'printf \'%s\\n\' "$*" >> "$FAKE_PGDUMP_LOG"\n'
        'out=""; db=""\n'
        'while [ $# -gt 0 ]; do case "$1" in -f) out="$2"; shift;; -d) db="$2"; shift;; esac; shift; done\n'
        'if [ "$db" = "${FAKE_FAIL_DB:-}" ]; then echo "pg_dump: boom" >&2; exit 1; fi\n'
        'printf \'PGDMP fake %s\\n\' "$db" > "$out"\n'
    )
for n in ("psql", "pg_dump"):
    os.chmod(os.path.join(bindir, n), 0o755)

counter = [0]
STAMP = re.compile(r"^[0-9]{8}T[0-9]{6}Z$")
OLD = ["20200101T000000Z", "20200102T000000Z", "20200103T000000Z"]


def run(args, extra_env=None, sets=(), files=(), timeout=30):
    counter[0] += 1
    d = os.path.join(work, f"run{counter[0]}")
    bdir = os.path.join(d, "backups")
    os.makedirs(bdir)
    for s in sets:
        os.makedirs(os.path.join(bdir, s))
        open(os.path.join(bdir, s, "x.dump"), "w").write(s)
    for f in files:
        open(os.path.join(bdir, f), "w").write("keep")
    env = dict(os.environ)
    env.update({
        "PATH": bindir + os.pathsep + env["PATH"],
        "BACKUP_DIR": bdir,
        "FAKE_DBS": "tsqr_autheo tsqr_support",
        "FAKE_PSQL_LOG": os.path.join(d, "psql.log"),
        "FAKE_PGDUMP_LOG": os.path.join(d, "pgdump.log"),
        "PGPASSWORD": "secret-pw-123",
        "BACKUP_INTERVAL_SECONDS": "86400",
        "BACKUP_RETENTION_COUNT": "7",
    })
    env.pop("FAKE_FAIL_DB", None)
    env.update(extra_env or {})
    open(env["FAKE_PSQL_LOG"], "a").close()
    open(env["FAKE_PGDUMP_LOG"], "a").close()
    try:
        p = subprocess.run(["bash", script] + args, env=env, capture_output=True, text=True, timeout=timeout)
        rc, out = p.returncode, p.stdout + p.stderr
    except subprocess.TimeoutExpired:
        rc, out = 124, ""
    dumps = open(env["FAKE_PGDUMP_LOG"]).read().splitlines()
    return rc, out, bdir, dumps, open(env["FAKE_PSQL_LOG"]).read()


def check(args, bdir, interval="100"):
    return subprocess.run(["bash", script, "--check"], capture_output=True, text=True,
                          env={**os.environ, "BACKUP_DIR": bdir, "BACKUP_INTERVAL_SECONDS": interval,
                               "PATH": bindir + os.pathsep + os.environ["PATH"]}).returncode


if not os.path.isfile(script):
    fail("REQ-7: scripts/db-backup.sh is missing")
else:
    # REQ-7
    rc, out, bdir, dumps, psql_log = run(["--once"])
    if rc != 0:
        fail(f"REQ-7: --once exits {rc}: {out.strip()}")
    entries = os.listdir(bdir)
    stamped = [e for e in entries if STAMP.match(e) and os.path.isdir(os.path.join(bdir, e))]
    if len(stamped) != 1:
        fail(f"REQ-7: expected one UTC-stamped set, found {entries}")
    else:
        files = sorted(os.listdir(os.path.join(bdir, stamped[0])))
        if files != ["tsqr_autheo.dump", "tsqr_support.dump"]:
            fail(f"REQ-7: set holds {files}")
        now = datetime.datetime.now(datetime.timezone.utc)
        try:
            t = datetime.datetime.strptime(stamped[0], "%Y%m%dT%H%M%SZ").replace(tzinfo=datetime.timezone.utc)
            if abs((now - t).total_seconds()) > 120:
                fail(f"REQ-7: set name {stamped[0]} is not the UTC time now")
        except ValueError:
            pass
    if len(dumps) != 2 or not all(re.search(r"(^|\s)-Fc(\s|$)", c) for c in dumps):
        fail(f"REQ-7: pg_dump calls are not two calls with -Fc: {dumps}")
    if any(re.search(r"-d\s+(postgres|template\d)\b", c) for c in dumps):
        fail("REQ-7: postgres or a template database was dumped")
    if "datistemplate" not in psql_log or "postgres" not in psql_log:
        fail("REQ-7: the database list query does not exclude templates and postgres")
    if "secret-pw-123" in out:
        fail("REQ-7: output prints the password")
    if not os.path.isfile(os.path.join(bdir, ".last-success")):
        fail("REQ-12: .last-success is not written after a successful set")

    # REQ-8
    rc, out, bdir, dumps, _ = run(["--once"], {"BACKUP_RETENTION_COUNT": "3"}, sets=OLD,
                                  files=["notes.txt", "other-folder.txt"])
    left = sorted(e for e in os.listdir(bdir) if STAMP.match(e))
    if rc != 0:
        fail(f"REQ-8: retention run exits {rc}: {out.strip()}")
    if len(left) != 3 or OLD[0] in left or OLD[1] not in left or OLD[2] not in left:
        fail(f"REQ-8: retention left {left}")
    if not os.path.isfile(os.path.join(bdir, "notes.txt")) or not os.path.isfile(os.path.join(bdir, "other-folder.txt")):
        fail("REQ-8: retention deleted an entry that is not a set")

    # REQ-9
    rc, out, bdir, dumps, _ = run(["--once"], {"BACKUP_RETENTION_COUNT": "3", "FAKE_FAIL_DB": "tsqr_support"}, sets=OLD)
    left = sorted(os.listdir(bdir))
    if rc == 0:
        fail("REQ-9: a failed dump exits 0")
    if [e for e in left if not e.startswith(".")] != OLD:
        fail(f"REQ-9: backup folder holds {left} after a failed dump")
    if any(e.startswith(".partial-") for e in left):
        fail("REQ-9: a .partial-* folder remains")
    if ".last-success" in left:
        fail("REQ-9: .last-success is written after a failed dump")

    # REQ-10
    for var, val in (("BACKUP_RETENTION_COUNT", "0"), ("BACKUP_RETENTION_COUNT", "abc"),
                     ("BACKUP_INTERVAL_SECONDS", "-5"), ("BACKUP_INTERVAL_SECONDS", "1.5")):
        rc, out, bdir, dumps, _ = run(["--once"], {var: val})
        if rc == 0:
            fail(f"REQ-10: {var}={val} exits 0")
        if dumps:
            fail(f"REQ-10: pg_dump is called with {var}={val}")

    # REQ-11
    rc, out, bdir, dumps, _ = run([], {"BACKUP_INTERVAL_SECONDS": "60"}, timeout=3)
    if rc != 124:
        fail(f"REQ-11: loop mode ended with code {rc} instead of running on")
    if len(dumps) != 2 or not [e for e in os.listdir(bdir) if STAMP.match(e)]:
        fail(f"REQ-11: loop mode did not run exactly one backup at start: {dumps}")
    rc, out, bdir, dumps, _ = run([], {"BACKUP_INTERVAL_SECONDS": "1", "BACKUP_RETENTION_COUNT": "3", "FAKE_FAIL_DB": "tsqr_support"}, timeout=4, sets=OLD)
    if rc != 124:
        fail(f"REQ-11: a failed backup ended the loop with code {rc}")
    if len(dumps) < 4:
        fail(f"REQ-11: the loop did not repeat after a failed backup ({len(dumps)} pg_dump calls)")
    left = sorted(os.listdir(bdir))
    if [e for e in left if not e.startswith(".")] != OLD:
        fail(f"REQ-11: loop mode with failing dumps left {left} instead of the old sets")
    if any(e.startswith(".partial-") for e in left):
        fail("REQ-11: loop mode with failing dumps left a .partial-* folder")
    if ".last-success" in left:
        fail("REQ-11: loop mode with failing dumps wrote .last-success")

    # REQ-12
    for age, want in ((150, 0), (250, 1)):
        d = os.path.join(work, f"chk{age}")
        os.makedirs(d)
        f = os.path.join(d, ".last-success")
        open(f, "w").close()
        t = time.time() - age
        os.utime(f, (t, t))
        rc = check(["--check"], d)
        if rc != want:
            fail(f"REQ-12: --check with a .last-success of {age}s exits {rc}, want {want}")
    d = os.path.join(work, "chk-none")
    os.makedirs(d)
    if check(["--check"], d) != 1:
        fail("REQ-12: --check without .last-success does not exit 1")

if failures:
    for f in failures:
        print(f"FAIL: {f}", file=sys.stderr)
    sys.exit(1)
PY
rc=$?
if [ $rc -eq 0 ]; then
  echo "PASS"
else
  echo "FAIL"
fi
exit $rc
