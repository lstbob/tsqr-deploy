#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if [ "$#" -eq 0 ]; then
  set -- "$ROOT/docker-compose.yml" "$ROOT/e2e/compose.e2e.yml"
fi

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "compose-hardening: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$@" <<'PY'
import sys
import yaml

DOTNET = ["tool-lib", "autheo", "identity", "support", "soup-kitchen", "communities", "learning"]
ONE_SHOT = {"migrate"}
HARDENING_KEYS = ["user", "read_only", "cap_drop", "cap_add", "privileged", "security_opt",
                  "restart", "mem_limit", "tmpfs", "healthcheck"]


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


def entries(value):
    if isinstance(value, str):
        return [value]
    if isinstance(value, list):
        return [str(v) for v in value]
    return []


def has_path(value, path):
    return any(e == path or e.startswith(path + ":") for e in entries(value))


def volume_entry(value, target):
    for v in value if isinstance(value, list) else []:
        if isinstance(v, dict):
            if v.get("target") == target:
                return v.get("type", "volume"), str(v.get("source") or "")
        else:
            parts = str(v).split(":")
            if len(parts) > 1 and parts[1] == target:
                return "volume", parts[0]
    return None


def check_service(path, name, svc, declared):
    def fail(message):
        failures.append(f"{path}: {name}: {message}")

    user = svc.get("user")
    uid = str(user).split(":")[0].strip() if user is not None else ""
    if uid in ("", "0", "root"):
        fail("user is missing or root")
    if svc.get("read_only") is not True:
        fail("read_only is not true")
    cap_drop = svc.get("cap_drop")
    if not isinstance(cap_drop, list) or "ALL" not in [str(c).upper() for c in cap_drop]:
        fail("cap_drop does not contain ALL")
    if "cap_add" in svc or svc.get("privileged") is True:
        fail("adds capabilities or is privileged")
    if "no-new-privileges:true" not in entries(svc.get("security_opt")):
        fail("no-new-privileges is not set")
    if svc.get("mem_limit") in (None, ""):
        fail("mem_limit is missing")
    expected_restart = "no" if name in ONE_SHOT else "unless-stopped"
    if svc.get("restart") != expected_restart:
        fail(f"restart is not {expected_restart}")
    if not has_path(svc.get("tmpfs"), "/tmp"):
        fail("no tmpfs at /tmp")
    health = svc.get("healthcheck")
    test = health.get("test") if isinstance(health, dict) else None
    if test is not None:
        text = " ".join(entries(test))
        if "curl" in text or "wget" in text:
            fail("health check uses curl or wget")
    if name in DOTNET and test is None:
        fail("health check is missing")
    if name == "identity":
        if has_path(svc.get("tmpfs"), "/app/avatars"):
            fail("/app/avatars is a tmpfs")
        mount = volume_entry(svc.get("volumes"), "/app/avatars")
        if mount is None:
            fail("no persistent /app/avatars")
        else:
            kind, source = mount
            if kind != "volume" or not source or source[0] in "./~":
                fail("no persistent /app/avatars: it is not a named volume")
            elif source not in declared:
                fail(f"no persistent /app/avatars: volume {source} is not declared")


files = sys.argv[1:]
base = load(files[0])
if base is not None:
    declared = base.get("volumes") if isinstance(base.get("volumes"), dict) else {}
    for name, svc in (base.get("services") or {}).items():
        check_service(files[0], name, svc or {}, declared)

for path in files[1:]:
    doc = load(path)
    if doc is None:
        continue
    for name, svc in (doc.get("services") or {}).items():
        if base is not None and name not in (base.get("services") or {}):
            check_service(path, name, svc or {}, declared)
            continue
        for key in HARDENING_KEYS:
            if isinstance(svc, dict) and key in svc:
                failures.append(f"{path}: {name}: override changes hardening key {key}")

if failures:
    for line in failures:
        print(f"FAIL: {line}", file=sys.stderr)
    sys.exit(1)
print("PASS: every compose service is hardened")
PY
