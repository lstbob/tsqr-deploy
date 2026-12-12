#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$SCRIPT_DIR/supply-chain.sh"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DIGEST=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

PUB_IF_OK="github.event_name == 'push' && github.ref == format('refs/heads/{0}', github.event.repository.default_branch) && inputs.push-image"

# gen_workflow FILE LANGUAGE ; knobs come from the environment
gen_workflow() {
  local f="$1" lang="$2"
  local top="${TOP_EXTRA:-}" bt="${BT_PKG:-read}" e2e="${E2E_PKG:-read}"
  local ref="${ACTION_REF:-$SHA}"
  local pub_if="${PUB_IF:-$PUB_IF_OK}"
  {
    cat <<YML
name: CI
on:
  workflow_call:
    inputs:
      push-image:
        type: boolean
        default: false
      dockerfile:
        type: string
        default: ""
      e2e:
        type: boolean
        default: false
permissions:
  contents: read
$top
jobs:
  build-test:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: $bt
    steps:
      - uses: actions/checkout@$ref
YML
    if [ "${TRIVY:-yes}" = yes ]; then
      cat <<YML
      - uses: aquasecurity/trivy-action@$SHA
        with:
          image-ref: "img:tag"
          severity: "${TRIVY_SEV:-HIGH,CRITICAL}"
          exit-code: "${TRIVY_EXIT:-1}"
YML
    fi
    cat <<YML
  publish-image:
    needs: build-test
    if: $pub_if
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    steps:
      - uses: actions/checkout@$SHA
  e2e:
    needs: build-test
    if: inputs.e2e
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: $e2e
    steps:
      - uses: actions/checkout@$SHA
YML
    if [ "${CODEQL:-yes}" = yes ]; then
      cat <<YML
  codeql:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      actions: read
      packages: read
      security-events: write
    steps:
      - uses: github/codeql-action/init@$SHA
        with:
          languages: $lang
      - uses: github/codeql-action/analyze@$SHA
YML
    fi
  } > "$f"
}

# make_root DIR : writes a valid fixture folder
make_root() {
  local d="$1"
  mkdir -p "$d/.github/workflows" "$d/templates/dependabot" "$d/e2e"
  printf 'services:\n  db:\n    image: postgres:16@sha256:%s\n' "$DIGEST" > "$d/docker-compose.yml"
  printf 'services:\n  db:\n    environment: {A: b}\n' > "$d/e2e/compose.e2e.yml"
  (gen_workflow "$d/.github/workflows/dotnet-ci.yml" csharp)
  (gen_workflow "$d/.github/workflows/node-ci.yml" javascript-typescript)
  dependabot_file "$d/.github/dependabot.yml" github-actions docker-compose nuget
  dependabot_file "$d/templates/dependabot/dotnet.yml" github-actions docker nuget
  dependabot_file "$d/templates/dependabot/node.yml" github-actions docker npm
}

dependabot_file() {
  local f="$1"; shift
  printf 'version: 2\nupdates:\n' > "$f"
  local eco
  for eco in "$@"; do
    printf '  - package-ecosystem: %s\n    directory: "/"\n    target-branch: develop\n    schedule:\n      interval: weekly\n' "$eco" >> "$f"
  done
}

run_check() { out="$(bash "$CHECK" "$1" 2>&1)"; rc=$?; }

expect_pass() {
  run_check "$2"
  [ "$rc" -eq 0 ] || fail "$1: exit code $rc"
  case "$out" in *PASS*) ;; *) fail "$1: no PASS printed" ;; esac
}

expect_fail() {
  run_check "$2"
  [ "$rc" -ne 0 ] || fail "$1: exit code is 0"
  case "$out" in *FAIL*) ;; *) fail "$1: no FAIL printed" ;; esac
}

# REQ-8
make_root "$tmp/ok"
expect_pass "The check passes on a valid fixture" "$tmp/ok"

# REQ-1, REQ-8
for image in "postgres:16" "postgres:16@sha256:abc"; do
  make_root "$tmp/img"
  printf 'services:\n  db:\n    image: %s\n' "$image" > "$tmp/img/docker-compose.yml"
  expect_fail "A compose image without a digest fails the check: $image" "$tmp/img"
  rm -rf "$tmp/img"
