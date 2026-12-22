#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$SCRIPT_DIR/dockerfile-non-root.sh"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

build_stage='FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY . .
RUN dotnet publish -o /out
'
runtime_head='FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
COPY --from=build /out .
'
entry='ENTRYPOINT ["dotnet", "app.dll"]
'

# write_df NAME BUILD_EXTRA RUNTIME_EXTRA
write_df() {
  printf '%s%s%s%s%s' "$build_stage" "$2" "$runtime_head" "$3" "$entry" > "$tmp/$1"
}

expect_pass() {
  local name="$1"; shift
  local out rc
  out="$(bash "$CHECK" "$@" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || fail "$name: exit code $rc"
  case "$out" in *PASS*) ;; *) fail "$name: no PASS printed" ;; esac
}

expect_fail() {
  local name="$1"; shift
  local out rc
  out="$(bash "$CHECK" "$@" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] || fail "$name: exit code is 0"
  case "$out" in *FAIL*) ;; *) fail "$name: no FAIL printed" ;; esac
}

# REQ-5
write_df ok1 '' 'USER $APP_UID
'
expect_pass 'The Dockerfile check passes when the last stage sets a non-root user' "$tmp/ok1"
write_df ok2 '' 'USER node
'
expect_pass 'The Dockerfile check passes for USER node' "$tmp/ok2"
write_df ok3 '' 'USER nginx
'
expect_pass 'The Dockerfile check passes for USER nginx' "$tmp/ok3"
write_df ok4 '' 'USER 1654:1654
'
expect_pass 'The Dockerfile check passes for USER 1654:1654' "$tmp/ok4"
write_df ok5 '' 'USER ${APP_UID}
'
expect_pass 'The Dockerfile check passes for USER ${APP_UID}' "$tmp/ok5"
write_df ok6 '' 'USER root
RUN chown 1654 /app
USER $APP_UID
'
expect_pass 'The Dockerfile check passes when the last USER is non-root after an earlier root' "$tmp/ok6"

# REQ-5
write_df f1 '' ''
expect_fail 'The Dockerfile check fails for no USER line' "$tmp/f1"
write_df f2 '' 'USER root
'
expect_fail 'The Dockerfile check fails for USER root' "$tmp/f2"
write_df f3 '' 'USER 0
'
expect_fail 'The Dockerfile check fails for USER 0' "$tmp/f3"
write_df f4 '' 'USER 0:0
'
expect_fail 'The Dockerfile check fails for USER 0:0' "$tmp/f4"
write_df f5 '' 'USER root:root
'
expect_fail 'The Dockerfile check fails for USER root:root' "$tmp/f5"
write_df f6 'USER 1000
' ''
expect_fail 'The Dockerfile check fails for a USER line only in the build stage' "$tmp/f6"
write_df f7 '' 'USER app
USER root
'
expect_fail 'The Dockerfile check fails for a non-root USER followed by USER root' "$tmp/f7"
write_df f8 '' '# USER $APP_UID
'
expect_fail 'The Dockerfile check fails for a USER line only in a comment' "$tmp/f8"
write_df f9 '' 'USER ROOT
'
expect_fail 'The Dockerfile check fails for USER ROOT' "$tmp/f9"
write_df f10 '' 'USER 00
'
expect_fail 'The Dockerfile check fails for USER 00' "$tmp/f10"
write_df f11 '' 'USER "root"
'
expect_fail 'The Dockerfile check fails for USER "root"' "$tmp/f11"
write_df f12 '' "USER 'root'
"
expect_fail "The Dockerfile check fails for USER 'root'" "$tmp/f12"
write_df f13 '' 'ARG U=0
USER $U
'
expect_fail 'The Dockerfile check fails for a variable that is set to 0' "$tmp/f13"
write_df ok7 '' 'USER ${APP_UID}:${APP_UID}
'
expect_pass 'The Dockerfile check passes for USER ${APP_UID}:${APP_UID}' "$tmp/ok7"
write_df ok8 '' 'USER "1000"
'
expect_pass 'The Dockerfile check passes for USER "1000"' "$tmp/ok8"

# REQ-5
expect_fail 'The Dockerfile check fails when a Dockerfile is missing' "$tmp/missing"
expect_fail 'The Dockerfile check fails when one of two Dockerfiles is bad' "$tmp/ok1" "$tmp/f2"

# REQ-5
out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The Dockerfile check passes on the service Dockerfiles: exit code $rc"
case "$out" in *PASS*) ;; *) fail "The Dockerfile check passes on the service Dockerfiles: no PASS printed" ;; esac

# REQ-22
run_dir="$tmp/rundir"
mkdir -p "$run_dir"
for ctx in $(sed -n 's/^ *context: *\.\.\/\(.*\)$/\1/p' "$SCRIPT_DIR/../../docker-compose.yml"); do
  mkdir -p "$run_dir/$ctx"
  cp "$tmp/ok1" "$run_dir/$ctx/Dockerfile"
done
mkdir -p "$run_dir/migrate"
write_df bad '' 'USER root
'
cp "$tmp/bad" "$run_dir/migrate/Dockerfile"
out="$(BISHOP_RUN_DIR="$run_dir" bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The Dockerfile check reads the runner Dockerfile from the repository: exit code $rc: $out"
case "$out" in *PASS*) ;; *) fail "The Dockerfile check reads the runner Dockerfile from the repository: no PASS printed" ;; esac
[ -f "$SCRIPT_DIR/../../migrate/Dockerfile" ] || fail "The Dockerfile check reads the runner Dockerfile from the repository: migrate/Dockerfile is missing"

[ "$failed" -eq 0 ] && echo "PASS: dockerfile-non-root check behaves as specified"
exit "$failed"
