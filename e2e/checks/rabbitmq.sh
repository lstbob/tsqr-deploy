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

mkdir -p "$WORK/stack/tsqr-deploy"
cp "$ROOT/.env.example" "$WORK/stack/tsqr-deploy/.env.example"
for repo in tsqr-autheo tsqr-identity tsqr-tool-lib tsqr-support tsqr-soup-kitchen tsqr-communities tsqr-learning tsqr-gateway; do
  mkdir -p "$WORK/stack/$repo"
done
bash "$ROOT/e2e/ci-prepare.sh" "$WORK/stack" "$WORK/env1" >/dev/null 2>&1
bash "$ROOT/e2e/ci-prepare.sh" "$WORK/stack" "$WORK/env2" >/dev/null 2>&1

HARDENING="$(bash "$ROOT/e2e/checks/compose-hardening.sh" 2>&1)"
echo "$HARDENING" > "$WORK/hardening.txt"

COMMITTED="$WORK/committed.txt"
(cd "$ROOT" && git ls-files -co --exclude-standard 2>/dev/null) > "$COMMITTED"

python3 -I - "$ROOT" "$WORK" <<'PY'
import os
import re
import subprocess
import sys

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


compose = load("docker-compose.yml")
e2e = load("e2e/compose.e2e.yml")
svc = (compose.get("services") or {}).get("rabbitmq")
if svc is None:
    fail("REQ-1: docker-compose.yml has no service rabbitmq")
    svc = {}

# REQ-1
nets = svc.get("networks") or []
if "data" not in (nets if isinstance(nets, (list, dict)) else []):
    fail("REQ-1: rabbitmq is not on data")
image = str(svc.get("image", ""))
ref = image.split("@", 1)[0]
tag = ref.rsplit(":", 1)[1] if ":" in ref.rsplit("/", 1)[-1] else ""
if not tag.endswith("-management"):
    fail(f"REQ-1: image tag '{tag}' does not end with -management")
if tag in ("latest", "management") or re.fullmatch(r"\d+(-management)?", tag) or not re.match(r"\d+\.\d+", tag):
    fail(f"REQ-1: image tag '{tag}' is not pinned")

# REQ-2
vols = [str(v) for v in svc.get("volumes") or []]
if "rabbitmqdata:/var/lib/rabbitmq" not in vols:
    fail("REQ-2: rabbitmqdata is not mounted at /var/lib/rabbitmq")
if "rabbitmqdata" not in (compose.get("volumes") or {}):
    fail("REQ-2: volume rabbitmqdata is not declared at the top level")

# REQ-3 / REQ-19
env = svc.get("environment") or {}
if isinstance(env, list):
    env = dict(e.split("=", 1) for e in env if "=" in e)
user = str(env.get("RABBITMQ_DEFAULT_USER", ""))
pw = str(env.get("RABBITMQ_DEFAULT_PASS", ""))
if not re.search(r"\$\{RABBITMQ_USER[}:-]", user):
    fail("REQ-3: default user is not read from RABBITMQ_USER")
if not re.search(r"\$\{RABBITMQ_PASSWORD[}:?]", pw):
    fail("REQ-3: default password is not read from RABBITMQ_PASSWORD")
if not re.search(r"\$\{RABBITMQ_PASSWORD:\?", pw):
    fail("REQ-19: RABBITMQ_PASSWORD reference does not use ':?' to stop on empty")

# REQ-4
example = read(".env.example")
m = re.search(r"^RABBITMQ_PASSWORD=(.*)$", example, re.M)
if not m or not m.group(1).startswith("CHANGE_ME_"):
    fail("REQ-4: .env.example RABBITMQ_PASSWORD is not a CHANGE_ME_ placeholder")
if not re.search(r"^RABBITMQ_USER=\S+", example, re.M):
    fail("REQ-4: .env.example has no RABBITMQ_USER")

# REQ-5
raw_compose = read("docker-compose.yml")
for line in raw_compose.splitlines():
    if "RABBITMQ" in line.upper() and re.search(r"(PASS|PASSWORD)", line.upper()):
        val = line.split(":", 1)[1].strip() if ":" in line else ""
        if val and not val.startswith(("${", "#")) and not val.startswith('"${'):
            fail(f"REQ-5: docker-compose.yml has a literal RabbitMQ password: {line.strip()}")
files = open(os.path.join(work, "committed.txt")).read().split()
for rel in files:
    p = os.path.join(root, rel)
    if rel == ".env.example" or rel.startswith(("e2e/checks/rabbitmq", "e2e/features/", "specs/")) or not os.path.isfile(p) or rel.startswith(".git/"):
        continue
    try:
        text = open(p, encoding="utf-8").read()
    except Exception:
        continue
    for line in text.splitlines():
        m = re.search(r"RABBITMQ_(?:DEFAULT_)?PASS(?:WORD)?\s*[=:]\s*[\"']?([^\s\"'`|]+)", line)
        if not m:
            continue
        v = m.group(1)
        if v.startswith(("$", "<", "CHANGE_ME_", "...", "{")) or v in ("...", "x", "xxx"):
            continue
        fail(f"REQ-5: {rel} holds a RabbitMQ password: {line.strip()}")

# REQ-6
readme, sec = read("README.md"), read("SECURITY.md")
for needle in ("rabbitmq", "RABBITMQ_USER", "RABBITMQ_PASSWORD"):
    if needle not in readme:
        fail(f"REQ-6: README.md lacks {needle}")
