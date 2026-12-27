#!/usr/bin/env bash
# Starts the broker, declares the topology and sets the service users from users.conf on every start.
set -euo pipefail

USERS_FILE="${TSQR_RABBITMQ_USERS_FILE:-/opt/tsqr-rabbitmq/users.conf}"
READY_FILE="${TSQR_RABBITMQ_READY_FILE:-/tmp/tsqr-rabbitmq-users-ready}"
DEFINITIONS_FILE="${TSQR_RABBITMQ_DEFINITIONS_FILE:-/tmp/tsqr-rabbitmq-definitions.json}"
EXCHANGE="tsqr.integration-events"

rm -f "$READY_FILE"

u_name=(); u_var=(); u_write=(); u_read=(); u_consumes=()
while read -r user var write read_pattern consumes _; do
  [[ -z "${user:-}" || "$user" == \#* ]] && continue
  if [[ -z "${!var:-}" ]]; then
    echo "rabbitmq entrypoint: $var is empty" >&2
    exit 1
  fi
  u_name+=("$user"); u_var+=("$var"); u_write+=("$write"); u_read+=("$read_pattern"); u_consumes+=("${consumes:--}")
done < "$USERS_FILE"

write_definitions() {
  local i user key keys q x d
  local queues="" exchanges="" bindings=""
  exchanges="{\"name\":\"$EXCHANGE\",\"vhost\":\"/\",\"type\":\"topic\",\"durable\":true,\"auto_delete\":false,\"internal\":false,\"arguments\":{}}"
  for i in "${!u_name[@]}"; do
    [[ "${u_consumes[$i]}" == "-" ]] && continue
    user="${u_name[$i]}"
    q="$user.integration-events"; x="$q.dlx"; d="$q.dlq"
    queues+="${queues:+,}{\"name\":\"$q\",\"vhost\":\"/\",\"durable\":true,\"auto_delete\":false,\"arguments\":{\"x-queue-type\":\"quorum\",\"x-delivery-limit\":5,\"x-dead-letter-exchange\":\"$x\"}}"
    queues+=",{\"name\":\"$d\",\"vhost\":\"/\",\"durable\":true,\"auto_delete\":false,\"arguments\":{\"x-queue-type\":\"quorum\"}}"
    exchanges+=",{\"name\":\"$x\",\"vhost\":\"/\",\"type\":\"fanout\",\"durable\":true,\"auto_delete\":false,\"internal\":false,\"arguments\":{}}"
    bindings+="${bindings:+,}{\"source\":\"$x\",\"vhost\":\"/\",\"destination\":\"$d\",\"destination_type\":\"queue\",\"routing_key\":\"\",\"arguments\":{}}"
    IFS=, read -ra keys <<< "${u_consumes[$i]}"
    for key in "${keys[@]}"; do
      bindings+=",{\"source\":\"$EXCHANGE\",\"vhost\":\"/\",\"destination\":\"$q\",\"destination_type\":\"queue\",\"routing_key\":\"$key\",\"arguments\":{}}"
    done
  done
  printf '{"exchanges":[%s],"queues":[%s],"bindings":[%s]}\n' "$exchanges" "$queues" "$bindings" > "$DEFINITIONS_FILE"
}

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
  write_definitions || return 1
  rabbitmqctl import_definitions "$DEFINITIONS_FILE" >/dev/null || return 1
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
    perm="^(${esc}\\.integration-events|${esc}\\.integration-events\\.dlq)\$"
    rabbitmqctl set_permissions -p / "$user" '^$' '^tsqr\.integration-events$' "$perm" || return 1
    rabbitmqctl set_topic_permissions -p / "$user" "$EXCHANGE" "$write" "$read_pattern" || return 1
  done
  touch "$READY_FILE" || return 1
}

if ! provision; then
  echo "rabbitmq entrypoint: declaring the topology or setting the service users failed" >&2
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
