#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$SCRIPT_DIR/secrets-policy.sh"
COMPOSE="$ROOT/docker-compose.yml"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

expect_fail() {
  local name="$1"; shift
  local out rc
  out="$(bash "$CHECK" "$@" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] || fail "$name: exit code is 0"
  case "$out" in *FAIL*) ;; *) fail "$name: no FAIL printed" ;; esac
}

# mutate NAME PYTHON-BODY : edit the services dict `s` of a copy of the compose file
mutate() {
  local name="$1" body="$2" src="${3:-$COMPOSE}" file="$tmp/$(echo "$1" | tr -c 'A-Za-z0-9\n' _).yml"
  python3 -I - "$src" "$file" "$body" <<'PY' || { fail "$name: cannot build the copy"; return; }
import sys, yaml
src, dst, body = sys.argv[1:4]
class L(yaml.SafeLoader):
    pass


class D(yaml.SafeDumper):
    pass


def keep(loader, node):
    if isinstance(node, yaml.SequenceNode):
        return loader.construct_sequence(node, deep=True)
    if isinstance(node, yaml.MappingNode):
        return loader.construct_mapping(node, deep=True)
    return loader.construct_scalar(node)


L.add_constructor("!reset", lambda loader, node: None)
L.add_constructor("!override", keep)
with open(src) as f:
    doc = yaml.load(f, Loader=L)
s = doc["services"]


def env_set(svc, key, value):
    env = svc.get("environment")
    if isinstance(env, list):
        env[:] = [e for e in env if not str(e).startswith(key + "=")]
        env.append(f"{key}={value}")
    else:
        svc.setdefault("environment", {})[key] = value


def env_del(svc, key):
    env = svc.get("environment")
    if isinstance(env, list):
        env[:] = [e for e in env if not str(e).startswith(key + "=")]
    elif isinstance(env, dict):
        env.pop(key, None)


exec(body)
with open(dst, "w") as f:
    yaml.dump(doc, f, Dumper=D)
PY
  if [ "$src" = "$COMPOSE" ]; then
    expect_fail "The check fails for $name" "$file"
  else
    expect_fail "The check fails for $name" "$COMPOSE" "$file"
  fi
}

out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The check passes on the compose files of the repository: exit code $rc"
case "$out" in *PASS*) ;; *) fail "The check passes on the compose files of the repository: no PASS printed" ;; esac

for var in Jwt__PrivateKeyBase64 Jwt__PrivateKey Jwt__Key; do
  mutate "$var on autheo" "env_set(s['autheo'], '$var', 'x')"
done
mutate "another service mounts the key" "s['gateway']['secrets'] = list(s['gateway'].get('secrets') or []) + ['jwt_private_key']"
mutate "autheo without the secret" "s['autheo']['secrets'] = [x for x in (s['autheo'].get('secrets') or []) if x != 'jwt_private_key']"
mutate "autheo with another key path" "env_set(s['autheo'], 'Jwt__PrivateKeyPath', '/tmp/key.pem')"
mutate "tool-lib is Development" "env_set(s['tool-lib'], 'ASPNETCORE_ENVIRONMENT', 'Development')"
mutate "tool-lib has no environment" "env_del(s['tool-lib'], 'ASPNETCORE_ENVIRONMENT')"
mutate "learning has no environment" "env_del(s['learning'], 'ASPNETCORE_ENVIRONMENT')"
mutate "gateway is Production" "env_set(s['gateway'], 'ASPNETCORE_ENVIRONMENT', 'Production')"

mutate "no top-level secret" "doc['secrets'].pop('jwt_private_key', None)"
mutate "secret file is a fixed path" "doc['secrets']['jwt_private_key']['file'] = './x.pem'"
mutate "autheo environment as list with Jwt__PrivateKeyBase64" "e = s['autheo'].get('environment') or {}; s['autheo']['environment'] = [f'{k}={v}' for k, v in e.items()] + ['Jwt__PrivateKeyBase64=x']"
OVERRIDE="$ROOT/e2e/compose.e2e.yml"
mutate "override sets Jwt__PrivateKeyBase64" "env_set(s['autheo'], 'Jwt__PrivateKeyBase64', 'x')" "$OVERRIDE"
mutate "override sets Development" "env_set(s['tool-lib'], 'ASPNETCORE_ENVIRONMENT', 'Development')" "$OVERRIDE"

