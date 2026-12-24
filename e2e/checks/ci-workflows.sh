#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

if ! python3 -I -c 'import yaml' 2>/dev/null; then
  echo "ci-workflows: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
fi

python3 -I - "$ROOT" <<'PY'
import os
import re
import shutil
import subprocess
import sys
import tempfile

import yaml

root = sys.argv[1]
failures = []

EXPR = re.compile(r"\$\{\{\s*inputs\.([A-Za-z0-9_-]+)\s*\}\}")
ANY_EXPR = re.compile(r"\$\{\{.*?\}\}")
FAKE_DOTNET = """#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$FAKE_LOG"
if [ "$1" = list ]; then
  printf '%s\\n' "$FAKE_LIST_OUTPUT"
  exit "$FAKE_LIST_RC"
fi
exit 0
"""
VULN_OUTPUT = (
    "Project `Tsqr.Sample` has the following vulnerable packages\n"
    "   [net10.0]:\n"
    "   > Microsoft.OpenApi 2.0.0 High https://github.com/advisories/GHSA-v5pm-xwqc-g5wc"
)
CLEAN_OUTPUT = "The given project `Tsqr.Sample` has no vulnerable packages given the current sources."
NU1900_OUTPUT = "warning NU1900: Error occurred while getting package vulnerability data"


def fail(wf, msg):
    failures.append(f"{wf}: {msg}")


def load(path):
    with open(path, encoding="utf-8") as handle:
        return yaml.safe_load(handle)


def run_text(job):
    return "\n".join(str(s.get("run", "")) for s in job.get("steps", []))


def whole_text(job):
    return yaml.safe_dump(job)


def needs_of(job):
    needs = job.get("needs", [])
    return [needs] if isinstance(needs, str) else list(needs)


def find_step(steps, *needles):
    for index, step in enumerate(steps):
        text = str(step.get("run", ""))
        if all(needle in text for needle in needles):
            return index
    return None


def render(text, values):
    text = EXPR.sub(lambda match: values.get(match.group(1), ""), text)
    return ANY_EXPR.sub("", text)


def input_values(inputs):
    values = {}
    for key, spec in inputs.items():
        default = (spec or {}).get("default")
        if isinstance(default, bool):
            values[key] = "true" if default else "false"
        elif default is None:
            values[key] = ""
        else:
            values[key] = str(default)
    values["solution"] = "Tsqr.Sample.sln"
    return values


def run_step(step, values, fake):
    work = tempfile.mkdtemp(prefix="ci-gate-")
    try:
        fake_bin = os.path.join(work, "bin")
        os.mkdir(fake_bin)
        fake_path = os.path.join(fake_bin, "dotnet")
        with open(fake_path, "w", encoding="utf-8") as handle:
            handle.write(FAKE_DOTNET)
        os.chmod(fake_path, 0o755)
        script = os.path.join(work, "step.sh")
        with open(script, "w", encoding="utf-8") as handle:
            handle.write(render(str(step.get("run", "")), values))
        log_path = os.path.join(work, "dotnet.log")
        env = {
            "PATH": fake_bin + os.pathsep + os.environ.get("PATH", ""),
            "HOME": work,
            "FAKE_LOG": log_path,
            "FAKE_LIST_OUTPUT": fake["output"],
            "FAKE_LIST_RC": str(fake["rc"]),
        }
        for key, value in (step.get("env") or {}).items():
            env[key] = render(str(value), values)
        proc = subprocess.run(
            ["bash", "--noprofile", "--norc", "-eo", "pipefail", script],
            cwd=work,
            env=env,
            capture_output=True,
            text=True,
            timeout=120,
        )
        log = ""
        if os.path.exists(log_path):
            with open(log_path, encoding="utf-8") as handle:
                log = handle.read()
        return proc.returncode, proc.stdout + proc.stderr, log
    finally:
        shutil.rmtree(work, ignore_errors=True)


