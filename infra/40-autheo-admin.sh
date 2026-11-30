#!/bin/bash
# Seeds the Autheo admin user on first run, only when TSQR_ADMIN_PASSWORD_HASH is set.
set -e

if [ -z "${TSQR_ADMIN_PASSWORD_HASH:-}" ]; then
  echo "40-autheo-admin: TSQR_ADMIN_PASSWORD_HASH is not set; no admin user is seeded."
  exit 0
fi

email="${TSQR_ADMIN_EMAIL:-admin@townssquare.local}"

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname tsqr_autheo \
  -v email="$email" -v hash="$TSQR_ADMIN_PASSWORD_HASH" <<'EOSQL'
INSERT INTO Users (Id, Email, PasswordHash, FullName, RoleName, IsActive, IsEmailConfirmed, CreatedAt, UpdatedAt, LastLoginAt)
VALUES ('11111111-1111-1111-1111-111111111111', :'email', :'hash', 'Platform Administrator', 'Admin', TRUE, TRUE, now(), now(), NULL)
ON CONFLICT (Email) DO NOTHING;
EOSQL
