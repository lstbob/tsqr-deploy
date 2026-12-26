#!/usr/bin/env bash
# The normal stack takes its SMTP settings from .env and has no mail catcher. The e2e stack sends every email to the mail catcher.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "FAIL: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$ROOT" <<'PY'
import re
import sys
import yaml


class Loader(yaml.SafeLoader):
    pass


Loader.add_constructor("!reset", lambda loader, node: None)
Loader.add_constructor("!override", lambda loader, node: loader.construct_sequence(node, deep=True))

root = sys.argv[1]
base, e2e = (
    yaml.load(open(f"{root}/{name}"), Loader=Loader)["services"]
    for name in ("docker-compose.yml", "e2e/compose.e2e.yml")
)
env_file = open(f"{root}/.env.example").read()
SETTINGS = {
    "Email__SmtpHost": "SMTP_HOST",
    "Email__SmtpPort": "SMTP_PORT",
    "Email__SmtpUseSsl": "SMTP_USE_SSL",
    "Email__SmtpUserName": "SMTP_USERNAME",
    "Email__SmtpPassword": "SMTP_PASSWORD",
    "Email__FromAddress": "EMAIL_FROM_ADDRESS",
}
LINKS = {
    "autheo": ("Email__PasswordResetUrl", "/reset-password"),
    "identity": ("Email__ConfirmationUrl", "/portal/profile/confirm-email"),
}
failures = []
if "mail" in base or any("mailpit" in str((s or {}).get("image", "")) for s in base.values()):
    failures.append("docker-compose.yml has a mail catcher")
for name, (key, path) in LINKS.items():
    env = base[name]["environment"]
    for setting, variable in SETTINGS.items():
        if not str(env.get(setting, "")).startswith("${" + variable):
            failures.append(f"docker-compose.yml: {name} does not take {setting} from {variable}")
        if not re.search(rf"^{variable}=", env_file, re.M):
            failures.append(f".env.example has no {variable}")
    if not re.fullmatch(r"\$\{PUBLIC_UI_URL:-[^}]+\}" + re.escape(path), str(env.get(key))):
        failures.append(f"docker-compose.yml: {name} has a wrong {key}")
    if e2e[name]["environment"].get("Email__SmtpHost") != "mail":
        failures.append(f"compose.e2e.yml: {name} does not send to the mail catcher")
for line in dict.fromkeys(failures):
    print(f"FAIL: {line}", file=sys.stderr)
sys.exit(1 if failures else 0)
PY
[ $? -eq 0 ] || exit 1
echo "PASS: email settings"
