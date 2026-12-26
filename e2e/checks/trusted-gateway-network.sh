#!/usr/bin/env bash
# Each domain service trusts the address header of the gateway, so its rate limit counts each user separately.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "FAIL: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$ROOT/docker-compose.yml" <<'PY'
import sys
import yaml

NETWORK = "172.16.0.0/12"
# autheo trusts the header in its own code.
EXEMPT = {"autheo"}
services = yaml.safe_load(open(sys.argv[1]))["services"]
checked = {
    name: service["environment"]
    for name, service in services.items()
    if name not in EXEMPT and any(key.startswith("ConnectionStrings__") for key in service.get("environment", {}))
}
failures = [name for name, env in checked.items() if env.get("ForwardedHeaders__TrustedNetworks") != NETWORK]
if not checked:
    print("FAIL: docker-compose.yml has no domain service", file=sys.stderr)
for name in failures:
    print(f"FAIL: {name} does not trust {NETWORK}", file=sys.stderr)
sys.exit(1 if failures or not checked else 0)
PY
[ $? -eq 0 ] || exit 1
echo "PASS: trusted gateway network"
