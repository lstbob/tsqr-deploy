#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

python3 -I - "$ROOT" <<'PY'
import os
import re
import signal
import stat
import subprocess
import sys
import tempfile
import time

root = sys.argv[1]
ENTRY = os.path.join(root, "rabbitmq", "entrypoint.sh")
USERS_FILE = os.path.join(root, "rabbitmq", "users.conf")
failures = []


def fail(msg):
    failures.append(msg)


if not os.path.isfile(ENTRY):
    fail("rabbitmq/entrypoint.sh is missing")
if not os.path.isfile(USERS_FILE):
    fail("rabbitmq/users.conf is missing")
if failures:
    for f in failures:
        print(f"FAIL: {f}", file=sys.stderr)
    print("FAIL")
    sys.exit(1)

table = {}
for line in open(USERS_FILE, encoding="utf-8"):
    s = line.strip()
    if s and not s.startswith("#"):
        p = s.split()
        table[p[0]] = {"var": p[1], "write": p[2], "read": p[3]}

PASSWORDS = {
    "tsqr-tool-lib": "pw-tool-lib-Zx81",
    "tsqr-autheo": "pw-autheo-Qd44",
    "tsqr-identity": "pw-identity-Lm07",
}
VAR = {
    "tsqr-tool-lib": "RABBITMQ_TOOL_LIB_PASSWORD",
    "tsqr-autheo": "RABBITMQ_AUTHEO_PASSWORD",
    "tsqr-identity": "RABBITMQ_IDENTITY_PASSWORD",
}

SERVER = """#!/usr/bin/env bash
echo "$$" > "$FAKE_DIR/server.pid"
echo "server-start $*" >> "$FAKE_DIR/server.log"
trap 'echo server-term >> "$FAKE_DIR/server.log"; exit 0' TERM INT
while :; do sleep 0.1; done
"""

CTL = """#!/usr/bin/env bash
marker=absent
[ -e "$TSQR_RABBITMQ_READY_FILE" ] && marker=present
stdin=""
if [ -p /dev/stdin ]; then stdin="$(cat 2>/dev/null || true)"; fi
joined=""
for a in "$@"; do joined="$joined$a"$'\\x1f'; done
printf '%s\\t%s\\t%s\\n' "$marker" "$joined" "$stdin" >> "$FAKE_DIR/ctl.log"
cmd=""
skip=0
for a in "$@"; do
  if [ "$skip" = 1 ]; then skip=0; continue; fi
  case "$a" in
    -n|--node) skip=1 ;;
    -*) ;;
    *) cmd="$a"; break ;;
  esac
done
if [ "$cmd" = "list_users" ]; then
  echo "Listing users ..."
  printf 'user\\ttags\\n'
  printf 'tsqr-tool-lib\\t[]\\n'
  exit 0
fi
if [ -n "${FAKE_FAIL_ON:-}" ] && [ "$cmd" = "$FAKE_FAIL_ON" ]; then exit 70; fi
exit 0
"""

DIAG = "#!/usr/bin/env bash\nexit 0\n"


def write_exec(path, text):
    with open(path, "w") as h:
        h.write(text)
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def parse_ctl(fake_dir):
    calls = []
    path = os.path.join(fake_dir, "ctl.log")
    if not os.path.isfile(path):
        return calls
    for line in open(path):
        marker, joined, stdin = (line.rstrip("\n").split("\t") + ["", ""])[:3]
        args = joined.split("\x1f")[:-1] if joined else []
        i = 0
        while i < len(args) and args[i].startswith("-"):
            i += 2 if args[i] in ("-n", "--node") else 1
        cmd = args[i] if i < len(args) else ""
        rest = args[i + 1:]
        vhost = None
        if "-p" in rest:
            j = rest.index("-p")
            vhost = rest[j + 1] if j + 1 < len(rest) else None
            rest = rest[:j] + rest[j + 2:]
        calls.append({"marker": marker, "cmd": cmd, "rest": rest, "vhost": vhost, "stdin": stdin, "args": args})
    return calls


