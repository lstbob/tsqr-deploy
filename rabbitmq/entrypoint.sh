#!/usr/bin/env bash
# Starts the broker and sets the service users from users.conf on every start.
set -euo pipefail

USERS_FILE="${TSQR_RABBITMQ_USERS_FILE:-/opt/tsqr-rabbitmq/users.conf}"
READY_FILE="${TSQR_RABBITMQ_READY_FILE:-/tmp/tsqr-rabbitmq-users-ready}"
EXCHANGE="tsqr.integration-events"

rm -f "$READY_FILE"

u_name=(); u_var=(); u_write=(); u_read=()
while read -r user var write read_pattern _; do
  [[ -z "${user:-}" || "$user" == \#* ]] && continue
  if [[ -z "${!var:-}" ]]; then
    echo "rabbitmq entrypoint: $var is empty" >&2
    exit 1
  fi
  u_name+=("$user"); u_var+=("$var"); u_write+=("$write"); u_read+=("$read_pattern")
done < "$USERS_FILE"

docker-entrypoint.sh "$@" &
server=$!
trap 'kill -TERM "$server" 2>/dev/null || true' TERM INT

provision() {
  local attempt
  for attempt in $(seq 60); do
    kill -0 "$server" 2>/dev/null || return 1
    rabbitmqctl await_startup 2>/dev/null && break
    [[ $attempt -lt 60 ]] || return 1
    sleep 2
  done
  rabbitmqctl eval "rabbit_exchange:declare(rabbit_misc:r(<<\"/\">>, exchange, <<\"$EXCHANGE\">>), topic, true, false, false, [], <<\"tsqr-provisioning\">>)." >/dev/null || return 1
  local existing i user var write read_pattern esc perm
  existing="$(rabbitmqctl -q list_users | cut -f1)" || return 1
  for i in "${!u_name[@]}"; do
    user="${u_name[$i]}"; var="${u_var[$i]}"; write="${u_write[$i]}"; read_pattern="${u_read[$i]}"
    if grep -qxF -- "$user" <<< "$existing"; then
      printf '%s' "${!var}" | rabbitmqctl change_password "$user" || return 1
    else
      printf '%s' "${!var}" | rabbitmqctl add_user "$user" || return 1
    fi
    rabbitmqctl set_user_tags "$user" || return 1
    esc="${user//./\\.}"
    perm="^(tsqr\\.integration-events|${esc}\\.integration-events|${esc}\\.integration-events\\.dlx|${esc}\\.integration-events\\.dlq)\$"
    rabbitmqctl set_permissions -p / "$user" "$perm" "$perm" "$perm" || return 1
    rabbitmqctl set_topic_permissions -p / "$user" "$EXCHANGE" "$write" "$read_pattern" || return 1
  done
  touch "$READY_FILE" || return 1
}

if ! provision; then
  echo "rabbitmq entrypoint: setting the service users failed" >&2
  rm -f "$READY_FILE"
  kill -TERM "$server" 2>/dev/null || true
  wait "$server" || true
  exit 1
fi

status=0
wait "$server" || status=$?
if [[ $status -gt 128 ]]; then
  # a forwarded signal interrupts the first wait; wait for the server to finish
  status=0
  wait "$server" 2>/dev/null || status=$?
fi
exit "$status"
