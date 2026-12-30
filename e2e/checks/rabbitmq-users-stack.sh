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
  [tsqr-communities]=RABBITMQ_COMMUNITIES_PASSWORD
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

probe_last() { probe "$@" | tail -n 1; }

expect_refused() {
  local what="$1" got="$2"
  [ "$got" = "REFUSED 403" ] || fail "$what: expected REFUSED 403 (ACCESS_REFUSED), got '$got'"
}

# A service user cannot declare an exchange
for row in "tsqr-tool-lib tsqr-tool-lib.integration-events" "tsqr-autheo tsqr-autheo.integration-events.dlx" "tsqr-identity tsqr-identity.integration-events.dlx" "tsqr-communities tsqr-communities.integration-events.dlx"; do
  set -- $row
  expect_refused "$1 declaring the exchange $2" "$(probe_last "$1" declare-exchange --exchange "$2")"
done

# A service user cannot bind an exchange
for u in tsqr-autheo tsqr-identity; do
  expect_refused "$u binding $u.integration-events.dlx to $X" "$(probe_last "$u" bind-exchange --source "$u.integration-events.dlx" --exchange "$X")"
done

# A service user cannot delete the integration exchange
for u in tsqr-tool-lib tsqr-autheo tsqr-identity tsqr-communities; do
  expect_refused "$u deleting $X" "$(probe_last "$u" delete-exchange --exchange "$X")"
done

# A service user cannot publish to its dead-letter exchange
for u in tsqr-autheo tsqr-identity; do
  expect_refused "$u publishing to $u.integration-events.dlx" "$(probe_last "$u" publish --exchange "$u.integration-events.dlx" --key UserEmailChanged)"
done

# The Tool Library reminders still reach the broker
got="$(probe tsqr-tool-lib publish --exchange "$X" --key tool-library.pickup-due-reminder --key tool-library.return-reminder)"
[ "$got" = "$(printf 'ACCEPTED\nACCEPTED')" ] || fail "tsqr-tool-lib publishing both reminders: expected two ACCEPTED, got '$got'"

# A service cannot publish the events of another service
publish_expect tsqr-autheo UserEmailChanged "$X" REFUSED
publish_expect tsqr-tool-lib UserEmailChanged "$X" REFUSED
publish_expect tsqr-tool-lib AccountConfirmed "$X" REFUSED
publish_expect tsqr-identity AccountConfirmed "$X" REFUSED
publish_expect tsqr-autheo tool-library.return-reminder "$X" REFUSED

# The Tool Library still cannot publish the user events
publish_expect tsqr-tool-lib UserRegistered "$X" REFUSED
publish_expect tsqr-tool-lib UserNameChanged "$X" REFUSED

# A service user can publish the events it owns
publish_expect tsqr-identity UserEmailChanged "$X" ACCEPTED
publish_expect tsqr-autheo AccountConfirmed "$X" ACCEPTED

# Communities publishes only the two member events
publish_expect tsqr-communities MemberJoinedCommunity "$X" ACCEPTED
publish_expect tsqr-communities MemberLeftCommunity "$X" ACCEPTED
for k in UserEmailChanged AccountConfirmed tool-library.return-reminder MemberJoinedCommunityX; do
  publish_expect tsqr-communities "$k" "$X" REFUSED
done
for u in tsqr-autheo tsqr-identity tsqr-tool-lib; do
  for k in MemberJoinedCommunity MemberLeftCommunity; do
    publish_expect "$u" "$k" "$X" REFUSED
  done
done
expect_refused "tsqr-communities reading tsqr-autheo.integration-events" "$(probe_last tsqr-communities get --queue tsqr-autheo.integration-events)"

# A service user cannot publish to another exchange
publish_expect tsqr-tool-lib UserEmailChanged amq.topic REFUSED

# The Tool Library can read its own queues
for u in tsqr-tool-lib tsqr-autheo tsqr-identity; do
  for q in "$u.integration-events" "$u.integration-events.dlq"; do
    got="$(probe_last "$u" get --queue "$q")"
    [ "$got" = "ACCEPTED" ] || fail "$u reading $q: expected ACCEPTED, got '$got'"
  done
done

