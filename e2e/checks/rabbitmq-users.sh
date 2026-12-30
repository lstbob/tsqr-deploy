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

python3 -I - "$ROOT" "$WORK" <<'PY'
import os
import re
import subprocess
import sys

import yaml

root, work = sys.argv[1], sys.argv[2]
failures = []

USERS = ["tsqr-tool-lib", "tsqr-autheo", "tsqr-identity", "tsqr-communities"]
VARS = {
    "tsqr-tool-lib": "RABBITMQ_TOOL_LIB_PASSWORD",
    "tsqr-autheo": "RABBITMQ_AUTHEO_PASSWORD",
    "tsqr-identity": "RABBITMQ_IDENTITY_PASSWORD",
    "tsqr-communities": "RABBITMQ_COMMUNITIES_PASSWORD",
}
OWNERS = {
    "UserEmailChanged": "tsqr-identity",
    "UserNameChanged": "tsqr-identity",
    "UserRegistered": "tsqr-identity",
    "AccountConfirmed": "tsqr-autheo",
    "UserEmailChangeRejected": "tsqr-autheo",
    "tool-library.pickup-due-reminder": "tsqr-tool-lib",
    "tool-library.return-reminder": "tsqr-tool-lib",
    "MemberJoinedCommunity": "tsqr-communities",
    "MemberLeftCommunity": "tsqr-communities",
}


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


def env_of(service):
    env = service.get("environment") or {}
    if isinstance(env, list):
        env = dict(e.split("=", 1) for e in env if "=" in e)
    return {k: str(v) for k, v in env.items()}


def parse_users():
    table = {}
    text = read("rabbitmq/users.conf")
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        parts = s.split()
        if len(parts) != 5:
            fail(f"REQ-2: users.conf line does not have five fields (user, variable, write, read, consumes): {s}")
            continue
        table[parts[0]] = {"var": parts[1], "write": parts[2], "read": parts[3], "consumes": parts[4]}
    return table


table = parse_users()

# Only the owner of an event may publish its routing key (REQ-1, REQ-9)
if sorted(table) != sorted(USERS):
    fail(f"REQ-1: users.conf has users {sorted(table)}, expected {sorted(USERS)}")
for key, owner in OWNERS.items():
    allowed = sorted(u for u, row in table.items() if re.search(row["write"], key))
    if allowed != [owner]:
        fail(f"REQ-9: routing key '{key}' is allowed for {allowed}, expected only {owner}")

# No look-alike routing key
for u, row in table.items():
    w = row["write"]
    if not (w.startswith("^") and w.endswith("$")):
        fail(f"REQ-9: write pattern of {u} is not anchored: {w}")
    if "{" in w or "}" in w:
        fail(f"REQ-9: write pattern of {u} contains a curly brace: {w}")
    for key in ["UserEmailChangedX", "xUserEmailChanged", "#", "*", ""]:
        if u == "tsqr-communities":
            continue
        if re.search(w, key):
            fail(f"REQ-9: {u} may publish look-alike key '{key}'")

comm = table.get("tsqr-communities")
if comm:
    if comm["write"] != r"^(MemberJoinedCommunity|MemberLeftCommunity)$":
        fail(f"REQ-2: tsqr-communities write pattern is {comm['write']}")
    for key in ["MemberJoinedCommunityX", "xMemberLeftCommunity", "MemberJoinedCommunity.x", "#", "*", "", "UserEmailChanged", "AccountConfirmed", "tool-library.return-reminder"]:
        if re.search(comm["write"], key):
            fail(f"REQ-2: tsqr-communities may publish look-alike key '{key}'")

# Scenario: The user list names the events that the Tool Library consumes
tool_lib = table.get("tsqr-tool-lib") or {}
if sorted(tool_lib.get("consumes", "").split(",")) != ["UserNameChanged", "UserRegistered"]:
    fail(f"#280: tsqr-tool-lib consumes '{tool_lib.get('consumes')}', expected UserNameChanged,UserRegistered")
if tool_lib:
    tl_write = tool_lib["write"]
    for key in ["tool-library.pickup-due-reminder", "tool-library.return-reminder"]:
        if not re.search(tl_write, key):
            fail(f"#280: the write pattern of tsqr-tool-lib does not allow '{key}'")
    for key in ["UserRegistered", "UserNameChanged", "xtool-library.reminder", "tool-libraryX"]:
        if re.search(tl_write, key):
            fail(f"#280: the write pattern of tsqr-tool-lib allows '{key}', only tool-library. keys are allowed")

# Consumed routing keys (REQ-2, REQ-3)
for u, row in table.items():
    c = row["consumes"]
    if u == "tsqr-communities":
        if c != "-":
            fail(f"REQ-1: {u} consumes '{c}', expected '-'")
    elif c == "-" or not re.fullmatch(r"[A-Za-z][A-Za-z0-9.\-]*(,[A-Za-z][A-Za-z0-9.\-]*)*", c):
        fail(f"REQ-2: {u} has no comma-separated consumed routing keys: '{c}'")

