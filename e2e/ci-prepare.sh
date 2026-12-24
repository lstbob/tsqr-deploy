#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: ci-prepare.sh <stack-dir> <env-file>" >&2
  exit 2
fi

STACK_DIR="$1"
ENV_FILE="$2"
TEMPLATE="$STACK_DIR/tsqr-deploy/.env.example"

if [ ! -f "$TEMPLATE" ]; then
  echo "ci-prepare: no .env.example at $TEMPLATE" >&2
  exit 1
fi

REPOS=(tsqr-autheo tsqr-identity tsqr-tool-lib tsqr-support tsqr-soup-kitchen tsqr-communities tsqr-learning tsqr-gateway)
if [ "${E2E_UI:-}" = "1" ]; then
  REPOS+=(tsqr-ui tsqr-support-ui)
fi

GIT_AUTH=()
if [ -n "${TSQR_REPOS_TOKEN:-}" ]; then
  BASIC="$(printf 'x-access-token:%s' "$TSQR_REPOS_TOKEN" | base64 -w0)"
  echo "::add-mask::$BASIC"
  GIT_AUTH=(-c "http.https://github.com/.extraheader=AUTHORIZATION: basic $BASIC")
fi

for repo in "${REPOS[@]}"; do
  if [ ! -d "$STACK_DIR/$repo" ]; then
    if ! git "${GIT_AUTH[@]}" clone --depth 1 --branch develop "https://github.com/lstbob/$repo.git" "$STACK_DIR/$repo" >&2; then
      echo "ci-prepare: cannot clone lstbob/$repo. If it is private, set the secret TSQR_REPOS_TOKEN and pass it with 'secrets: inherit'." >&2
      exit 1
    fi
  fi
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$WORK/jwt-private.pem" 2>/dev/null
openssl rsa -in "$WORK/jwt-private.pem" -pubout -out "$WORK/jwt-public.pem" 2>/dev/null

DB_PASSWORD="$(openssl rand -hex 16)"
INTERNAL_KEY="$(openssl rand -hex 32)"
ROLE_PASSWORD_SEDS=()
for name in $(sed -n 's/^\([A-Z_]*_PASSWORD\|[A-Z_]*_DB_PASSWORD\)=CHANGE_ME_.*/\1/p' "$TEMPLATE" | grep -v '^POSTGRES_PASSWORD$'); do
  ROLE_PASSWORD_SEDS+=(-e "s|^$name=CHANGE_ME_.*|$name=$(openssl rand -hex 16)|")
done
ENV_DIR="$(cd "$(dirname "$ENV_FILE")" && pwd)"
PUBLIC_B64="$(base64 -w0 "$WORK/jwt-public.pem")"

umask 077
KEY_PATH="$ENV_DIR/$(basename "$ENV_FILE").jwt-private.pem"
rm -f "$KEY_PATH"
cp "$WORK/jwt-private.pem" "$KEY_PATH"
chmod 444 "$KEY_PATH"
sed \
  "${ROLE_PASSWORD_SEDS[@]}" \
  -e "s|CHANGE_ME_strong_db_password|$DB_PASSWORD|g" \
  -e "s|^JWT_PRIVATE_KEY_FILE=.*|JWT_PRIVATE_KEY_FILE=$KEY_PATH|" \
  -e "s|^JWT_PUBLIC_KEY_BASE64=.*|JWT_PUBLIC_KEY_BASE64=$PUBLIC_B64|" \
  -e "s|^INTERNAL_API_KEY=.*|INTERNAL_API_KEY=$INTERNAL_KEY|" \
  -e "s|^GATEWAY_SERVICE_CREDENTIAL=.*|GATEWAY_SERVICE_CREDENTIAL=$(openssl rand -hex 32)|" \
  -e "s|^IDENTITY_SERVICE_CREDENTIAL=.*|IDENTITY_SERVICE_CREDENTIAL=$(openssl rand -hex 32)|" \
  -e "s|^GITHUB_PACKAGES_TOKEN=.*|GITHUB_PACKAGES_TOKEN=${GITHUB_PACKAGES_TOKEN:-unused}|" \
  "$TEMPLATE" > "$ENV_FILE"
chmod 600 "$ENV_FILE"
