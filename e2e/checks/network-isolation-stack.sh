#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if ! command -v docker >/dev/null 2>&1; then
  echo "FAIL: docker is not available" >&2
  exit 1
fi

if [ -n "${BISHOP_COMPOSE_PROJECT:-}" ]; then
  DC=(docker compose -p "$BISHOP_COMPOSE_PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/e2e/compose.e2e.yml")
  [ -n "${BISHOP_DEPLOY_ENV:-}" ] && DC+=(--env-file "$BISHOP_DEPLOY_ENV")
else
  DC=(docker compose -f "$ROOT/docker-compose.yml")
fi

failures=()
fail() { failures+=("$1"); }

running="$("${DC[@]}" ps --services --status running 2>/dev/null)"
for svc in postgres tool-lib gateway; do
  printf '%s\n' "$running" | grep -qx "$svc" || fail "$svc is not running"
done

bash_probe() {
  "${DC[@]}" exec -T "$1" timeout 3 bash -c '(exec 3<>/dev/tcp/'"$2"'/'"$3"') 2>/dev/null && exit 0; exit 2' >/dev/null 2>&1
}

node_probe() {
  "${DC[@]}" exec -T ui node -e 'const s=require("net").connect(+process.argv[2],process.argv[1]);s.setTimeout(3000);s.on("connect",()=>process.exit(0));s.on("error",()=>process.exit(2));s.on("timeout",()=>process.exit(2))' "$1" "$2" >/dev/null 2>&1
}

# Exit 0 = reached, 2 or 124 = refused or timed out, anything else = the probe could not run.
expect_blocked() {
  local label="$1" rc="$2"
  case "$rc" in
    0) fail "$label reaches postgres:5432" ;;
    2|124) ;;
    *) fail "$label probe could not run (exit $rc)" ;;
  esac
}

# REQ-11
if printf '%s\n' "$running" | grep -qx gateway; then
  bash_probe gateway tool-lib 8080
  rc=$?
  [ "$rc" = "0" ] || fail "REQ-11: positive control failed, the gateway container cannot reach tool-lib:8080 (exit $rc)"
  bash_probe gateway postgres 5432
  expect_blocked "REQ-11: the gateway container" "$?"
fi

# REQ-10
if printf '%s\n' "$running" | grep -qx ui; then
  node_probe gateway 8080
  rc=$?
  [ "$rc" = "0" ] || fail "REQ-10: positive control failed, the ui container cannot reach gateway:8080 (exit $rc)"
  node_probe postgres 5432
  expect_blocked "REQ-10: the ui container" "$?"
elif [ "${E2E_UI:-}" = "1" ]; then
  fail "REQ-10: the ui service is not running"
else
  echo "SKIP REQ-10: ui not running"
fi

# REQ-5 / REQ-7
if printf '%s\n' "$running" | grep -qx tool-lib; then
  "${DC[@]}" exec -T tool-lib timeout 3 bash -c 'exec 3<>/dev/tcp/postgres/5432' >/dev/null 2>&1 \
    || fail "REQ-7: the tool-lib container cannot reach postgres:5432"
fi

# REQ-1
for svc in gateway ui support-ui; do
  printf '%s\n' "$running" | grep -qx "$svc" || continue
  cid="$("${DC[@]}" ps -q "$svc")"
  ips="$(docker inspect -f '{{range $p, $b := .HostConfig.PortBindings}}{{range $b}}{{.HostIp}}{{"\n"}}{{end}}{{end}}' "$cid" 2>/dev/null | sed '/^$/d' | sort -u)"
  [ "$ips" = "127.0.0.1" ] || fail "REQ-1: $svc host binding is '${ips:-none}'"
done

# REQ-12
: "${TSQR_BASE_URL:?TSQR_BASE_URL is not set}"
code="$(curl -s -o /dev/null -w '%{http_code}' "$TSQR_BASE_URL/api/auth/health" 2>/dev/null)"
[ "$code" = "200" ] || fail "REQ-12: GET /api/auth/health returned ${code:-none}"

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: the data network is isolated and the ports bind to 127.0.0.1"
