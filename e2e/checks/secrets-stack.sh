#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if ! command -v docker >/dev/null 2>&1; then
  echo "FAIL: docker is not available" >&2
  exit 1
fi

ENV_FILE="$ROOT/.env"
if [ -n "${BISHOP_COMPOSE_PROJECT:-}" ]; then
  DC=(docker compose -p "$BISHOP_COMPOSE_PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/e2e/compose.e2e.yml")
  if [ -n "${BISHOP_DEPLOY_ENV:-}" ]; then
    DC+=(--env-file "$BISHOP_DEPLOY_ENV")
    ENV_FILE="$BISHOP_DEPLOY_ENV"
  fi
else
  DC=(docker compose -f "$ROOT/docker-compose.yml")
fi

failures=()
fail() { failures+=("$1"); }

KEY_FILE="$(sed -n 's/^JWT_PRIVATE_KEY_FILE=//p' "$ENV_FILE" 2>/dev/null | head -n1)"
case "$KEY_FILE" in
  "") KEY_FILE="$ROOT/secrets/jwt-private.pem" ;;
  /*) ;;
  *) KEY_FILE="$ROOT/$KEY_FILE" ;;
esac

cid="$("${DC[@]}" ps -q autheo 2>/dev/null)"
if [ -z "$cid" ]; then
  fail "autheo has no container"
else
  inspect="$(docker inspect "$cid" 2>/dev/null)"
  case "$inspect" in *"PRIVATE KEY"*) fail "docker inspect of autheo shows PRIVATE KEY" ;; esac
  if [ -f "$KEY_FILE" ]; then
    body="$(grep -v -- '-----' "$KEY_FILE" | tr -d '\n' | head -c 40)"
    if [ -n "$body" ]; then
      case "$inspect" in *"$body"*) fail "docker inspect of autheo shows the key body" ;; esac
    fi
  else
    fail "key file $KEY_FILE does not exist"
  fi
  env_list="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$cid" 2>/dev/null)"
  printf '%s\n' "$env_list" | grep -q '^Jwt__PrivateKeyPath=' || fail "autheo has no env Jwt__PrivateKeyPath"
  printf '%s\n' "$env_list" | grep -q '^Jwt__PrivateKeyBase64' && fail "autheo has an env Jwt__PrivateKeyBase64"

  first="$("${DC[@]}" exec -T autheo head -c 27 /run/secrets/jwt_private_key 2>/dev/null | tr -d '\r')"
  [ "$first" = "-----BEGIN PRIVATE KEY-----" ] || fail "autheo cannot read the key file as its user: '$first'"

  health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cid" 2>/dev/null)"
  [ "$health" = "healthy" ] || fail "autheo health is '${health:-none}'"
fi

code="$(curl -s -o /dev/null -w '%{http_code}' "${TSQR_BASE_URL:-http://localhost:5000}/api/auth/health" 2>/dev/null)"
[ "$code" = "200" ] || fail "/api/auth/health through the gateway answers $code"

for svc in tool-lib autheo identity support soup-kitchen communities learning gateway; do
  want=Production
  [ "$svc" = "gateway" ] && want=Docker
  scid="$("${DC[@]}" ps -q "$svc" 2>/dev/null)"
  if [ -z "$scid" ]; then
    fail "$svc has no container"
    continue
  fi
  got="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$scid" 2>/dev/null | sed -n 's/^ASPNETCORE_ENVIRONMENT=//p' | head -n1)"
  [ "$got" = "$want" ] || fail "$svc ASPNETCORE_ENVIRONMENT is '$got', not $want"
  if [ "$svc" != "autheo" ]; then
    mounts="$(docker inspect -f '{{range .Mounts}}{{println .Destination}}{{end}}' "$scid" 2>/dev/null)"
    printf '%s\n' "$mounts" | grep -qx '/run/secrets/jwt_private_key' && fail "$svc has the file /run/secrets/jwt_private_key"
  fi
done

if [ "${#failures[@]}" -gt 0 ]; then
  for f in "${failures[@]}"; do echo "FAIL: $f" >&2; done
  echo "FAIL"
  exit 1
fi
echo "PASS"
