#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$SCRIPT_DIR/compose-hardening.sh"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# expect_fail NAME FILE... : the check must exit non-zero and print FAIL
expect_fail() {
  local name="$1"; shift
  local out rc
  out="$(bash "$CHECK" "$@" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] || fail "$name: exit code is 0"
  case "$out" in *FAIL*) ;; *) fail "$name: no FAIL printed" ;; esac
}

# REQ-10
out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The check passes on the compose files of the repository: exit code $rc"
case "$out" in *PASS*) ;; *) fail "The check passes on the compose files of the repository: no PASS printed" ;; esac

# REQ-1 to REQ-8, REQ-11
python3 -I - "$ROOT/docker-compose.yml" <<'PY' || fail "The repository compose file lists the 14 services"
import sys, yaml
expected = sorted("postgres tool-lib autheo identity support gateway ui soup-kitchen communities learning support-ui rabbitmq backup migrate".split())
with open(sys.argv[1]) as f:
    services = sorted(yaml.safe_load(f)["services"])
sys.exit(0 if services == expected else 1)
PY

cat > "$tmp/ok.yml" <<'YML'
services:
  a:
    image: x
    user: "1000:1000"
    read_only: true
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    mem_limit: 128m
    restart: unless-stopped
    tmpfs: [/tmp]
YML

# REQ-10
bash "$CHECK" "$tmp/ok.yml" >/dev/null 2>&1 || fail "The check passes on a minimal hardened file"

mutate() {
  local name="$1" file="$tmp/$2.yml"; shift 2
  cp "$tmp/ok.yml" "$file"
  "$@" "$file"
  expect_fail "The check fails for $name" "$file"
}
drop_line() { sed -i "/$1/d" "$2"; }
replace() { sed -i "s|$1|$2|" "$3"; }
append() { printf '%s\n' "$1" >> "$2"; }

# REQ-1, REQ-10
mutate "no user" m1 drop_line '^    user:'
mutate 'the user "0"' m2 replace 'user: "1000:1000"' 'user: "0"'
mutate 'the user "root:root"' m3 replace 'user: "1000:1000"' 'user: "root:root"'
# REQ-2, REQ-10
mutate "read_only false" m4 replace 'read_only: true' 'read_only: false'
# REQ-3, REQ-10
mutate "no cap_drop" m5 drop_line 'cap_drop:'
# REQ-4, REQ-10
mutate "no no-new-privileges" m6 drop_line 'security_opt:'
# REQ-5, REQ-10
mutate "no memory limit" m7 drop_line 'mem_limit:'
# REQ-6, REQ-10
mutate 'the restart policy "no"' m8 replace 'restart: unless-stopped' 'restart: "no"'
# REQ-7, REQ-10
mutate "no tmpfs at /tmp" m9 replace 'tmpfs: \[/tmp\]' 'tmpfs: [/run]'
# REQ-3, REQ-10
mutate "privileged" m10 append '    privileged: true'
# REQ-8, REQ-10
mutate "a curl health check" m11 append '    healthcheck: {test: ["CMD-SHELL", "curl -sf http://localhost:8080/api/health || exit 1"]}'
# REQ-5
identity_file() {
  local file="$1" svc_extra="$2" top="$3"
  cat > "$file" <<YML
services:
  identity:
    image: x
    user: "1000:1000"
    read_only: true
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    mem_limit: 128m
    restart: unless-stopped
    tmpfs: [/tmp]
    healthcheck: {test: ["CMD", "true"]}
$svc_extra
$top
YML
}
VOL_OK='    volumes: [identity-avatars:/app/avatars]'
TOP_OK='volumes:
  identity-avatars:'
identity_file "$tmp/id-ok.yml" "$VOL_OK" "$TOP_OK"
bash "$CHECK" "$tmp/id-ok.yml" >/dev/null 2>&1 || fail "The check passes for identity with a declared named volume at /app/avatars"
identity_file "$tmp/id-long.yml" '    volumes:
      - type: volume
        source: identity-avatars
        target: /app/avatars' "$TOP_OK"
bash "$CHECK" "$tmp/id-long.yml" >/dev/null 2>&1 || fail "The check passes for identity with a long-syntax named volume"
identity_file "$tmp/id-none.yml" "" "volumes:
  other:"
