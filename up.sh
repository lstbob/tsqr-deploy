#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

if [ ! -f .env ]; then
  echo "Creating .env from .env.example..."
  echo "WARNING: Edit .env and replace all CHANGE_ME values before running again."
  cp .env.example .env
  exit 1
fi

KEY_FILE="${JWT_PRIVATE_KEY_FILE:-}"
if [ -z "$KEY_FILE" ]; then
  KEY_FILE="$(sed -n 's/^JWT_PRIVATE_KEY_FILE=//p' .env | head -n1)"
  case "$KEY_FILE" in
    \"*\") KEY_FILE="${KEY_FILE#\"}"; KEY_FILE="${KEY_FILE%\"}" ;;
    \'*\') KEY_FILE="${KEY_FILE#\'}"; KEY_FILE="${KEY_FILE%\'}" ;;
  esac
fi
KEY_FILE="${KEY_FILE:-./secrets/jwt-private.pem}"
case "$KEY_FILE" in
  /*) ;;
  *) KEY_FILE="$DIR/$KEY_FILE" ;;
esac
if [ ! -f "$KEY_FILE" ]; then
  echo "Missing JWT private key file: $KEY_FILE. See SECURITY.md, \"Generating a JWT signing key pair\"." >&2
  exit 1
fi

echo "Starting all TSQR services..."
docker compose up --build -d

echo ""
echo "Services starting. Health check:"
echo "  Gateway:  http://localhost:5000"
echo "  Support:  http://localhost:4200"
echo "  Postgres: 127.0.0.1:5432"
echo "  RabbitMQ: http://127.0.0.1:15672 (management UI)"
echo ""
echo "Verify the gateway is up:"
echo "  curl -sf http://localhost:5000/  (should return the landing page)"
echo "  curl -sf http://localhost:5000/api/auth/health  (should return {status:ok})"
echo ""
echo "Admin: the TSQR_ADMIN_EMAIL user, if TSQR_ADMIN_PASSWORD_HASH was set in .env on the first start (see README)."
echo "Log in at: http://localhost:5000/login"