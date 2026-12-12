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

# REQ-11
if printf '%s\n' "$running" | grep -qx gateway; then
  if "${DC[@]}" exec -T gateway timeout 3 bash -c 'exec 3<>/dev/tcp/postgres/5432' >/dev/null 2>&1; then
    fail "REQ-11: the gateway container reaches postgres:5432"
  fi
fi

# REQ-10
if printf '%s\n' "$running" | grep -qx ui; then
  if "${DC[@]}" exec -T ui node -e 'const s=require("net").connect(5432,"postgres");s.setTimeout(3000);s.on("connect",()=>process.exit(0));s.on("error",()=>process.exit(1));s.on("timeout",()=>process.exit(1))' >/dev/null 2>&1; then
    fail "REQ-10: the ui container reaches postgres:5432"
  fi
elif [ "${E2E_UI:-}" = "1" ]; then
  fail "REQ-10: the ui service is not running"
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