# Scenario: The README names the events that the Tool Library receives
tool_readme = read("README.md")
m = re.search(r"^#{1,4} RabbitMQ users.*?(?=^#{1,4} |\Z)", tool_readme, re.M | re.S)
rabbit_section = m.group(0) if m else ""
tl_row = None
for line in rabbit_section.splitlines():
    if line.startswith("|"):
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if cells and cells[0] == "`tsqr-tool-lib`":
            tl_row = cells
if tl_row is None:
    fail("#280: the 'RabbitMQ users' table of README.md has no row for tsqr-tool-lib")
else:
    received = tl_row[-1]
    for event in ["UserNameChanged", "UserRegistered"]:
        if f"`{event}`" not in received:
            fail(f"#280: README.md does not list {event} as received by tsqr-tool-lib: '{received}'")

# Service users and password variables (REQ-1)
for u in USERS:
    if u in table and table[u]["var"] != VARS[u]:
        fail(f"REQ-1: {u} uses variable {table[u]['var']}, expected {VARS[u]}")

compose = load("docker-compose.yml")
services = compose.get("services") or {}

# Each service connects with its own user (REQ-7, REQ-8)
for svc_name, user in [("tool-lib", "tsqr-tool-lib"), ("autheo", "tsqr-autheo"), ("identity", "tsqr-identity"), ("communities", "tsqr-communities")]:
    env = env_of(services.get(svc_name) or {})
    if env.get("RabbitMq__User") != user:
        fail(f"REQ-7: {svc_name} RabbitMq__User is '{env.get('RabbitMq__User')}', expected {user}")
    var = VARS[user]
    if not re.search(r"\$\{" + var + r"[}:?]", env.get("RabbitMq__Password", "")):
        fail(f"REQ-7: {svc_name} RabbitMq__Password does not come from {var}")
    if env.get("RabbitMq__Host") != "rabbitmq":
        fail(f"REQ-7: {svc_name} RabbitMq__Host is not rabbitmq")
dep = ((services.get("communities") or {}).get("depends_on") or {})
if not isinstance(dep, dict) or (dep.get("rabbitmq") or {}).get("condition") != "service_healthy":
    fail("REQ-10: communities does not depend on rabbitmq with condition service_healthy")
for svc_name, body in services.items():
    if svc_name == "rabbitmq":
        continue
    dumped = yaml.dump(body)
    if re.search(r"RABBITMQ_(USER|PASSWORD)\b", dumped):
        fail(f"REQ-8: service {svc_name} reads RABBITMQ_USER or RABBITMQ_PASSWORD")
for rel in ["docker-compose.yml", "e2e/compose.e2e.yml"]:
    doc = load(rel)
    for svc_name, body in (doc.get("services") or {}).items():
        if svc_name != "rabbitmq" and re.search(r"RABBITMQ_(USER|PASSWORD)\b", yaml.dump(body or {})):
            fail(f"REQ-8: {rel} service {svc_name} reads RABBITMQ_USER or RABBITMQ_PASSWORD")

# The rabbitmq service has the three password variables with a stop on empty (REQ-6)
rmq = services.get("rabbitmq") or {}
renv = env_of(rmq)
for u in USERS:
    v = VARS[u]
    if not re.search(r"\$\{" + v + r":\?", renv.get(v, "")):
        fail(f"REQ-6: rabbitmq {v} does not use ':?' to stop on empty")

# The broker is healthy only after the users are set (REQ-4)
entry = read("rabbitmq/entrypoint.sh")
m = re.search(r"TSQR_RABBITMQ_READY_FILE:-([^}\"']+)\}", entry)
marker = m.group(1) if m else None
if not marker:
    fail("REQ-4: rabbitmq/entrypoint.sh has no default for TSQR_RABBITMQ_READY_FILE")
hc = (rmq.get("healthcheck") or {}).get("test")
hc_text = " ".join(hc) if isinstance(hc, list) else str(hc or "")
if not hc_text:
    fail("REQ-4: rabbitmq has no health check")
if marker and marker not in hc_text:
    fail(f"REQ-4: health check does not test the ready marker {marker}")
if re.search(r"\b(curl|wget)\b", hc_text):
    fail("REQ-4: health check uses curl or wget")
entrypoint = rmq.get("entrypoint")
ep_text = " ".join(entrypoint) if isinstance(entrypoint, list) else str(entrypoint or "")
if "entrypoint.sh" not in ep_text:
    fail("REQ-2: rabbitmq does not start rabbitmq/entrypoint.sh")
if not any(str(v).startswith("./rabbitmq:") for v in rmq.get("volumes") or []):
    fail("REQ-2: rabbitmq does not mount ./rabbitmq")

# .env.example placeholders (REQ-18)
example = read(".env.example")
for u in USERS:
    v = VARS[u]
    lines = re.findall(r"^" + v + r"=(.*)$", example, re.M)
    if len(lines) != 1 or not lines[0].startswith("CHANGE_ME_"):
        fail(f"REQ-18: .env.example {v} is not a single CHANGE_ME_ placeholder")

