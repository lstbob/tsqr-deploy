#!/usr/bin/env bash
set -uo pipefail

P="${BISHOP_COMPOSE_PROJECT:-bishop-e2e-${BISHOP_RUN_ID:-}}"
if [ "$P" != "bishop-e2e-" ]; then
  docker compose -p "$P" down -v --remove-orphans >/dev/null 2>&1 || true
fi
exit 0
