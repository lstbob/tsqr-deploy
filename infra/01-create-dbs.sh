#!/bin/bash
# Creates the TSQR databases and login roles on first run. The postgres official image runs every file in docker-entrypoint-initdb.d
# alphabetically; this script must sort first so the schema files can use the
# databases it creates.
set -e

ROLES=(
  "tsqr_owner:TSQR_OWNER_PASSWORD"
  "tsqr_tool_lib_app:TOOL_LIB_DB_PASSWORD"
  "tsqr_autheo_app:AUTHEO_DB_PASSWORD"
  "tsqr_identity_app:IDENTITY_DB_PASSWORD"
  "tsqr_support_app:SUPPORT_DB_PASSWORD"
  "tsqr_soup_kitchen_app:SOUP_KITCHEN_DB_PASSWORD"
  "tsqr_communities_app:COMMUNITIES_DB_PASSWORD"
  "tsqr_learning_app:LEARNING_DB_PASSWORD"
)

for entry in "${ROLES[@]}"; do
  var="${entry#*:}"
  if [ -z "${!var:-}" ]; then
    echo "Environment variable $var is empty; it is the password of role ${entry%%:*}." >&2
    exit 1
  fi
done

echo "Creating TSQR databases..."

for db in tsqr_tool_library tsqr_autheo tsqr_support tsqr_identity tsqr_soup_kitchen tsqr_communities tsqr_learning; do
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres <<-EOSQL
    SELECT 'CREATE DATABASE $db'
    WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$db')\gexec
EOSQL
done

echo "Creating TSQR roles..."

for entry in "${ROLES[@]}"; do
  role="${entry%%:*}"
  var="${entry#*:}"
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres <<-EOSQL
    \getenv role_password $var
    SELECT format('CREATE ROLE %I LOGIN', '$role')
    WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$role')\gexec
    SELECT format('ALTER ROLE %I LOGIN PASSWORD %L', '$role', :'role_password')\gexec
EOSQL
done

echo "TSQR databases and roles created."