def run(env_extra=None, fail_on=None, mode="success"):
    tmp = tempfile.mkdtemp()
    fake = os.path.join(tmp, "bin")
    os.makedirs(fake)
    write_exec(os.path.join(fake, "docker-entrypoint.sh"), SERVER)
    write_exec(os.path.join(fake, "rabbitmqctl"), CTL)
    write_exec(os.path.join(fake, "rabbitmq-diagnostics"), DIAG)
    ready = os.path.join(tmp, "ready")
    open(ready, "w").close()
    env = dict(os.environ)
    env.update({
        "PATH": fake + os.pathsep + env["PATH"],
        "FAKE_DIR": tmp,
        "TSQR_RABBITMQ_USERS_FILE": USERS_FILE,
        "TSQR_RABBITMQ_READY_FILE": ready,
    })
    for u, v in VAR.items():
        env[v] = PASSWORDS[u]
    if fail_on:
        env["FAKE_FAIL_ON"] = fail_on
    env.update(env_extra or {})
    proc = subprocess.Popen(["bash", ENTRY, "rabbitmq-server"], env=env, stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
    result = {"tmp": tmp, "ready": ready, "marker_seen": False, "rc": None, "out": ""}
    deadline = time.time() + 30
    if mode == "success":
        while time.time() < deadline and proc.poll() is None:
            if not os.path.exists(ready):
                time.sleep(0.05)
                continue
            result["marker_seen"] = True
            break
        time.sleep(0.3)
        result["running_after_marker"] = proc.poll() is None
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
    while time.time() < deadline and proc.poll() is None:
        time.sleep(0.05)
    if proc.poll() is None:
        result["hung"] = True
        os.killpg(proc.pid, signal.SIGKILL)
    result["rc"] = proc.wait()
    result["out"] = proc.stdout.read()
    result["calls"] = parse_ctl(tmp)
    slog = os.path.join(tmp, "server.log")
    result["server_log"] = open(slog).read() if os.path.isfile(slog) else ""
    pidf = os.path.join(tmp, "server.pid")
    result["server_pid"] = int(open(pidf).read()) if os.path.isfile(pidf) else None
    result["marker_exists"] = os.path.exists(ready)
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except OSError:
        pass
    return result


def own_names(u):
    return [f"tsqr.integration-events", f"{u}.integration-events", f"{u}.integration-events.dlx", f"{u}.integration-events.dlq"]


# Scenario: The entrypoint creates missing users and updates existing users
r = run()
calls = r["calls"]
if not r["marker_seen"]:
    fail("success: the ready marker was never written")
if r.get("hung"):
    fail("success: the entrypoint did not exit after TERM")
if r["rc"] != 0:
    fail(f"success: expected exit 0 after TERM, got {r['rc']}")
if "server-start rabbitmq-server" not in r["server_log"]:
    fail("success: docker-entrypoint.sh was not started with rabbitmq-server")
if "server-term" not in r["server_log"]:
    fail("TERM sent to the entrypoint did not reach the server")
if r["server_pid"] and alive(r["server_pid"]):
    fail("success: the fake server is still running after the entrypoint exited")
if not any(c["cmd"] == "await_startup" for c in calls):
    fail("success: the entrypoint does not run rabbitmqctl await_startup")

for u in table:
    pw = PASSWORDS[u]
    mine = [c for c in calls if c["rest"][:1] == [u]]
    adds = [c for c in mine if c["cmd"] == "add_user"]
    changes = [c for c in mine if c["cmd"] == "change_password"]
    if u == "tsqr-tool-lib":
        if adds:
            fail(f"{u}: add_user was run for an existing user")
        if len(changes) != 1 or not any(pw in " ".join(c["args"]) + c["stdin"] for c in changes):
            fail(f"{u}: change_password with the password from {VAR[u]} was not run once")
    else:
        if len(adds) != 1 or not any(pw in " ".join(c["args"]) + c["stdin"] for c in adds):
            fail(f"{u}: add_user with the password from {VAR[u]} was not run once")
    tags = [c for c in mine if c["cmd"] == "set_user_tags"]
    if len(tags) != 1 or tags[0]["rest"] != [u]:
        fail(f"{u}: set_user_tags must run once with no tags, got {[t['rest'] for t in tags]}")
    perms = [c for c in mine if c["cmd"] == "set_permissions"]
    if len(perms) != 1:
        fail(f"{u}: set_permissions was not run once")
    else:
        c = perms[0]
        if c["vhost"] != "/":
            fail(f"{u}: set_permissions does not use the virtual host '/'")
        pats = c["rest"][1:]
        if len(pats) != 3:
            fail(f"{u}: set_permissions does not give three patterns: {pats}")
        allowed = own_names(u)
        denied = [x for x in ["tsqr-autheo", "tsqr-tool-lib", "tsqr-identity"] if x != u]
        denied_names = [f"{d}.integration-events{s}" for d in denied for s in ("", ".dlx", ".dlq")]
        denied_names += ["amq.topic", "amq.direct", "", "tsqr.integration-eventsX", "xtsqr.integration-events",
                         f"{u}.integration-events.other", f"{u}Xintegration-events", "tsqr-integration-events"]
        for i, p in enumerate(pats):
            kind = ["configure", "write", "read"][i] if i < 3 else "?"
            try:
                rx = re.compile(p)
            except re.error as e:
                fail(f"{u}: {kind} pattern is not a regular expression: {e}")
                continue
            for n in allowed:
                if not rx.search(n):
                    fail(f"{u}: {kind} pattern does not allow {n}")
            for n in denied_names:
                if rx.search(n):
                    fail(f"{u}: {kind} pattern allows {n!r}")
    tperms = [c for c in mine if c["cmd"] == "set_topic_permissions"]
    if len(tperms) != 1:
        fail(f"{u}: set_topic_permissions was not run once")
    else:
        c = tperms[0]
        if c["vhost"] != "/":
            fail(f"{u}: set_topic_permissions does not use the virtual host '/'")
        expect = [u, "tsqr.integration-events", table[u]["write"], table[u]["read"]]
        if c["rest"] != expect:
            fail(f"{u}: set_topic_permissions arguments are {c['rest']}, expected {expect}")
    # order: the marker is written only after the last permission
    for c in mine:
        if c["cmd"] in ("add_user", "change_password", "set_user_tags", "set_permissions", "set_topic_permissions") and c["marker"] != "absent":
            fail(f"{u}: {c['cmd']} ran after the ready marker was written")
if not any(c["cmd"] == "set_topic_permissions" for c in calls):
    fail("success: no set_topic_permissions call")
if calls and calls[-1]["marker"] != "absent" and calls[-1]["cmd"].startswith("set_"):
    fail("success: the ready marker was written before the last permission")

# Scenario: A provisioning failure stops the broker
r = run(fail_on="set_topic_permissions", mode="failure")
if r.get("hung"):
    fail("failure: the entrypoint did not exit")
if r["rc"] == 0:
    fail("failure: the entrypoint exited with status 0 when set_topic_permissions failed")
if r["marker_exists"]:
    fail("failure: a ready marker exists after a provisioning failure")
if "server-term" not in r["server_log"]:
    fail("failure: the entrypoint did not stop the broker")
if r["server_pid"] and alive(r["server_pid"]):
    fail("failure: the fake server is still running")

# Scenario: An empty service password stops the broker
r = run(env_extra={"RABBITMQ_IDENTITY_PASSWORD": ""}, mode="failure")
if r.get("hung"):
    fail("empty password: the entrypoint did not exit")
if r["rc"] == 0:
    fail("empty password: the entrypoint exited with status 0")
if r["marker_exists"]:
    fail("empty password: a ready marker exists")
if r["server_log"] and "server-term" not in r["server_log"]:
    fail("empty password: the entrypoint did not stop the broker")
if r["server_pid"] and alive(r["server_pid"]):
    fail("empty password: the fake server is still running")

if failures:
    for f in failures:
        print(f"FAIL: {f}", file=sys.stderr)
    print("FAIL")
    sys.exit(1)
print("PASS")
PY
