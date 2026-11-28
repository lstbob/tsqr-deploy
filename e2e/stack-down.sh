#!/usr/bin/env bash
set -uo pipefail

P="${BSHIP_COMPOSE_PROJECT:-bship-e2e-${BSHIP_RUN_ID:-}}"
if [ "$P" != "bship-e2e-" ]; then
  docker compose -p "$P" down -v --remove-orphans >/dev/null 2>&1 || true
fi
exit 0