done
make_root "$tmp/img"
printf 'services:\n  db:\n    image: postgres:16@sha256:%s\n' "$DIGEST" > "$tmp/img/docker-compose.yml"
expect_pass "A compose image with a 64 character digest passes" "$tmp/img"
printf 'services:\n  db:\n    image: x\n' > "$tmp/img/e2e/compose.e2e.yml"
expect_fail "An unpinned image in the e2e compose file fails the check" "$tmp/img"
rm -rf "$tmp/img"

# REQ-1
python3 -I - "$ROOT/docker-compose.yml" <<'PY' || fail "The images of the repository are pinned"
import re, sys, yaml
with open(sys.argv[1]) as f:
    services = yaml.safe_load(f)["services"]
images = [s["image"] for s in services.values() if "image" in s]
sys.exit(0 if images and all(re.search(r"@sha256:[0-9a-f]{64}$", i) for i in images) else 1)
PY

# REQ-2, REQ-8
for ref in "v4" "main"; do
  make_root "$tmp/act"
  ACTION_REF="$ref" gen_workflow "$tmp/act/.github/workflows/dotnet-ci.yml" csharp
  expect_fail "An action pinned to $ref fails the check" "$tmp/act"
  rm -rf "$tmp/act"
done
make_root "$tmp/act"
ACTION_REF="$SHA" gen_workflow "$tmp/act/.github/workflows/dotnet-ci.yml" csharp
expect_pass "An action pinned to a 40 character SHA passes" "$tmp/act"
printf 'on: push\njobs:\n  a:\n    runs-on: x\n    steps:\n      - uses: actions/checkout@v4\n' > "$tmp/act/.github/workflows/ci.yml"
expect_fail "An unpinned action in another workflow fails the check" "$tmp/act"
printf 'on: push\njobs:\n  a:\n    runs-on: x\n    steps:\n      - uses: ./local\n      - uses: docker://alpine:3\n' > "$tmp/act/.github/workflows/ci.yml"
expect_pass "A local path and a docker reference are not checked" "$tmp/act"
rm -rf "$tmp/act"

# REQ-2
python3 -I - "$ROOT/.github/workflows" <<'PY' || fail "The actions of every workflow of the repository are pinned"
import glob, os, re, sys, yaml
def uses(n):
    if isinstance(n, dict):
        for k, v in n.items():
            if k == "uses" and isinstance(v, str):
                yield v
            yield from uses(v)
    elif isinstance(n, list):
        for i in n:
            yield from uses(i)
bad, count = [], 0
for p in glob.glob(os.path.join(sys.argv[1], "*.yml")):
    for u in uses(yaml.safe_load(open(p))):
        if u.startswith("./") or u.startswith("docker://"):
            continue
        count += 1
        if not re.search(r"@[0-9a-f]{40}$", u):
            bad.append(u)
sys.exit(0 if count and not bad else 1)
PY

# REQ-3
python3 -I - "$ROOT/.github/dependabot.yml" <<'PY' || fail "Dependabot covers the ecosystems of the repository"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
ok = d.get("version") == 2
ecos = set()
for e in d.get("updates", []):
    ecos.add(e["package-ecosystem"])
    ok = ok and e.get("target-branch") == "develop" and bool(e.get("schedule", {}).get("interval"))
sys.exit(0 if ok and {"github-actions", "docker-compose", "nuget"} <= ecos else 1)
PY

