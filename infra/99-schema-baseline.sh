#!/bin/bash
set -e

MIGRATIONS_DIR="${MIGRATIONS_DIR:-/migrations}"

psql_db() {
  local db="$1"; shift
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$db" "$@"
}

for dir in "$MIGRATIONS_DIR"/*/; do
  db="$(basename "$dir")"
  exists="$(echo "SELECT 1 FROM pg_database WHERE datname = :'db'" | psql_db postgres -Atq -v db="$db")"
  if [ "$exists" != "1" ]; then
    echo "Database $db has a folder in $MIGRATIONS_DIR but does not exist." >&2
    exit 1
  fi
done

for dir in "$MIGRATIONS_DIR"/*/; do
  db="$(basename "$dir")"
  manifest="$dir/baseline.txt"
  [ -f "$manifest" ] || continue
  app_role="$(printf '%s' "${db#tsqr_}" | sed 's/^tool_library$/tool_lib/')"
  app_role="tsqr_${app_role}_app"

  echo "Recording the baseline in $db..."
  {
    cat <<-EOSQL
	CREATE TABLE IF NOT EXISTS "_SchemaVersions" (
	  schemaversionsid SERIAL PRIMARY KEY,
	  scriptname VARCHAR(255) NOT NULL UNIQUE,
	  applied TIMESTAMP NOT NULL DEFAULT now()
	);
EOSQL
    while IFS= read -r name || [ -n "$name" ]; do
      [ -n "$name" ] || continue
      name="${name//\'/\'\'}"
      printf "INSERT INTO \"_SchemaVersions\" (scriptname) VALUES ('%s') ON CONFLICT (scriptname) DO NOTHING;\n" "$name"
    done < "$manifest"
    cat <<-EOSQL
	DO \$\$
	BEGIN
	  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tsqr_owner') THEN
	    ALTER TABLE "_SchemaVersions" OWNER TO tsqr_owner;
	    ALTER SEQUENCE "_SchemaVersions_schemaversionsid_seq" OWNER TO tsqr_owner;
	  END IF;
	  REVOKE ALL ON TABLE "_SchemaVersions" FROM PUBLIC;
	  REVOKE ALL ON SEQUENCE "_SchemaVersions_schemaversionsid_seq" FROM PUBLIC;
	  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$app_role') THEN
	    REVOKE ALL ON TABLE "_SchemaVersions" FROM $app_role;
	    REVOKE ALL ON SEQUENCE "_SchemaVersions_schemaversionsid_seq" FROM $app_role;
	  END IF;
	END
	\$\$;
EOSQL
  } | psql_db "$db" -q
done
