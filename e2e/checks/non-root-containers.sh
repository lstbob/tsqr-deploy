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

for svc in postgres autheo identity tool-lib support soup-kitchen communities learning gateway; do
  printf '%s\n' "$running" | grep -qx "$svc" || fail "$svc is not running"
done

base_services="$(docker compose -f "$ROOT/docker-compose.yml" config --services 2>/dev/null)"

for svc in $running; do
  printf '%s\n' "$base_services" | grep -qx "$svc" || continue
  cid="$("${DC[@]}" ps -q "$svc")"

  uid="$("${DC[@]}" exec -T "$svc" id -u 2>/dev/null | tr -d '\r')"
  if ! [[ "$uid" =~ ^[0-9]+$ ]] || [ "$uid" = "0" ]; then
    fail "$svc runs as uid ${uid:-unknown}"
  fi

  [ "$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' "$cid")" = "true" ] \
    || fail "$svc root filesystem is writable"

  docker inspect -f '{{json .HostConfig.CapDrop}}' "$cid" | grep -q '"ALL"' \
    || fail "$svc keeps capabilities"

  status=""
  for _ in $(seq 0 30); do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")"
    [ "$status" = "starting" ] || break
    sleep 2
  done
  case "$status" in healthy|none) ;; *) fail "$svc health is $status" ;; esac
done

"${DC[@]}" exec -T identity sh -c 'touch /app/avatars/.tsqr-probe && rm -f /app/avatars/.tsqr-probe' >/dev/null 2>&1 \
  || fail "identity cannot write /app/avatars"

if [ "${#failures[@]}" -gt 0 ]; then
  for message in "${failures[@]}"; do
    echo "FAIL: $message" >&2
  done
  exit 1
fi
echo "PASS: every running container is non-root, read-only and healthy"
