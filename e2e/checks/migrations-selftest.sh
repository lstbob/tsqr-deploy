#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$SCRIPT_DIR/migrations.sh"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The lint passes on the repository: exit code $rc: $out"

mkdir -p "$tmp/base"
tar -C "$ROOT" --exclude=.git -cf - . | tar -C "$tmp/base" -xf -

# probe NAME FILE_NAME CONTENT [BASELINE_LINE]
probe() {
  local name="$1" file="$2" content="$3" baseline="${4:-}"
  local dir="$tmp/p"
  rm -rf "$dir"; mkdir -p "$dir"
  tar -C "$tmp/base" -cf - . | tar -C "$dir" -xf -
  printf '%s\n' "$content" > "$dir/migrations/tsqr_support/$file"
  [ -n "$baseline" ] && printf '%s\n' "$baseline" >> "$dir/migrations/tsqr_support/baseline.txt"
  local o r
  o="$(bash "$CHECK" "$dir" 2>&1)"; r=$?
  [ "$r" -ne 0 ] || fail "The lint fails for $name: exit code is 0"
  case "$o" in *"$file"*) ;; *) fail "The lint fails for $name: the output does not name $file" ;; esac
}

probe "CREATE TABLE without IF NOT EXISTS" 9001_a.sql 'CREATE TABLE x (id int);'
probe "CREATE INDEX without IF NOT EXISTS" 9001_b.sql 'CREATE INDEX ix ON t (c);'
probe "ADD COLUMN without IF NOT EXISTS" 9001_c.sql 'ALTER TABLE t ADD COLUMN c int;'
probe "DROP" 9001_d.sql 'DROP TABLE IF EXISTS t;'
probe "DROP TABLE" 9001_h.sql 'DROP TABLE t;'
probe "TRUNCATE" 9001_e.sql 'TRUNCATE t;'
probe "DELETE" 9001_f.sql 'DELETE FROM t;'
probe "ALTER TABLE DROP COLUMN" 9001_g.sql 'ALTER TABLE t DROP COLUMN c;'
probe "a bad file name" probe.sql 'SELECT 1;'
probe "a name listed in baseline.txt" 9002_listed.sql 'SELECT 1;' 9002_listed.sql
probe "a number used twice" 0001_other.sql 'SELECT 1;'

dir="$tmp/ok"
mkdir -p "$dir"
tar -C "$tmp/base" -cf - . | tar -C "$dir" -xf -
printf '%s\n' 'CREATE TABLE IF NOT EXISTS n (id int, l int REFERENCES loan(id) ON DELETE CASCADE);' > "$dir/migrations/tsqr_support/9003_cascade.sql"
o="$(bash "$CHECK" "$dir" 2>&1)"
case "$o" in *9003_cascade.sql*) fail "The lint accepts ON DELETE CASCADE: $o" ;; esac

[ "$failed" -eq 0 ] && echo "PASS: migrations lint behaves as specified"
exit "$failed"
