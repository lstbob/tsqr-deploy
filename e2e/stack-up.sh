#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY="$(cd "$SCRIPT_DIR/.." && pwd)"
SIBLINGS="${BISHOP_RUN_DIR:-$(dirname "$DEPLOY")}"
RUN_ID="${BISHOP_RUN_ID:-local-$$}"
DEPLOY_ENV="${BISHOP_DEPLOY_ENV:-$DEPLOY/.env}"

if [ ! -f "$DEPLOY/docker-compose.yml" ]; then
  echo "stack-up: no docker-compose.yml in $DEPLOY" >&2
  exit 1
fi
if [ ! -f "$DEPLOY_ENV" ]; then
  echo "stack-up: no deploy .env at $DEPLOY_ENV; set BISHOP_DEPLOY_ENV" >&2
  exit 1
fi

WITH_UI=0
if [ "${BISHOP_GATE:-}" = "e2e-ui" ] || [ "${E2E_UI:-}" = "1" ]; then
  WITH_UI=1
fi

P="bishop-e2e-$RUN_ID"
DC=(docker compose -p "$P" -f "$DEPLOY/docker-compose.yml" -f "$SCRIPT_DIR/compose.e2e.yml" --env-file "$DEPLOY_ENV")

SERVICES=(postgres rabbitmq mail autheo identity tool-lib support soup-kitchen communities learning gateway)
if [ "$WITH_UI" = "1" ]; then
  SERVICES+=(ui support-ui)
fi

for repo in tsqr-autheo tsqr-identity tsqr-tool-lib tsqr-support tsqr-soup-kitchen tsqr-communities tsqr-learning tsqr-gateway; do
  if [ ! -d "$SIBLINGS/$repo" ]; then
    echo "stack-up: no $repo in $SIBLINGS" >&2
    exit 1
  fi
done

fail() {
  echo "stack-up: $1" >&2
  "${DC[@]}" ps -a >&2 || true
  "${DC[@]}" logs --no-color --tail 80 >&2 || true
  "${DC[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
  exit 1
}

ADMIN_EMAIL="${TSQR_ADMIN_EMAIL:-admin@townssquare.local}"
ADMIN_PASSWORD="$(openssl rand -base64 18 | tr -d '/+=')Aa1!"
ADMIN_HASH="$(python3 "$DEPLOY/scripts/hash-password.py" "$ADMIN_PASSWORD")"
if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  echo "::add-mask::$ADMIN_PASSWORD" >&2
fi
export TSQR_ADMIN_EMAIL="$ADMIN_EMAIL" TSQR_ADMIN_PASSWORD_HASH="$ADMIN_HASH"

"${DC[@]}" up -d --build --wait --wait-timeout 900 "${SERVICES[@]}" >&2 || fail "docker compose up failed"

PORT="$("${DC[@]}" port gateway 8080 | sed 's/.*://')"
[ -n "$PORT" ] || fail "no gateway port"
MAIL_PORT="$("${DC[@]}" port mail 8025 | sed 's/.*://')"
[ -n "$MAIL_PORT" ] || fail "no mail port"

UI_PORT=""
SUPPORT_UI_PORT=""
if [ "$WITH_UI" = "1" ]; then
  UI_PORT="$("${DC[@]}" port ui 3000 | sed 's/.*://')"
  [ -n "$UI_PORT" ] || fail "no ui port"
  SUPPORT_UI_PORT="$("${DC[@]}" port support-ui 80 | sed 's/.*://')"
  [ -n "$SUPPORT_UI_PORT" ] || fail "no support-ui port"
fi

healthy=0
for _ in $(seq 1 60); do
  if curl -fsS "http://127.0.0.1:$PORT/api/auth/health" >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 1
done
[ "$healthy" = "1" ] || fail "/api/auth/health not ready after 60 s"

echo "BISHOP_ENV TSQR_BASE_URL=http://127.0.0.1:$PORT"
echo "BISHOP_ENV TSQR_MAIL_URL=http://127.0.0.1:$MAIL_PORT"
echo "BISHOP_ENV TSQR_ADMIN_EMAIL=$ADMIN_EMAIL"
echo "BISHOP_ENV TSQR_ADMIN_PASSWORD=$ADMIN_PASSWORD"
if [ "$WITH_UI" = "1" ]; then
  echo "BISHOP_ENV TSQR_UI_URL=http://127.0.0.1:$UI_PORT"
  echo "BISHOP_ENV TSQR_SUPPORT_UI_URL=http://127.0.0.1:$SUPPORT_UI_PORT"
fi
echo "BISHOP_ENV BISHOP_COMPOSE_PROJECT=$P"
echo "BISHOP_ENV BISHOP_DEPLOY_DIR=$DEPLOY"
echo "BISHOP_ENV BISHOP_DEPLOY_ENV=$DEPLOY_ENV"
