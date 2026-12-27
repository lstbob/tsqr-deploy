#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROBE="$SCRIPT_DIR/lib/amqp_probe.py"

if ! command -v docker >/dev/null 2>&1; then
  echo "FAIL: docker is not available" >&2
  exit 1
fi

if [ -n "${BISHOP_COMPOSE_PROJECT:-}" ]; then
  DC=(docker compose -p "$BISHOP_COMPOSE_PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/e2e/compose.e2e.yml")
  [ -n "${BISHOP_DEPLOY_ENV:-}" ] && DC+=(--env-file "$BISHOP_DEPLOY_ENV")
else
  DC=(docker compose -f "$ROOT/docker-compose.yml")
fi

failures=()
fail() { failures+=("$1"); }

finish() {
  if [ "${#failures[@]}" -gt 0 ]; then
    for f in "${failures[@]}"; do echo "FAIL: $f" >&2; done
    echo "FAIL"
    exit 1
  fi
  echo "PASS"
  exit 0
}

running="$("${DC[@]}" ps --services --status running 2>/dev/null)"
printf '%s\n' "$running" | grep -qx rabbitmq || { fail "rabbitmq is not running"; finish; }

declare -A PASSWORD_VAR=(
  [tsqr-tool-lib]=RABBITMQ_TOOL_LIB_PASSWORD
  [tsqr-autheo]=RABBITMQ_AUTHEO_PASSWORD
  [tsqr-identity]=RABBITMQ_IDENTITY_PASSWORD
)
declare -A PASSWORD
for u in "${!PASSWORD_VAR[@]}"; do
  PASSWORD[$u]="$("${DC[@]}" exec -T rabbitmq printenv "${PASSWORD_VAR[$u]}" 2>/dev/null | tr -d '\r\n')"
  [ -n "${PASSWORD[$u]}" ] || fail "rabbitmq has no value for ${PASSWORD_VAR[$u]}"
done
[ "${#failures[@]}" -eq 0 ] || finish

TUNNEL=""
for part in "${DC[@]}" exec -T rabbitmq bash -c 'exec 3<>/dev/tcp/127.0.0.1/5672 && { cat <&3 & exec cat >&3; }'; do
  TUNNEL+="$(printf '%q' "$part") "
done

probe() {
  local user="$1"
  shift
  AMQP_TUNNEL="$TUNNEL" AMQP_PASSWORD="${PASSWORD[$user]}" python3 -I "$PROBE" "$@" --user "$user" 2>&1 | tr -d '\r'
}

publish_expect() {
  local user="$1" key="$2" exchange="$3" expected="$4" got
  got="$(probe "$user" publish --exchange "$exchange" --key "$key" | tail -n 1)"
  case "$expected" in
    ACCEPTED) [ "$got" = "ACCEPTED" ] || fail "$user publishing '$key' to $exchange: expected ACCEPTED, got '$got'" ;;
    REFUSED) [ "$got" = "REFUSED 403" ] || fail "$user publishing '$key' to $exchange: expected REFUSED 403 (ACCESS_REFUSED), got '$got'" ;;
  esac
}

X=tsqr.integration-events

# REQ-10 and REQ-11
publish_expect tsqr-autheo UserEmailChanged "$X" REFUSED
publish_expect tsqr-tool-lib UserEmailChanged "$X" REFUSED
publish_expect tsqr-tool-lib AccountConfirmed "$X" REFUSED
publish_expect tsqr-identity AccountConfirmed "$X" REFUSED
publish_expect tsqr-autheo tool-library.return-reminder "$X" REFUSED

# REQ-12
publish_expect tsqr-tool-lib tool-library.pickup-due-reminder "$X" ACCEPTED
publish_expect tsqr-tool-lib tool-library.return-reminder "$X" ACCEPTED
publish_expect tsqr-identity UserEmailChanged "$X" ACCEPTED
publish_expect tsqr-autheo AccountConfirmed "$X" ACCEPTED

# REQ-14
got="$(probe tsqr-tool-lib get --queue tsqr-autheo.integration-events | tail -n 1)"
[ "$got" = "REFUSED 403" ] || fail "tsqr-tool-lib reading tsqr-autheo.integration-events: expected REFUSED 403, got '$got'"

# REQ-15
publish_expect tsqr-tool-lib UserEmailChanged amq.topic REFUSED

# REQ-2, REQ-3, REQ-9, REQ-16
users_out="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_users 2>/dev/null | tr -d '\r')"
for u in tsqr-tool-lib tsqr-autheo tsqr-identity; do
  line="$(printf '%s\n' "$users_out" | awk -F'\t' -v u="$u" '$1 == u { print $2 }')"
  if [ -z "$(printf '%s\n' "$users_out" | awk -F'\t' -v u="$u" '$1 == u')" ]; then
    fail "the broker has no user $u"
  elif [ "$line" != "[]" ]; then
    fail "user $u has tags: $line"
  fi
  tp="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_user_topic_permissions "$u" 2>/dev/null | tr -d '\r')"
  printf '%s\n' "$tp" | awk -F'\t' '$2 == "tsqr.integration-events" { found=1 } END { exit !found }' \
    || fail "user $u has no topic permission on tsqr.integration-events"
done

# REQ-17
admin="$("${DC[@]}" exec -T rabbitmq printenv RABBITMQ_DEFAULT_USER 2>/dev/null | tr -d '\r\n')"
seen=0
for _ in $(seq 1 30); do
  conns="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_connections user peer_host 2>/dev/null | tr -d '\r')"
  if printf '%s\n' "$conns" | awk -F'\t' '$1 == "tsqr-tool-lib" && $2 !~ /^(127\.|::1$|::ffff:127\.)/ { found=1 } END { exit !found }'; then seen=1; break; fi
  sleep 2
done
[ "$seen" = 1 ] || fail "tool-lib is not connected to the broker as tsqr-tool-lib"
if [ -n "$admin" ] && printf '%s\n' "$conns" | cut -f1 | grep -qxF -- "$admin"; then
  fail "a service is connected to the broker as the admin user $admin"
fi

finish