for needle in ("RABBITMQ_USER", "RABBITMQ_PASSWORD"):
    if needle not in sec:
        fail(f"REQ-6: SECURITY.md lacks {needle}")

# REQ-7
hc = svc.get("healthcheck")
if not hc or not hc.get("test"):
    fail("REQ-7: rabbitmq has no health check")
elif re.search(r"\b(curl|wget)\b", str(hc.get("test"))):
    fail("REQ-7: health check uses curl or wget")

# REQ-8 / REQ-9
ports = [str(p) for p in svc.get("ports") or []]
if not any(re.fullmatch(r"127\.0\.0\.1:\d+:15672", p) or p.startswith("127.0.0.1:15672:15672") for p in ports):
    fail("REQ-8: port 15672 is not published on 127.0.0.1")
for p in ports:
    if "15672" in p and not p.startswith("127.0.0.1:"):
        fail(f"REQ-8: management port published beyond loopback: {p}")
    if re.search(r"(^|:)5672(/|$)", p):
        fail(f"REQ-9: AMQP port published: {p}")

# REQ-10
hard = open(os.path.join(work, "hardening.txt")).read()
if "PASS" not in hard:
    fail("REQ-10: compose-hardening.sh does not print PASS")
user_v = str(svc.get("user", ""))
if not re.match(r"^[1-9]\d*(:\d+)?$", user_v):
    fail("REQ-10: rabbitmq has no non-root user")
if svc.get("read_only") is not True:
    fail("REQ-10: rabbitmq root filesystem is not read-only")
if "ALL" not in [str(c).upper() for c in svc.get("cap_drop") or []]:
    fail("REQ-10: rabbitmq does not drop all capabilities")
if "no-new-privileges:true" not in [str(s) for s in svc.get("security_opt") or []]:
    fail("REQ-10: rabbitmq lacks no-new-privileges:true")
if not svc.get("mem_limit"):
    fail("REQ-10: rabbitmq has no memory limit")
if svc.get("restart") != "unless-stopped":
    fail("REQ-10: rabbitmq restart policy is not unless-stopped")
tm = svc.get("tmpfs") or []
if isinstance(tm, str):
    tm = [tm]
if not any(str(t).split(":")[0] == "/tmp" for t in tm):
    fail("REQ-10: rabbitmq has no tmpfs at /tmp")

# REQ-13
pws = []
for n in ("env1", "env2"):
    t = read_path = os.path.join(work, n)
    text = open(t).read() if os.path.isfile(t) else ""
    m = re.search(r"^RABBITMQ_PASSWORD=(.*)$", text, re.M)
    v = m.group(1) if m else ""
    if not v or v.startswith("CHANGE_ME_"):
        fail(f"REQ-13: ci-prepare.sh wrote no random RABBITMQ_PASSWORD into {n}")
    pws.append(v)
if pws[0] and pws[0] == pws[1]:
    fail("REQ-13: two ci-prepare.sh runs wrote the same RABBITMQ_PASSWORD")

# REQ-14
up = read("e2e/stack-up.sh")
m = re.search(r"^SERVICES=\(([^)]*)\)", up, re.M)
if not m or "rabbitmq" not in m.group(1).split():
    fail("REQ-14: stack-up.sh SERVICES does not contain rabbitmq")

# REQ-15 / REQ-16
o = (e2e.get("services") or {}).get("rabbitmq")
if o is None:
    fail("REQ-15: compose.e2e.yml has no rabbitmq override")
else:
    if "ports" not in o or o["ports"] not in ([], None):
        fail("REQ-15: compose.e2e.yml does not reset rabbitmq ports")
    if "container_name" not in o or o["container_name"] is not None:
        fail("REQ-16: compose.e2e.yml does not reset rabbitmq container_name")
    raw = read("e2e/compose.e2e.yml")
    blk = re.search(r"^  rabbitmq:\n((?:    .*\n?)*)", raw, re.M)
    b = blk.group(1) if blk else ""
    if "container_name: !reset" not in b or "ports: !reset" not in b:
        fail("REQ-15: rabbitmq override lacks !reset for ports or container_name")

# REQ-17 / REQ-18
wf = load(".github/workflows/dotnet-ci.yml")
on = wf.get("on", wf.get(True)) or {}
inputs = ((on.get("workflow_call") or {}).get("inputs")) or {}
pi = inputs.get("pack-directory")
if pi is None:
    fail("REQ-17: dotnet-ci.yml has no input pack-directory")
else:
    if pi.get("required") not in (False, None):
        fail("REQ-17: pack-directory is required")
    if pi.get("default") not in ("", None):
        fail("REQ-17: pack-directory default is not empty")
job = (wf.get("jobs") or {}).get("build-test") or {}
if "needs" in job or "if" in job:
    fail("REQ-17: build-test has needs or if")
steps = job.get("steps") or []
pack = [s for s in steps if "dotnet pack" in str(s.get("run", ""))]
if not pack:
    fail("REQ-17: build-test has no dotnet pack step")
else:
    s = pack[0]
    cond = str(s.get("if", ""))
    if "pack-directory" not in cond:
        fail("REQ-17: pack step is not guarded by inputs.pack-directory")
    r = str(s.get("run", ""))
    if "*.csproj" not in r:
        fail("REQ-17: pack step does not find *.csproj")
    if "pack-directory" not in r and "PACK_DIR" not in r.upper() and "env" not in s:
        fail("REQ-17: pack step does not use pack-directory")
    if not re.search(r"nupkg", r) or not re.search(r"exit\s+1", r):
        fail("REQ-18: pack step does not fail when no package is produced")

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