doc_case() {
  local name="$1" file="$2" edit="$3" r="$tmp/root-$(echo "$1" | tr -c 'A-Za-z0-9\n' _)"
  mkdir -p "$r"
  for f in .env.example .gitignore SECURITY.md README.md; do cp "$ROOT/$f" "$r/$f"; done
  ( cd "$r" && eval "$edit" ) || { fail "$name: cannot build the copy"; return; }
  local out rc
  out="$(SECRETS_POLICY_ROOT="$r" bash "$CHECK" "$COMPOSE" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] || fail "$name: exit code is 0"
  case "$out" in *FAIL*) ;; *) fail "$name: no FAIL printed" ;; esac
}
doc_case "env template has no JWT_PRIVATE_KEY_FILE" .env.example "sed -i '/^JWT_PRIVATE_KEY_FILE=/d' .env.example"
doc_case "env template has JWT_PRIVATE_KEY_BASE64" .env.example "echo JWT_PRIVATE_KEY_BASE64=x >> .env.example"
doc_case ".gitignore lacks secrets/" .gitignore "sed -i '/^secrets\/\$/d' .gitignore"
doc_case "SECURITY.md lacks JWT_PRIVATE_KEY_FILE" SECURITY.md "sed -i 's/JWT_PRIVATE_KEY_FILE/X/g' SECURITY.md"
doc_case "README.md lacks ASPNETCORE_ENVIRONMENT" README.md "sed -i 's/ASPNETCORE_ENVIRONMENT/X/g' README.md"
doc_case "SECURITY.md lacks GATEWAY_SERVICE_CREDENTIAL" SECURITY.md "sed -i 's/GATEWAY_SERVICE_CREDENTIAL/X/g' SECURITY.md"

# REQ-12
up="$tmp/up"
mkdir -p "$up/bin"
cp "$ROOT/up.sh" "$up/up.sh"
cp "$ROOT/.env.example" "$up/.env.example"
cp "$ROOT/.env.example" "$up/.env"
sed -i "s|^JWT_PRIVATE_KEY_FILE=.*|JWT_PRIVATE_KEY_FILE=$up/missing/jwt-private.pem|" "$up/.env"
grep -q '^JWT_PRIVATE_KEY_FILE=' "$up/.env" || echo "JWT_PRIVATE_KEY_FILE=$up/missing/jwt-private.pem" >> "$up/.env"
cat > "$up/bin/docker" <<SH
#!/usr/bin/env bash
echo called > "$up/docker-called"
exit 1
SH
chmod +x "$up/bin/docker"
out="$(PATH="$up/bin:$PATH" bash "$up/up.sh" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "up.sh stops when the key file is missing: exit code is 0"
case "$out" in *"$up/missing/jwt-private.pem"*) ;; *) fail "up.sh stops when the key file is missing: path not printed" ;; esac
[ ! -e "$up/docker-called" ] || fail "up.sh stops when the key file is missing: docker was called"

# REQ-11
prep="$tmp/prep"
mkdir -p "$prep/stack/tsqr-deploy" "$prep/out"
cp "$ROOT/.env.example" "$prep/stack/tsqr-deploy/.env.example"
for r in tsqr-autheo tsqr-identity tsqr-tool-lib tsqr-support tsqr-soup-kitchen tsqr-communities tsqr-learning tsqr-gateway; do
  mkdir -p "$prep/stack/$r"
done
envf="$prep/out/test.env"
if ! bash "$ROOT/e2e/ci-prepare.sh" "$prep/stack" "$envf" >/dev/null 2>&1; then
  fail "ci-prepare.sh writes the key file: the script failed"
else
  keyfile="$(sed -n 's/^JWT_PRIVATE_KEY_FILE=//p' "$envf" | head -n1)"
  if [ -z "$keyfile" ] || [ ! -f "$keyfile" ]; then
    fail "ci-prepare.sh writes the key file: JWT_PRIVATE_KEY_FILE does not name an existing file"
  else
    [ "$(stat -c '%a' "$keyfile")" = "444" ] || fail "ci-prepare.sh writes the key file: mode is not 444"
    [ "$(head -n1 "$keyfile")" = "-----BEGIN PRIVATE KEY-----" ] || fail "ci-prepare.sh writes the key file: no PEM header"
  fi
  ! grep -q '^JWT_PRIVATE_KEY_BASE64=' "$envf" || fail "ci-prepare.sh writes the key file: env file has JWT_PRIVATE_KEY_BASE64"
fi

if [ "$failed" -ne 0 ]; then
  echo "FAIL"
  exit 1
fi
echo "PASS: secrets policy check and scripts behave as specified"