def check_dotnet_gates(wf, inputs, jobs):
    gate = inputs.get("warnings-as-errors")
    if not gate:
        fail(wf, "REQ-1: no input warnings-as-errors")
    else:
        if gate.get("type") != "boolean":
            fail(wf, "REQ-1: input warnings-as-errors is not boolean")
        if gate.get("default") is not True:
            fail(wf, "REQ-1: input warnings-as-errors does not default to true")

    bt = jobs.get("build-test")
    if not isinstance(bt, dict):
        fail(wf, "REQ-2: no job build-test")
        return
    steps = bt.get("steps") or []
    restore = find_step(steps, "dotnet restore")
    vuln = find_step(steps, "dotnet list", "package", "--vulnerable", "--include-transitive")
    build = find_step(steps, "dotnet build")

    if vuln is None:
        fail(wf, "REQ-2: no step runs dotnet list package --vulnerable --include-transitive")
    elif restore is None or build is None or not restore < vuln < build:
        fail(wf, "REQ-2: the vulnerable-package step is not between the restore step and the build step")

    if build is None:
        fail(wf, "REQ-3: no step runs dotnet build")
    elif "warnings-as-errors" not in yaml.safe_dump(steps[build]):
        fail(wf, "REQ-3: the build step does not use the input warnings-as-errors")

    if build is not None:
        for on, expect in (("true", True), ("false", False)):
            values = input_values(inputs)
            values["warnings-as-errors"] = on
            rc, out, log = run_step(steps[build], values, {"output": "", "rc": 0})
            if rc != 0:
                fail(wf, f"REQ-3: the build step exits {rc} when warnings-as-errors is {on}: {out.strip()}")
            if ("-warnaserror" in log) != expect:
                fail(wf, f"REQ-3: the build step has the wrong -warnaserror state when warnings-as-errors is {on}")

    if vuln is None:
        return
    values = input_values(inputs)
    cases = (
        ("REQ-4", "vulnerable package", {"output": VULN_OUTPUT, "rc": 0}, lambda rc: rc != 0),
        ("REQ-5", "clean solution", {"output": CLEAN_OUTPUT, "rc": 0}, lambda rc: rc == 0),
        ("REQ-6", "failed list command", {"output": "", "rc": 1}, lambda rc: rc != 0),
        ("REQ-7", "vulnerability data that cannot be read", {"output": NU1900_OUTPUT, "rc": 0}, lambda rc: rc != 0),
    )
    for req, label, fake, ok in cases:
        rc, out, _ = run_step(steps[vuln], values, fake)
        if not ok(rc):
            fail(wf, f"{req}: the vulnerability step with a {label} exits {rc}: {out.strip()}")


def check(name):
    path = os.path.join(root, ".github", "workflows", name)
    try:
        doc = load(path)
    except Exception as exc:
        fail(name, f"cannot read workflow: {exc}")
        return
    on = doc.get("on", doc.get(True)) or {}
    inputs = (on.get("workflow_call") or {}).get("inputs") or {}
    jobs = doc.get("jobs") or {}

    if name == "dotnet-ci.yml":
        check_dotnet_gates(name, inputs, jobs)

    e2e_in = inputs.get("e2e")
    if not e2e_in:
        fail(name, "REQ-1: no input e2e")
    else:
        if e2e_in.get("type") != "boolean":
            fail(name, "REQ-1: input e2e is not boolean")
        if e2e_in.get("default") is not False:
            fail(name, "REQ-5: input e2e does not default to false")
    for key in ("e2e-project", "deploy-ref"):
        if key not in inputs:
            fail(name, f"REQ-1: no input {key}")

    job = jobs.get("e2e")
    if not isinstance(job, dict):
        fail(name, "REQ-1: no job e2e")
        return
    if "build-test" not in needs_of(job):
        fail(name, "REQ-1: job e2e does not need build-test")
    if "inputs.e2e" not in str(job.get("if", "")):
        fail(name, "REQ-5: job e2e has no condition on inputs.e2e")

    bt = jobs.get("build-test") or {}
    if "needs" in bt:
        fail(name, "REQ-5: job build-test has a dependency")
    if "if" in bt:
        fail(name, "REQ-5: job build-test has a condition")

    steps = job.get("steps") or []
    runs = run_text(job)

    if not any(
        "e2e/stack-up.sh" in str(s.get("run", ""))
        and "BISHOP_ENV" in str(s.get("run", ""))
        and "GITHUB_ENV" in str(s.get("run", ""))
        for s in steps
    ):
        fail(name, "REQ-2: no step runs e2e/stack-up.sh and writes BISHOP_ENV lines to GITHUB_ENV")

    checkouts = [
        s for s in steps if str(s.get("uses", "")).startswith("actions/checkout@")
    ]
    if not any("SERVICE_DIR" in str((s.get("with") or {}).get("path", "")) for s in checkouts):
        fail(name, "REQ-3: no checkout of the caller into SERVICE_DIR")
    if not any((s.get("with") or {}).get("repository") == "lstbob/tsqr-deploy" for s in checkouts):
        fail(name, "REQ-3: no checkout of lstbob/tsqr-deploy")
    if "e2e/ci-prepare.sh" not in runs:
        fail(name, "REQ-3: no step runs e2e/ci-prepare.sh")

    if "inputs.e2e-project" not in runs and "E2E_PROJECT" not in runs and not any(
        "inputs.e2e-project" in str(s.get("env", "")) for s in steps
    ):
        fail(name, "REQ-4: no test step uses the input e2e-project")
    if "tsqr-e2e" in whole_text(job):
        fail(name, "REQ-4: job e2e mentions tsqr-e2e")

    if not steps:
        fail(name, "REQ-6: job e2e has no steps")
    else:
        last = steps[-1]
        if "e2e/stack-down.sh" not in str(last.get("run", "")):
            fail(name, "REQ-6: the last step does not run e2e/stack-down.sh")
        if str(last.get("if", "")).strip() not in ("always()", "${{ always() }}"):
            fail(name, "REQ-6: the last step has no condition always()")

    uploads = {}
    for s in steps:
        if str(s.get("uses", "")).startswith("actions/upload-artifact@"):
            uploads[(s.get("with") or {}).get("name")] = str(s.get("if", "")).strip()
    for artifact in ("e2e-results", "e2e-service-logs"):
        if artifact not in uploads:
            fail(name, f"REQ-7: no upload of artifact {artifact}")
        elif uploads[artifact] not in ("always()", "${{ always() }}"):
            fail(name, f"REQ-7: upload of {artifact} has no condition always()")


