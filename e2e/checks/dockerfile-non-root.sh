#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SIBLINGS="${BISHOP_RUN_DIR:-$(dirname "$ROOT")}"

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "dockerfile-non-root: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$ROOT" "$SIBLINGS" "$@" <<'PY'
import os
import sys
import yaml

root, siblings, args = sys.argv[1], sys.argv[2], sys.argv[3:]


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


def compose_dockerfiles():
    with open(os.path.join(root, "docker-compose.yml")) as handle:
        data = yaml.load(handle, Loader=Loader)
    paths = []
    for name, service in (data.get("services") or {}).items():
        build = (service or {}).get("build")
        if not build:
            continue
        if isinstance(build, str):
            build = {"context": build}
        context = build.get("context", ".")
        if not os.path.isabs(context):
            context = os.path.normpath(os.path.join(root, context))
            if siblings != os.path.dirname(root) and not context.startswith(root + os.sep):
                context = os.path.join(siblings, os.path.basename(context))
        paths.append(os.path.join(context, build.get("dockerfile", "Dockerfile")))
    return paths


def instructions(text):
    lines = []
    pending = ""
    for raw in text.splitlines():
        line = raw.strip()
        if not pending and (not line or line.startswith("#")):
            continue
        if line.startswith("#"):
            continue
        if line.endswith("\\"):
            pending += line[:-1] + " "
            continue
        lines.append((pending + line).strip())
        pending = ""
    if pending.strip():
        lines.append(pending.strip())
    return lines


def problem(path):
    try:
        with open(path) as handle:
            lines = instructions(handle.read())
    except OSError as error:
        return "cannot read the Dockerfile (%s)" % error.strerror
    last_user = None
    seen_from = False
    for line in lines:
        keyword = line.split(None, 1)[0].upper()
        if keyword == "FROM":
            seen_from = True
            last_user = None
        elif keyword == "USER":
            parts = line.split(None, 1)
            last_user = parts[1].strip() if len(parts) > 1 else ""
    if not seen_from:
        return "no FROM instruction"
    if last_user is None:
        return "the last stage has no USER instruction"
    user = last_user.split(":", 1)[0].strip().strip("\"'").strip().lower()
    if user in ("", "root") or (user.isdigit() and int(user) == 0):
        return "the last stage runs as %s" % (last_user or "an empty user")
    if user.startswith("$") and user not in ("$app_uid", "${app_uid}"):
        return "the last USER uses the variable %s; only $APP_UID is accepted" % last_user
    return None


paths = args or compose_dockerfiles()
failed = False
for path in paths:
    message = problem(path)
    if message:
        print("FAIL: %s: %s" % (path, message))
        failed = True

if failed:
    sys.exit(1)
print("PASS: every service Dockerfile ends as a non-root user")
PY
