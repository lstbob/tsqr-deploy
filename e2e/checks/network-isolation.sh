#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

DEFAULT=0
if [ "$#" -eq 0 ]; then
  DEFAULT=1
  set -- "$ROOT/docker-compose.yml" "$ROOT/e2e/compose.e2e.yml"
fi

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "FAIL: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$ROOT" "$DEFAULT" "$@" <<'PY'
import os
import re
import sys
import yaml

NETWORKS = {"edge", "backend", "data", "admin"}
MEMBERSHIP = {
    "ui": {"edge"},
    "gateway": {"edge", "backend"},
    "support-ui": {"edge", "backend"},
    "postgres": {"data", "admin"},
    "rabbitmq": {"data", "admin"},
    "backup": {"data"},
}
for name in ("tool-lib", "autheo", "identity", "support", "soup-kitchen", "communities", "learning"):
    MEMBERSHIP[name] = {"backend", "data"}


class Loader(yaml.SafeLoader):
    pass


def reset(loader, node):
    return None


def override(loader, node):
    if isinstance(node, yaml.SequenceNode):
        return loader.construct_sequence(node, deep=True)
    if isinstance(node, yaml.MappingNode):
        return loader.construct_mapping(node, deep=True)
    return loader.construct_scalar(node)


Loader.add_constructor("!reset", reset)
Loader.add_constructor("!override", override)

failures = []


def load(path):
    try:
        with open(path) as handle:
            doc = yaml.load(handle, Loader=Loader)
    except Exception:
        failures.append(f"{path}: cannot read compose file")
        return None
    if not isinstance(doc, dict):
        failures.append(f"{path}: cannot read compose file")
        return None
    return doc


def names(value):
    if isinstance(value, dict):
        return set(value)
    if isinstance(value, list):
        return {str(v) for v in value}
    return set()


root, default = sys.argv[1], sys.argv[2] == "1"
docs = [(p, load(p)) for p in sys.argv[3:]]

# REQ-1
for path, doc in docs:
    if doc is None:
        continue
    for svc, body in (doc.get("services") or {}).items():
        for port in (body or {}).get("ports") or []:
            if isinstance(port, dict):
                host = str(port.get("host_ip", ""))
                text = f"{host}:{port.get('published', '')}:{port.get('target', '')}"
            else:
                text = str(port)
            if not text.startswith("127.0.0.1:"):
                failures.append(f"REQ-1: {path}: {svc} publishes port {text} beyond 127.0.0.1")

base = docs[0][1] if docs else None
if base is not None:
    top = base.get("networks")
    top = top if isinstance(top, dict) else {}
    # REQ-2 / REQ-14
    if "tsqr-net" in top:
        failures.append("REQ-14: network tsqr-net exists")
    if set(top) != NETWORKS:
        failures.append(f"REQ-2: networks are {sorted(top)}, expected {sorted(NETWORKS)}")
    # REQ-3
    for name in NETWORKS:
        flag = (top.get(name) or {}).get("internal") is True
        if name == "data" and not flag:
            failures.append("REQ-3: network data is not internal")
        if name != "data" and flag:
            failures.append(f"REQ-3: network {name} is internal")
    # REQ-4 to REQ-9
    services = base.get("services") or {}
    for svc, body in services.items():
        nets = names((body or {}).get("networks"))
        if svc in MEMBERSHIP:
            if nets != MEMBERSHIP[svc]:
                failures.append(f"networks of {svc} are {sorted(nets)}, expected {sorted(MEMBERSHIP[svc])}")
        elif not nets:
            failures.append(f"{svc} is on no network")
        elif nets - NETWORKS:
            failures.append(f"{svc} is on unknown networks {sorted(nets - NETWORKS)}")
    for svc in MEMBERSHIP:
        if svc not in services:
            failures.append(f"service {svc} is missing")

# REQ-13
if default:
    for rel in ("README.md", "SECURITY.md"):
        path = os.path.join(root, rel)
        text = open(path, encoding="utf-8").read() if os.path.isfile(path) else ""
        for net in ("edge", "backend", "data", "admin"):
            if not re.search(r"\b" + net + r"\b", text):
                failures.append(f"REQ-13: {rel} does not name the network {net}")
        if "127.0.0.1" not in text:
            failures.append(f"REQ-13: {rel} does not say that the published ports bind to 127.0.0.1")

if failures:
    for f in failures:
        print(f"FAIL: {f}", file=sys.stderr)
    print("FAIL")
    sys.exit(1)
print("PASS: ports bind to 127.0.0.1 and the networks isolate the services")
PY
