#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$SCRIPT_DIR/network-isolation.sh"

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

# REQ-1 to REQ-9, REQ-14
out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The check passes on the compose files of the repository: exit code $rc"
case "$out" in *PASS*) ;; *) fail "The check passes on the compose files of the repository: no PASS printed" ;; esac

cat > "$tmp/ok.yml" <<'YML'
services:
  gateway:
    image: x
    ports:
      - "127.0.0.1:5000:8080"
    networks: [edge, backend]
  ui:
    image: x
    ports:
      - "127.0.0.1:3000:3000"
    networks: [edge]
  support-ui:
    image: x
    ports:
      - "127.0.0.1:4200:80"
    networks: [edge, backend]
  postgres:
    image: x
    ports:
      - "127.0.0.1:5432:5432"
    networks: [data, admin]
  rabbitmq:
    image: x
    networks: [data, admin]
  backup:
    image: x
    networks: [data]
  tool-lib:
    image: x
    networks: [backend, data]
  autheo:
    image: x
    networks: [backend, data]
  identity:
    image: x
    networks: [backend, data]
  support:
    image: x
    networks: [backend, data]
  soup-kitchen:
    image: x
    networks: [backend, data]
  communities:
    image: x
    networks: [backend, data]
  learning:
    image: x
    networks: [backend, data]
networks:
  edge: {}
  backend: {}
  data:
    internal: true
  admin: {}
YML

# REQ-1 to REQ-9
bash "$CHECK" "$tmp/ok.yml" >/dev/null 2>&1 || fail "The check passes on a file that follows the network design"

mutate() {
  local name="$1" file="$tmp/$2.yml"; shift 2
  cp "$tmp/ok.yml" "$file"
  "$@" "$file"
  expect_fail "The check fails for $name" "$file"
}
replace() { sed -i "s|$1|$2|" "$3"; }

# REQ-1
mutate "a published port without 127.0.0.1" m1 replace '"127.0.0.1:3000:3000"' '"3000:3000"'
# REQ-4
mutate "the ui service on the backend network" m2 replace 'networks: \[edge\]' 'networks: [edge, backend]'
# REQ-5
mutate "the postgres service on the backend network" m3 replace 'networks: \[data, admin\]' 'networks: [data, admin, backend]'
# REQ-3
mutate "the data network without internal" m4 replace 'internal: true' 'internal: false'
# REQ-7
drop_networks() { sed -i '/^  learning:/,/^networks:/{/networks: \[backend, data\]/d}' "$1"; }
mutate "a service on no network" m5 drop_networks
# REQ-14
mutate "the network tsqr-net" m6 replace '  admin: {}' '  admin: {}\n  tsqr-net: {}'

# REQ-1
printf 'services:\n  gateway:\n    ports: ["5000:8080"]\n' > "$tmp/over.yml"
expect_fail "The check fails when an override file publishes a port beyond loopback" "$tmp/ok.yml" "$tmp/over.yml"

expect_fail "The check fails when a compose file is missing" "$tmp/missing.yml"

[ "$failed" -eq 0 ] && echo "PASS: network-isolation check behaves as specified"
exit "$failed"