# REQ-3, REQ-8
make_root "$tmp/dep"
sed -i '/target-branch/d' "$tmp/dep/.github/dependabot.yml"
expect_fail "A Dependabot entry without the target branch develop fails the check" "$tmp/dep"
rm -rf "$tmp/dep"
make_root "$tmp/dep"
sed -i 's/target-branch: develop/target-branch: main/' "$tmp/dep/.github/dependabot.yml"
expect_fail "A Dependabot entry with the target branch main fails the check" "$tmp/dep"
rm -rf "$tmp/dep"
make_root "$tmp/dep"
sed -i '/schedule:/,/interval/d' "$tmp/dep/.github/dependabot.yml"
expect_fail "A Dependabot entry without a schedule fails the check" "$tmp/dep"
rm -rf "$tmp/dep"
make_root "$tmp/dep"
rm "$tmp/dep/.github/dependabot.yml"
expect_fail "A missing dependabot.yml fails the check" "$tmp/dep"
rm -rf "$tmp/dep"
make_root "$tmp/dep"
dependabot_file "$tmp/dep/.github/dependabot.yml" github-actions nuget
expect_fail "A missing docker-compose ecosystem fails the check" "$tmp/dep"
rm -rf "$tmp/dep"

# REQ-4, REQ-8
make_root "$tmp/perm"
TOP_EXTRA="  packages: write" gen_workflow "$tmp/perm/.github/workflows/dotnet-ci.yml" csharp
expect_fail "A write permission in the top-level block fails the check" "$tmp/perm"
make_root "$tmp/perm"
BT_PKG=write gen_workflow "$tmp/perm/.github/workflows/node-ci.yml" javascript-typescript
expect_fail "A write permission in the job build-test fails the check" "$tmp/perm"
make_root "$tmp/perm"
E2E_PKG=write gen_workflow "$tmp/perm/.github/workflows/dotnet-ci.yml" csharp
expect_fail "A write permission in the job e2e fails the check" "$tmp/perm"
make_root "$tmp/perm"
BT_PKG=none gen_workflow "$tmp/perm/.github/workflows/dotnet-ci.yml" csharp
expect_fail "A build-test job without packages read fails the check" "$tmp/perm"
rm -rf "$tmp/perm"

# REQ-4
python3 -I - "$ROOT/.github/workflows" <<'PY' || fail "A pull request run has the permission packages read"
import os, sys, yaml
for n in ("dotnet-ci.yml", "node-ci.yml"):
    d = yaml.safe_load(open(os.path.join(sys.argv[1], n)))
    if (d.get("permissions") or {}).get("packages") == "write":
        sys.exit(1)
    for j in ("build-test", "e2e"):
        if (d["jobs"][j].get("permissions") or {}).get("packages") != "read":
            sys.exit(1)
PY

# REQ-5
python3 -I - "$ROOT/.github/workflows" <<'PY' || fail "Only the publish job can write packages"
import os, sys, yaml
for n in ("dotnet-ci.yml", "node-ci.yml"):
    jobs = yaml.safe_load(open(os.path.join(sys.argv[1], n)))["jobs"]
    p = jobs["publish-image"]
    needs = p.get("needs")
    needs = [needs] if isinstance(needs, str) else needs
    if (p.get("permissions") or {}).get("packages") != "write" or "build-test" not in needs or "github.event_name == 'push'" not in str(p.get("if", "")) or "github.ref == format('refs/heads/{0}', github.event.repository.default_branch)" not in str(p.get("if", "")):
        sys.exit(1)
    for name, j in jobs.items():
        if name != "publish-image" and (j.get("permissions") or {}).get("packages") == "write":
            sys.exit(1)
PY
make_root "$tmp/pub"
python3 -I - "$tmp/pub/.github/workflows/dotnet-ci.yml" <<'PY'
import sys, yaml
p = sys.argv[1]
d = yaml.safe_load(open(p))
d["jobs"]["publish-image"]["if"] = "inputs.push-image"
d["jobs"]["publish-image"].pop("needs")
yaml.safe_dump(d, open(p, "w"))
PY
expect_fail "A publish job without needs and push condition fails the check" "$tmp/pub"
rm -rf "$tmp/pub"
make_root "$tmp/pub"
python3 -I - "$tmp/pub/.github/workflows/node-ci.yml" <<'PY'
import sys, yaml
p = sys.argv[1]
d = yaml.safe_load(open(p))
d["jobs"].pop("publish-image")
yaml.safe_dump(d, open(p, "w"))
PY
expect_fail "A workflow without the publish job fails the check" "$tmp/pub"
rm -rf "$tmp/pub"
mkdir -p "$tmp/pub"
PUB_IF="inputs.push-image" make_root "$tmp/pub"
expect_fail "A publish job that only tests push-image fails the check" "$tmp/pub"
rm -rf "$tmp/pub"
PUB_IF="github.event_name == 'push' && inputs.push-image" make_root "$tmp/pub"
expect_fail "A publish job without the default branch test fails the check" "$tmp/pub"
rm -rf "$tmp/pub"

