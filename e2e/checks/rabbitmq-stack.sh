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
printf '%s\n' "$running" | grep -qx rabbitmq || fail "rabbitmq is not running"

cid="$("${DC[@]}" ps -q rabbitmq 2>/dev/null)"
if [ -z "$cid" ]; then
  fail "rabbitmq has no container"
else
  health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cid" 2>/dev/null)"
  [ "$health" = "healthy" ] || fail "rabbitmq health is '${health:-none}'"

  pub="$(docker inspect -f '{{json .NetworkSettings.Ports}}' "$cid" 2>/dev/null)"
  printf '%s' "$pub" | grep -q 'HostPort' && fail "rabbitmq publishes a host port: $pub"

  name="$(docker inspect -f '{{.Name}}' "$cid" 2>/dev/null)"
  [ "$name" = "/tsqr-rabbitmq" ] && fail "rabbitmq has the fixed container name tsqr-rabbitmq"

  "${DC[@]}" exec -T rabbitmq rabbitmq-diagnostics -q check_running >/dev/null 2>&1 \
    || fail "rabbitmq-diagnostics check_running failed"

  pw="$("${DC[@]}" exec -T rabbitmq printenv RABBITMQ_DEFAULT_PASS 2>/dev/null | tr -d '\r')"
  if [ -z "$pw" ] || [[ "$pw" == CHANGE_ME_* ]]; then
    fail "rabbitmq password is empty or a CHANGE_ME_ placeholder"
  fi

  uid="$("${DC[@]}" exec -T rabbitmq id -u 2>/dev/null | tr -d '\r')"
  if ! [[ "$uid" =~ ^[0-9]+$ ]] || [ "$uid" = "0" ]; then
    fail "rabbitmq runs as uid ${uid:-unknown}"
  fi
fi

if [ "${#failures[@]}" -gt 0 ]; then
  for f in "${failures[@]}"; do echo "FAIL: $f" >&2; done
  echo "FAIL"
  exit 1
fi
echo "PASS"