expect_fail "The check fails for identity without a mount at /app/avatars" "$tmp/id-none.yml"
identity_file "$tmp/id-tmpfs.yml" "" ""
sed -i 's|tmpfs: \[/tmp\]|tmpfs: [/tmp, "/app/avatars:uid=1654,gid=1654"]|' "$tmp/id-tmpfs.yml"
expect_fail "The check fails for identity with only a tmpfs at /app/avatars" "$tmp/id-tmpfs.yml"
identity_file "$tmp/id-both.yml" "$VOL_OK" "$TOP_OK"
sed -i 's|tmpfs: \[/tmp\]|tmpfs: [/tmp, "/app/avatars"]|' "$tmp/id-both.yml"
expect_fail "The check fails for identity with a tmpfs and a volume at /app/avatars" "$tmp/id-both.yml"
identity_file "$tmp/id-bind.yml" '    volumes: ["./avatars:/app/avatars"]' ""
expect_fail "The check fails for identity with a bind mount at /app/avatars" "$tmp/id-bind.yml"
identity_file "$tmp/id-abs.yml" '    volumes: ["/srv/avatars:/app/avatars"]' ""
expect_fail "The check fails for identity with an absolute bind mount at /app/avatars" "$tmp/id-abs.yml"
identity_file "$tmp/id-undecl.yml" "$VOL_OK" "volumes:
  other:"
expect_fail "The check fails for identity with an undeclared volume" "$tmp/id-undecl.yml"
identity_file "$tmp/id-notop.yml" "$VOL_OK" ""
expect_fail "The check fails for identity with no top-level volumes" "$tmp/id-notop.yml"

# REQ-1, REQ-2, REQ-3, REQ-6
python3 -I - "$ROOT/docker-compose.yml" <<'PY' || fail "The repository compose file keeps avatars on the named volume identity-avatars"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
i = d["services"]["identity"]
ok = "identity-avatars" in (d.get("volumes") or {})
def tgt(v):
    if isinstance(v, dict):
        return v.get("source"), v.get("target"), v.get("type", "volume")
    p = str(v).split(":")
    return p[0], p[1] if len(p) > 1 else None, "volume"
mounts = [tgt(v) for v in i.get("volumes") or []]
ok = ok and ("identity-avatars", "/app/avatars", "volume") in mounts
tm = [str(t).split(":")[0] for t in i.get("tmpfs") or []]
ok = ok and "/app/avatars" not in tm and "/tmp" in tm
ok = ok and i.get("read_only") is True and str(i.get("user")).split(":")[0] not in ("0", "root", "None")
sys.exit(0 if ok else 1)
PY

# REQ-7
python3 -I - "$ROOT/README.md" <<'PY' || fail "The README documents the avatars volume"
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r"^## Container hardening.*?(?=^## |\Z)", t, re.S | re.M)
sec = m.group(0) if m else ""
sys.exit(0 if "identity-avatars" in sec and re.search(r"docker compose down -v", sec) and "avatar" in sec.lower() else 1)
PY

# REQ-8, REQ-10
mutate "autheo without health check" m13 replace '^  a:' '  autheo:'

# REQ-21
one_shot_ok() { replace '^  a:' '  migrate:' "$1"; replace 'restart: unless-stopped' 'restart: "no"' "$1"; }
cp "$tmp/ok.yml" "$tmp/m14.yml"; one_shot_ok "$tmp/m14.yml"
bash "$CHECK" "$tmp/m14.yml" >/dev/null 2>&1 || fail "The check passes when migrate sets the restart policy \"no\""
one_shot_restart() { replace '^  a:' '  migrate:' "$1"; }
mutate 'migrate with restart unless-stopped' m15 one_shot_restart
other_no() { replace 'restart: unless-stopped' 'restart: "no"' "$1"; replace '^  a:' '  other:' "$1"; }
mutate 'another service with the restart policy "no"' m16 other_no

# REQ-10
printf 'services:\n  a:\n    user: "0"\n' > "$tmp/over.yml"
expect_fail "The check fails when an override file sets the root user" "$tmp/ok.yml" "$tmp/over.yml"

# REQ-10
printf 'services:\n  a:\n    container_name: !reset null\n' > "$tmp/reset.yml"
bash "$CHECK" "$tmp/ok.yml" "$tmp/reset.yml" >/dev/null 2>&1 || fail "The check reads !reset tags"

# REQ-10
sed 's/^  a:/  extra:/' "$tmp/ok.yml" > "$tmp/extra.yml"
bash "$CHECK" "$tmp/ok.yml" "$tmp/extra.yml" >/dev/null 2>&1 || fail "The check passes for a hardened service that only an override file has"
printf 'services:\n  extra:\n    image: x\n' > "$tmp/extra-open.yml"
expect_fail "The check fails when a service that only an override file has is not hardened" "$tmp/ok.yml" "$tmp/extra-open.yml"

# REQ-10
expect_fail "The check fails when a compose file is missing" "$tmp/missing.yml"

[ "$failed" -eq 0 ] && echo "PASS: compose-hardening check behaves as specified"
exit "$failed"
