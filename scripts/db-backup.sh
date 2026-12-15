#!/usr/bin/env bash
set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-/var/lib/postgresql/data}"
BACKUP_INTERVAL_SECONDS="${BACKUP_INTERVAL_SECONDS:-86400}"
BACKUP_RETENTION_COUNT="${BACKUP_RETENTION_COUNT:-7}"

is_positive_integer() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }

validate() {
  local name
  for name in BACKUP_INTERVAL_SECONDS BACKUP_RETENTION_COUNT; do
    if ! is_positive_integer "${!name}"; then
      echo "$name must be a positive integer, got '${!name}'" >&2
      exit 1
    fi
  done
}

backup_once() (
  local stamp work db
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  work="$BACKUP_DIR/.partial-$stamp"
  trap 'rm -rf "$work"' EXIT
  mkdir -p "$work" || exit 1

  local dbs
  dbs="$(psql -d postgres -Atqc "SELECT datname FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres' ORDER BY datname")" || exit 1
  [ -n "$dbs" ] || exit 1
  for db in $dbs; do
    pg_dump -Fc -d "$db" -f "$work/$db.dump" || exit 1
  done

  mv "$work" "$BACKUP_DIR/$stamp" || exit 1
  touch "$BACKUP_DIR/.last-success" || exit 1
  echo "backup set $stamp written"

  local sets surplus
  sets="$(ls -1 "$BACKUP_DIR" | grep -E '^[0-9]{8}T[0-9]{6}Z$' | sort || true)"
  surplus=$(( $(printf '%s\n' "$sets" | grep -c . || true) - BACKUP_RETENTION_COUNT ))
  if [ "$surplus" -gt 0 ]; then
    printf '%s\n' "$sets" | head -n "$surplus" | while read -r old; do
      rm -rf "${BACKUP_DIR:?}/$old" || exit 1
    done
  fi
)

check_health() {
  local file="$BACKUP_DIR/.last-success" now mtime
  [ -f "$file" ] || exit 1
  now="$(date +%s)"
  mtime="$(stat -c %Y "$file")"
  [ $(( now - mtime )) -le $(( 2 * BACKUP_INTERVAL_SECONDS )) ]
}

case "${1:-}" in
  --check)
    validate
    check_health
    ;;
  --once)
    validate
    backup_once
    ;;
  "")
    validate
    while true; do
      backup_once || echo "backup failed, retrying in ${BACKUP_INTERVAL_SECONDS}s" >&2
      sleep "$BACKUP_INTERVAL_SECONDS"
    done
    ;;
  *)
    echo "usage: db-backup.sh [--once|--check]" >&2
    exit 2
    ;;
esac
