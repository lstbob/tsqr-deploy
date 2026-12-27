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

marker="/app/avatars/e2e-marker-$$"

cid="$("${DC[@]}" ps -q identity)"
[ -n "$cid" ] || { echo "FAIL: identity is not running" >&2; exit 1; }

mtype="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/app/avatars"}}{{.Type}}{{end}}{{end}}' "$cid")"
[ "$mtype" = "volume" ] || fail "/app/avatars is not a named volume (type: ${mtype:-none})"

"${DC[@]}" exec -T identity sh -c "echo avatar > '$marker'" >/dev/null 2>&1 \
  || fail "cannot write $marker in the identity container"

"${DC[@]}" up -d --force-recreate identity >/dev/null 2>&1 || fail "cannot re-create identity"

healthy=0
for _ in $(seq 1 60); do
  cid="$("${DC[@]}" ps -q identity)"
  state="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid" 2>/dev/null)"
  if [ "$state" = "healthy" ] || [ "$state" = "running" ]; then healthy=1; break; fi
  sleep 2
done
[ "$healthy" -eq 1 ] || fail "identity is not healthy after re-creation"

"${DC[@]}" exec -T identity test -f "$marker" >/dev/null 2>&1 \
  || fail "$marker is gone after re-creating identity"
"${DC[@]}" exec -T identity rm -f "$marker" >/dev/null 2>&1

if [ "${#failures[@]}" -gt 0 ]; then
  printf 'FAIL: %s\n' "${failures[@]}" >&2
  exit 1
fi
echo "PASS: an avatar survives re-creating the identity service"