for wf in ("dotnet-ci.yml", "node-ci.yml"):
    check(wf)

prepare = os.path.join(root, "e2e", "ci-prepare.sh")
if not os.path.isfile(prepare):
    fail("ci-prepare.sh", "REQ-3: e2e/ci-prepare.sh does not exist")
else:
    with open(prepare, encoding="utf-8") as handle:
        if "--branch develop" not in handle.read():
            fail("ci-prepare.sh", "REQ-3: no clone with --branch develop")

for line in failures:
    print(line, file=sys.stderr)
sys.exit(1 if failures else 0)
PY
static_rc=$?
[ "$static_rc" -eq 0 ] || exit 1

PREPARE="$ROOT/e2e/ci-prepare.sh"
[ -f "$PREPARE" ] || { echo "ci-prepare: $PREPARE does not exist" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/stack/tsqr-deploy"
cp "$ROOT/.env.example" "$TMP/stack/tsqr-deploy/.env.example"
for repo in tsqr-autheo tsqr-identity tsqr-tool-lib tsqr-support tsqr-soup-kitchen tsqr-communities tsqr-learning tsqr-gateway tsqr-ui; do
  mkdir -p "$TMP/stack/$repo"
done

if ! (cd "$TMP" && bash "$PREPARE" stack out.env >"$TMP/prepare.log" 2>&1); then
  echo "ci-prepare: e2e/ci-prepare.sh failed" >&2
  cat "$TMP/prepare.log" >&2
  exit 1
fi

ENV_FILE="$TMP/out.env"
[ -f "$ENV_FILE" ] || { echo "ci-prepare: env file was not written" >&2; exit 1; }

mode="$(stat -c '%a' "$ENV_FILE")"
[ "$mode" = "600" ] || { echo "ci-prepare: env file mode is $mode, not 600" >&2; exit 1; }

if grep -q 'CHANGE_ME_' "$ENV_FILE"; then
  echo "ci-prepare: env file still has a CHANGE_ME_ placeholder" >&2
  exit 1
fi

for key in JWT_PRIVATE_KEY_FILE JWT_PUBLIC_KEY_BASE64 INTERNAL_API_KEY GATEWAY_SERVICE_CREDENTIAL IDENTITY_SERVICE_CREDENTIAL; do
  value="$(grep "^$key=" "$ENV_FILE" | head -n1 | cut -d= -f2-)"
  [ -n "$value" ] || { echo "ci-prepare: env file has no value for $key" >&2; exit 1; }
done

if [ "$(sed -n 's/^GATEWAY_SERVICE_CREDENTIAL=//p' "$ENV_FILE")" = "$(sed -n 's/^IDENTITY_SERVICE_CREDENTIAL=//p' "$ENV_FILE")" ]; then
  echo "ci-prepare: the gateway and identity have the same service credential" >&2
  exit 1
fi

KEY_FILE="$(grep '^JWT_PRIVATE_KEY_FILE=' "$ENV_FILE" | head -n1 | cut -d= -f2-)"
[ -f "$KEY_FILE" ] || { echo "ci-prepare: key file $KEY_FILE does not exist" >&2; exit 1; }
[ "$(head -n1 "$KEY_FILE")" = "-----BEGIN PRIVATE KEY-----" ] || { echo "ci-prepare: key file has no PEM header" >&2; exit 1; }
if grep -q '^JWT_PRIVATE_KEY_BASE64=' "$ENV_FILE"; then
  echo "ci-prepare: env file has JWT_PRIVATE_KEY_BASE64" >&2
  exit 1
fi

exit 0