# ci-prepare.sh writes random values (REQ-19)
vals = {}
for n in ("env1", "env2"):
    p = os.path.join(work, n)
    text = open(p).read() if os.path.isfile(p) else ""
    if not text:
        fail(f"REQ-19: ci-prepare.sh did not write {n}")
    for u in USERS:
        v = VARS[u]
        found = re.findall(r"^" + v + r"=(.*)$", text, re.M)
        val = found[0] if len(found) == 1 else ""
        if not val or val.startswith("CHANGE_ME"):
            fail(f"REQ-19: {n} has no random value for {v}")
        vals[(n, v)] = val
for u in USERS:
    v = VARS[u]
    if vals.get(("env1", v)) == vals.get(("env2", v)):
        fail(f"REQ-19: the two env files have the same value for {v}")

# The services declare nothing (REQ-15)
for svc_name in ("tool-lib", "autheo", "identity", "communities"):
    env = env_of(services.get(svc_name) or {})
    if env.get("RabbitMq__DeclareTopology", "").lower() != "false":
        fail(f"REQ-15: {svc_name} RabbitMq__DeclareTopology is '{env.get('RabbitMq__DeclareTopology')}', expected false")

# Docs (REQ-20)
for rel in ["README.md", "SECURITY.md"]:
    text = read(rel)
    for token in USERS + list(VARS.values()):
        if token not in text:
            fail(f"REQ-14: {rel} does not name {token}")

readme_text = read("README.md")
for token in ["MemberJoinedCommunity", "MemberLeftCommunity"]:
    rows = [l for l in readme_text.splitlines() if "tsqr-communities" in l and token in l]
    if not rows:
        fail(f"REQ-14: README.md has no line for tsqr-communities that lists {token}")

# The README describes the topology and the upgrade step (REQ-17)
readme = read("README.md")
m = re.search(r"^#{1,4} RabbitMQ users.*?(?=^#{1,4} |\Z)", readme, re.M | re.S)
section = m.group(0) if m else ""
if not section:
    fail("REQ-17: README.md has no 'RabbitMQ users' section")
if not (re.search(r"broker\s+declares|declared by the broker|broker-declared", section, re.I)
        and "tsqr.integration-events" in section and re.search(r"dead-letter|\.dlq", section, re.I)
        and re.search(r"passive", section, re.I)):
    fail("REQ-17: README.md does not describe that the broker declares the topology and the services declare passively")
if not (r"^$" in section and r"^tsqr\.integration-events$" in section):
    fail("REQ-17: README.md does not describe the configure and write permissions of a service user")
paragraphs = re.split(r"\n\s*\n", readme)
if not any("rabbitmqdata" in p and re.search(r"recreate|remove|delete", p, re.I) and re.search(r"upgrad|existing", p, re.I)
           for p in paragraphs):
    fail("REQ-17: README.md does not describe the upgrade step for an existing rabbitmqdata volume")

# The security document no longer lists the binding risk as open (REQ-18)
security = read("SECURITY.md")
if re.search(r"^#+ .*Remaining RabbitMQ risk", security, re.M | re.I):
    fail("REQ-18: SECURITY.md still has the section 'Remaining RabbitMQ risk'")
if re.search(r"can still bypass|see 'Remaining RabbitMQ risk'", security, re.I):
    fail("REQ-18: SECURITY.md still says a service user can bypass the routing key limit")

# The feature file is in the feature folder (REQ-19)
if not os.path.isfile(os.path.join(root, "e2e/features/rabbitmq-users.feature")):
    fail("REQ-19: e2e/features/rabbitmq-users.feature does not exist")
if os.path.exists(os.path.join(root, "e2e/features/e2e/features/rabbitmq-users.feature")):
    fail("REQ-19: e2e/features/e2e/features/rabbitmq-users.feature still exists")


# Compose stops when a service password is missing (REQ-6)
def compose_config(env_file):
    return subprocess.run(
        ["docker", "compose", "-f", os.path.join(root, "docker-compose.yml"), "--env-file", env_file, "config", "-q"],
        capture_output=True, text=True, cwd=root,
    )


base = open(os.path.join(work, "env1")).read()
for u in USERS:
    v = VARS[u]
    lines = [l for l in base.splitlines() if not l.startswith(v + "=")]
    for variant, extra in (("empty", [v + "="]), ("unset", [])):
        p = os.path.join(work, f"env-{v}-{variant}")
        with open(p, "w") as h:
            h.write("\n".join(lines + extra) + "\n")
        r = compose_config(p)
        out = r.stdout + r.stderr
        if r.returncode == 0 or v not in out:
            fail(f"REQ-6: docker compose config with {variant} {v} did not stop with an error that names it")
ok = compose_config(os.path.join(work, "env1"))
if ok.returncode != 0:
    fail("REQ-6: docker compose config fails with a complete env file: " + (ok.stdout + ok.stderr).strip()[:300])

if failures:
    for f in failures:
        print(f"FAIL: {f}", file=sys.stderr)
    print("FAIL")
    sys.exit(1)
print("PASS")
PY