# A service user cannot read the queues of another service
expect_refused "tsqr-tool-lib reading tsqr-autheo.integration-events" "$(probe_last tsqr-tool-lib get --queue tsqr-autheo.integration-events)"
expect_refused "tsqr-tool-lib reading tsqr-autheo.integration-events.dlq" "$(probe_last tsqr-tool-lib get --queue tsqr-autheo.integration-events.dlq)"
expect_refused "tsqr-autheo reading tsqr-identity.integration-events.dlq" "$(probe_last tsqr-autheo get --queue tsqr-identity.integration-events.dlq)"

# Other services cannot read the queues of the Tool Library
for u in tsqr-autheo tsqr-identity; do
  for q in tsqr-tool-lib.integration-events tsqr-tool-lib.integration-events.dlq; do
    expect_refused "$u reading $q" "$(probe_last "$u" get --queue "$q")"
  done
done

# The running broker has the queue and its bindings
queues_out="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_queues name type 2>/dev/null | tr -d '\r')"
printf '%s\n' "$queues_out" | awk -F'\t' '$1 == "tsqr-tool-lib.integration-events" && $2 == "quorum" { found=1 } END { exit !found }' \
  || fail "tsqr-tool-lib.integration-events is not a quorum queue"
printf '%s\n' "$queues_out" | awk -F'\t' '$1 == "tsqr-tool-lib.integration-events.dlq" { found=1 } END { exit !found }' \
  || fail "tsqr-tool-lib.integration-events.dlq does not exist"
bindings_out="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_bindings source_name destination_name destination_kind routing_key 2>/dev/null | tr -d '\r')"
tl_keys="$(printf '%s\n' "$bindings_out" | awk -F'\t' -v x="$X" '$1 == x && $2 == "tsqr-tool-lib.integration-events" && $3 == "queue" { print $4 }' | sort | paste -sd, -)"
[ "$tl_keys" = "UserNameChanged,UserRegistered" ] \
  || fail "tsqr-tool-lib.integration-events is bound to $X with the routing keys '$tl_keys', expected UserNameChanged,UserRegistered"

users_out="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_users 2>/dev/null | tr -d '\r')"
for u in tsqr-tool-lib tsqr-autheo tsqr-identity tsqr-communities; do
  if [ -z "$(printf '%s\n' "$users_out" | awk -F'\t' -v u="$u" '$1 == u')" ]; then
    fail "the broker has no user $u"
  fi
  line="$(printf '%s\n' "$users_out" | awk -F'\t' -v u="$u" '$1 == u { print $2 }')"
  [ "$line" = "[]" ] || fail "user $u has tags: $line"
  tp="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_user_topic_permissions "$u" 2>/dev/null | tr -d '\r')"
  printf '%s\n' "$tp" | awk -F'\t' '$2 == "tsqr.integration-events" { found=1 } END { exit !found }' \
    || fail "user $u has no topic permission on tsqr.integration-events"
done

cq="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_queues name 2>/dev/null | tr -d '\r' | grep -c '^tsqr-communities')"
[ "$cq" = 0 ] || fail "the broker has a queue for tsqr-communities"

ccid="$("${DC[@]}" ps -q communities 2>/dev/null)"
if [ -z "$ccid" ]; then
  fail "communities has no container"
else
  chealth="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$ccid" 2>/dev/null)"
  [ "$chealth" = "healthy" ] || fail "communities health is '${chealth:-none}'"
fi

# The stack starts with the current Tool Library
admin="$("${DC[@]}" exec -T rabbitmq printenv RABBITMQ_DEFAULT_USER 2>/dev/null | tr -d '\r\n')"
seen=0
for _ in $(seq 1 30); do
  conns="$("${DC[@]}" exec -T rabbitmq rabbitmqctl -q list_connections user peer_host 2>/dev/null | tr -d '\r')"
  if printf '%s\n' "$conns" | awk -F'\t' '$1 == "tsqr-tool-lib" && $2 !~ /^(127\.|::1$|::ffff:127\.)/ { found=1 } END { exit !found }'; then seen=1; break; fi
  sleep 2
done
[ "$seen" = 1 ] || fail "tool-lib is not connected to the broker as tsqr-tool-lib"
toollib_log="$("${DC[@]}" logs --no-color tool-lib 2>&1 | tr -d '\r')"
if printf '%s\n' "$toollib_log" | grep -qi 'retrying exchange declaration\|ACCESS_REFUSED'; then
  fail "the tool-lib log shows a refused exchange declaration or ACCESS_REFUSED"
fi
if [ -n "$admin" ] && printf '%s\n' "$conns" | cut -f1 | grep -qxF -- "$admin"; then
  fail "a service is connected to the broker as the admin user $admin"
fi

finish
