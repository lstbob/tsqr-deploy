#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${SECRETS_POLICY_ROOT:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

if [ "$#" -eq 0 ]; then
  set -- "$ROOT/docker-compose.yml" "$ROOT/e2e/compose.e2e.yml"
fi

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "secrets-policy: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$ROOT" "$@" <<'PY'
import os
import re
import sys
import yaml

root = sys.argv[1]
files = sys.argv[2:]

DOTNET = ["tool-lib", "autheo", "identity", "support", "soup-kitchen", "communities", "learning"]
FORBIDDEN = ["Jwt__PrivateKeyBase64", "Jwt__PrivateKey", "Jwt__Key"]
SECRET = "jwt_private_key"
KEY_PATH = "/run/secrets/jwt_private_key"


class Loader(yaml.SafeLoader):
    pass


Loader.add_constructor("!reset", lambda loader, node: None)


def override(loader, node):
    if isinstance(node, yaml.SequenceNode):
        return loader.construct_sequence(node, deep=True)
    if isinstance(node, yaml.MappingNode):
        return loader.construct_mapping(node, deep=True)
    return loader.construct_scalar(node)


Loader.add_constructor("!override", override)

failures = []


def fail(message):
    failures.append(message)


def read(path):
    try:
        with open(path) as handle:
            return handle.read()
    except OSError:
        fail(f"{path}: cannot read file")
        return ""


def env_of(svc):
    env = svc.get("environment")
    result = {}
    if isinstance(env, dict):
        for k, v in env.items():
            result[str(k)] = "" if v is None else str(v)
    elif isinstance(env, list):
        for item in env:
            k, _, v = str(item).partition("=")
            result[k.strip()] = v
    return result


def secret_names(svc):
    names = []
    value = svc.get("secrets")
    if isinstance(value, list):
        for item in value:
            if isinstance(item, dict):
                names.append(str(item.get("source")))
            else:
                names.append(str(item))
    return names


for index, path in enumerate(files):
    base = index == 0
    try:
        with open(path) as handle:
            doc = yaml.load(handle, Loader=Loader)
    except Exception:
        doc = None
    if not isinstance(doc, dict):
        fail(f"{path}: cannot read compose file")
        continue
    services = doc.get("services") or {}

    top = (doc.get("secrets") or {}).get(SECRET)
    source = top.get("file") if isinstance(top, dict) else None
    if base and (not isinstance(source, str) or "JWT_PRIVATE_KEY_FILE" not in source):
        fail(f"{path}: secret {SECRET} has no file source from JWT_PRIVATE_KEY_FILE")

    for name, svc in services.items():
        svc = svc or {}
        mounted = SECRET in secret_names(svc)
        if base and name == "autheo" and not mounted:
            fail(f"{path}: autheo does not list the secret {SECRET}")
        if name != "autheo" and mounted:
            fail(f"{path}: {name} lists the secret {SECRET}")
        env = env_of(svc)
        for var in FORBIDDEN:
            if var in env:
                fail(f"{path}: {name} sets {var}")
        value = env.get("ASPNETCORE_ENVIRONMENT")
        if value is not None and value.strip("\"'") == "Development":
            fail(f"{path}: {name} sets ASPNETCORE_ENVIRONMENT to Development")
        if base and name in DOTNET:
            if (value or "").strip("\"'") != "Production":
                fail(f"{path}: {name} does not set ASPNETCORE_ENVIRONMENT to Production")
        if base and name == "gateway":
            if (value or "").strip("\"'") != "Docker":
                fail(f"{path}: gateway does not set ASPNETCORE_ENVIRONMENT to Docker")

    autheo = services.get("autheo")
    if not base:
        pass
    elif not isinstance(autheo, dict):
        fail(f"{path}: no service autheo")
    elif env_of(autheo).get("Jwt__PrivateKeyPath") != KEY_PATH:
        fail(f"{path}: autheo does not set Jwt__PrivateKeyPath to {KEY_PATH}")

template = read(os.path.join(root, ".env.example"))
if not re.search(r"^JWT_PRIVATE_KEY_FILE=", template, re.M):
    fail(".env.example has no variable JWT_PRIVATE_KEY_FILE")
if re.search(r"^JWT_PRIVATE_KEY_BASE64=", template, re.M):
    fail(".env.example has the variable JWT_PRIVATE_KEY_BASE64")

ignored = read(os.path.join(root, ".gitignore")).splitlines()
if "secrets/" not in [line.strip() for line in ignored]:
    fail(".gitignore has no line secrets/")

for doc_name in ("SECURITY.md", "README.md"):
    text = read(os.path.join(root, doc_name))
    for word in ("JWT_PRIVATE_KEY_FILE", "ASPNETCORE_ENVIRONMENT"):
        if word not in text:
            fail(f"{doc_name} does not mention {word}")
security = read(os.path.join(root, "SECURITY.md"))
if (
    "GATEWAY_SERVICE_CREDENTIAL" not in security
    or "IDENTITY_SERVICE_CREDENTIAL" not in security
    or not re.search(r"database password", security, re.I)
):
    fail("SECURITY.md does not name the database passwords and the service credentials as environment variables")

if failures:
    for line in failures:
        print(f"FAIL: {line}", file=sys.stderr)
    print("FAIL")
    sys.exit(1)
print("PASS: secrets and environment policy hold")
PY
