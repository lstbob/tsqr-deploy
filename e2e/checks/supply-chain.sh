#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

python3 -I -c 'import yaml' 2>/dev/null || {
  echo "supply-chain: python3 module yaml (PyYAML) is not installed" >&2
  exit 1
}

python3 -I - "$ROOT" <<'PY'
import glob
import os
import re
import sys
import yaml

root = sys.argv[1]
failures = []
IMAGE = re.compile(r"^\S+@sha256:[0-9a-f]{64}$")
ACTION = re.compile(r"^\S+@[0-9a-f]{40}$")


class Loader(yaml.SafeLoader):
    pass


def tagged(loader, node):
    if isinstance(node, yaml.SequenceNode):
        return loader.construct_sequence(node, deep=True)
    if isinstance(node, yaml.MappingNode):
        return loader.construct_mapping(node, deep=True)
    return loader.construct_scalar(node)


Loader.add_constructor("!reset", tagged)
Loader.add_constructor("!override", tagged)


def load(path):
    try:
        with open(path) as handle:
            doc = yaml.load(handle, Loader=Loader)
    except Exception:
        failures.append(f"{path}: cannot read file")
        return None
    if not isinstance(doc, dict):
        failures.append(f"{path}: cannot read file")
        return None
    return doc


def walk(node):
    if isinstance(node, dict):
        for key, value in node.items():
            yield key, value
            yield from walk(value)
    elif isinstance(node, list):
        for item in node:
            yield from walk(item)


def perm(block, name):
    if isinstance(block, dict):
        return block.get(name)
    return None


for rel in ("docker-compose.yml", os.path.join("e2e", "compose.e2e.yml")):
    path = os.path.join(root, rel)
    if not os.path.exists(path):
        continue
    doc = load(path)
    for name, svc in ((doc or {}).get("services") or {}).items():
        if isinstance(svc, dict) and "image" in svc:
            image = str(svc["image"])
            if not IMAGE.match(image):
                failures.append(f"{rel}: service {name} image is not pinned by sha256 digest: {image}")

workflow_dir = os.path.join(root, ".github", "workflows")
for path in sorted(glob.glob(os.path.join(workflow_dir, "*.yml"))):
    doc = load(path)
    for key, value in walk(doc or {}):
        if key == "uses" and isinstance(value, str):
            if value.startswith("./") or value.startswith("docker://"):
                continue
            if not ACTION.match(value):
                failures.append(f"{os.path.basename(path)}: action is not pinned to a commit SHA: {value}")

LANGUAGES = {"dotnet-ci.yml": "csharp", "node-ci.yml": "javascript-typescript"}
for fname, language in LANGUAGES.items():
    path = os.path.join(workflow_dir, fname)
    if not os.path.exists(path):
        failures.append(f"{fname}: workflow is missing")
        continue
    doc = load(path)
    if doc is None:
        continue
    jobs = doc.get("jobs") or {}
    if perm(doc.get("permissions"), "packages") == "write" or doc.get("permissions") == "write-all":
        failures.append(f"{fname}: top-level permissions have packages: write")
    for jname, job in jobs.items():
        job = job or {}
        jp = job.get("permissions")
        if jname != "publish-image" and (perm(jp, "packages") == "write" or jp == "write-all"):
            failures.append(f"{fname}: job {jname} has packages: write")
    for jname in ("build-test", "e2e"):
        if perm((jobs.get(jname) or {}).get("permissions"), "packages") != "read":
            failures.append(f"{fname}: job {jname} lacks packages: read")

    publish = jobs.get("publish-image")
    if not isinstance(publish, dict):
        failures.append(f"{fname}: job publish-image is missing")
    else:
        if perm(publish.get("permissions"), "packages") != "write":
            failures.append(f"{fname}: job publish-image lacks packages: write")
        needs = publish.get("needs")
        needs = [needs] if isinstance(needs, str) else (needs or [])
        if "build-test" not in needs:
            failures.append(f"{fname}: job publish-image does not need build-test")
        cond = re.sub(r"\s+", " ", str(publish.get("if", "")))
        if "github.event_name == 'push'" not in cond:
            failures.append(f"{fname}: job publish-image has no condition on the push event")
        if "github.ref == format('refs/heads/{0}', github.event.repository.default_branch)" not in cond:
            failures.append(f"{fname}: job publish-image has no condition on the default branch")

    build = jobs.get("build-test") or {}
    trivy_ok = False
    for step in build.get("steps") or []:
        uses = str((step or {}).get("uses", ""))
        if uses.startswith("aquasecurity/trivy-action@"):
            w = step.get("with") or {}
            sev = {s.strip() for s in str(w.get("severity", "")).split(",")}
            if sev == {"HIGH", "CRITICAL"} and str(w.get("exit-code")) == "1":
                trivy_ok = True
    if not trivy_ok:
        failures.append(f"{fname}: build-test has no Trivy step with severity HIGH,CRITICAL and exit-code 1")

    codeql = jobs.get("codeql")
    if not isinstance(codeql, dict):
        failures.append(f"{fname}: job codeql is missing")
    else:
        if perm(codeql.get("permissions"), "security-events") != "write":
            failures.append(f"{fname}: job codeql lacks security-events: write")
        langs, analyze = set(), False
        for step in codeql.get("steps") or []:
            uses = str((step or {}).get("uses", ""))
            if uses.startswith("github/codeql-action/init@"):
                langs |= {s.strip() for s in str((step.get("with") or {}).get("languages", "")).split(",")}
            if uses.startswith("github/codeql-action/analyze@"):
                analyze = True
        if language not in langs:
            failures.append(f"{fname}: job codeql does not analyse {language}")
        if not analyze:
            failures.append(f"{fname}: job codeql has no analyze step")


def check_dependabot(path, label, required):
    if not os.path.exists(path):
        failures.append(f"{label}: file is missing")
        return
    doc = load(path)
    if doc is None:
        return
    if doc.get("version") != 2:
        failures.append(f"{label}: version is not 2")
    seen = set()
    for entry in doc.get("updates") or []:
        entry = entry or {}
        eco = entry.get("package-ecosystem")
        seen.add(eco)
        if entry.get("target-branch") != "develop":
            failures.append(f"{label}: entry {eco} has no target-branch develop")
        if not (entry.get("schedule") or {}).get("interval"):
            failures.append(f"{label}: entry {eco} has no schedule interval")
    for eco in required:
        if eco not in seen:
            failures.append(f"{label}: ecosystem {eco} is missing")


check_dependabot(os.path.join(root, ".github", "dependabot.yml"), ".github/dependabot.yml",
                 ["github-actions", "docker-compose", "nuget"])
check_dependabot(os.path.join(root, "templates", "dependabot", "dotnet.yml"),
                 "templates/dependabot/dotnet.yml", ["github-actions", "docker", "nuget"])
check_dependabot(os.path.join(root, "templates", "dependabot", "node.yml"),
                 "templates/dependabot/node.yml", ["github-actions", "docker", "npm"])

if failures:
    for line in failures:
        print(f"FAIL: {line}")
    sys.exit(1)
print("PASS: supply chain check")
PY
