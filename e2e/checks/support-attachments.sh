#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if ! python3 -I -c 'import yaml' 2>/dev/null; then
  echo "FAIL: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
fi

python3 -I - "$ROOT" "$ROOT/e2e/checks/compose-hardening.sh" <<'PY'
import os
import re
import subprocess
import sys

import yaml

root, hardening_script = sys.argv[1], sys.argv[2]
failures = []

VOLUME = "supportattachments"
TARGET = "/var/lib/tsqr-support/attachments"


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


def parse_mount(entry):
    if isinstance(entry, dict):
        source = str(entry.get("source", ""))
        target = str(entry.get("target", ""))
        read_only = entry.get("read_only") is True or str(entry.get("read_only")).lower() == "true"
        bind = str(entry.get("type", "")) == "bind"
    else:
        parts = str(entry).split(":")
        source = parts[0]
        target = parts[1] if len(parts) > 1 else ""
        options = [o.strip() for o in ":".join(parts[2:]).split(",")] if len(parts) > 2 else []
        read_only = "ro" in options
        bind = False
    if source.startswith(("/", ".", "~", "$")) or "/" in source:
        bind = True
    return {"source": source, "target": target, "read_only": read_only, "bind": bind}


compose = load("docker-compose.yml")
svc = (compose.get("services") or {}).get("support")
if svc is None:
    fail("REQ-1: docker-compose.yml has no service support")
    svc = {}

# REQ-1
mounts = [parse_mount(v) for v in svc.get("volumes") or []]
match = [m for m in mounts if m["source"] == VOLUME and m["target"] == TARGET]
if not match:
    fail(f"REQ-1: support does not mount the named volume {VOLUME} at {TARGET}")
else:
    m = match[0]
    if m["read_only"]:
        fail(f"REQ-1: the mount of {VOLUME} is read-only")
    if m["bind"]:
        fail(f"REQ-1: the mount of {VOLUME} is a bind mount of a host path")

# REQ-2
top = compose.get("volumes") or {}
if VOLUME not in top:
    fail(f"REQ-2: volume {VOLUME} is not declared at the top level")
for kept in ("pgdata", "pgbackups", "rabbitmqdata"):
    if kept not in top:
        fail(f"REQ-2: volume {kept} is no longer declared at the top level")

# REQ-3
if svc.get("read_only") is not True:
    fail("REQ-3: support root filesystem is not read-only")
uid = str(svc.get("user", "")).split(":")[0].strip()
if uid in ("", "0", "root"):
    fail("REQ-3: support has no non-root user")
hardening = subprocess.run(["bash", hardening_script], capture_output=True, text=True)
if hardening.returncode != 0 or "PASS" not in hardening.stdout:
    fail("REQ-3: compose-hardening.sh does not print PASS")

# REQ-4 / REQ-5
readme = read("README.md")
m = re.search(r"^## Backup and restore\n(.*?)(?=^## |\Z)", readme, re.M | re.S)
section = m.group(1) if m else ""
if not m:
    fail("REQ-4: README.md has no section Backup and restore")
if VOLUME not in section or TARGET not in section:
    fail(f"REQ-4: the backup section does not name {VOLUME} and {TARGET}")
if not any(
    "backup" in line.lower() and "supportattachments" in line
    and re.search(r"does not include|doesn't include", line, re.I)
    for line in section.splitlines()
):
    fail("REQ-4: the backup section does not state that the backup job does not include the volume")
if not any(
    "docker compose down -v" in line and VOLUME in line and "delet" in line.lower()
    for line in section.splitlines()
):
    fail(f"REQ-5: the backup section does not state that docker compose down -v deletes the volume {VOLUME}")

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