# REQ-6
python3 -I - "$ROOT/.github/workflows" <<'PY' || fail "The image scan fails the build on high and critical findings"
import os, sys, yaml
for n in ("dotnet-ci.yml", "node-ci.yml"):
    steps = yaml.safe_load(open(os.path.join(sys.argv[1], n)))["jobs"]["build-test"]["steps"]
    ok = any(str(s.get("uses", "")).startswith("aquasecurity/trivy-action@")
             and set(str(s["with"]["severity"]).split(",")) == {"HIGH", "CRITICAL"}
             and str(s["with"]["exit-code"]) == "1" for s in steps)
    if not ok:
        sys.exit(1)
PY

# REQ-6, REQ-8
make_root "$tmp/scan"
TRIVY_EXIT=0 gen_workflow "$tmp/scan/.github/workflows/dotnet-ci.yml" csharp
expect_fail "A Trivy step with the exit code 0 fails the check" "$tmp/scan"
make_root "$tmp/scan"
TRIVY_SEV=LOW gen_workflow "$tmp/scan/.github/workflows/node-ci.yml" javascript-typescript
expect_fail "A Trivy step with the severity LOW fails the check" "$tmp/scan"
make_root "$tmp/scan"
TRIVY=no gen_workflow "$tmp/scan/.github/workflows/dotnet-ci.yml" csharp
expect_fail "A workflow with no Trivy step fails the check" "$tmp/scan"
rm -rf "$tmp/scan"

# REQ-7
python3 -I - "$ROOT/.github/workflows" <<'PY' || fail "Each shared workflow runs CodeQL"
import os, sys, yaml
for n, lang in (("dotnet-ci.yml", "csharp"), ("node-ci.yml", "javascript-typescript")):
    j = yaml.safe_load(open(os.path.join(sys.argv[1], n)))["jobs"]["codeql"]
    langs = {s["with"]["languages"] for s in j["steps"] if str(s.get("uses", "")).startswith("github/codeql-action/init@")}
    if lang not in langs or j["permissions"].get("security-events") != "write":
        sys.exit(1)
PY

# REQ-7, REQ-8
make_root "$tmp/cq"
CODEQL=no gen_workflow "$tmp/cq/.github/workflows/node-ci.yml" javascript-typescript
expect_fail "A workflow without the job codeql fails the check" "$tmp/cq"
make_root "$tmp/cq"
gen_workflow "$tmp/cq/.github/workflows/dotnet-ci.yml" javascript-typescript
expect_fail "A codeql job with the wrong language fails the check" "$tmp/cq"
rm -rf "$tmp/cq"

# REQ-8
out="$(bash "$CHECK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] || fail "The check passes on the repository: exit code $rc ($out)"
case "$out" in *PASS*) ;; *) fail "The check passes on the repository: no PASS printed" ;; esac

# REQ-9
python3 -I - "$ROOT/templates/dependabot" <<'PY' || fail "The Dependabot templates cover the ecosystems of .NET and Node repositories"
import os, sys, yaml
for n, want in (("dotnet.yml", {"github-actions", "docker", "nuget"}), ("node.yml", {"github-actions", "docker", "npm"})):
    d = yaml.safe_load(open(os.path.join(sys.argv[1], n)))
    ups = d["updates"]
    if not want <= {u["package-ecosystem"] for u in ups} or any(u.get("target-branch") != "develop" for u in ups):
        sys.exit(1)
PY
make_root "$tmp/tpl"
dependabot_file "$tmp/tpl/templates/dependabot/node.yml" github-actions docker
expect_fail "A node template without npm fails the check" "$tmp/tpl"
rm -rf "$tmp/tpl"

[ "$failed" -eq 0 ] && echo "PASS: supply-chain check behaves as specified"
exit "$failed"
