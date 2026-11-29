#!/usr/bin/env bash
# test_task_metrics_line.sh - gateway for the per-task metrics row (.scripts/task_metrics_line.sh).
# Builds small fixture stores for OpenCode (WAL-mode SQLite, rows only in the -wal file),
# Claude Code and Antigravity in a temp dir, runs the script against them with one shared
# timeline, and asserts the row, parity, n/a rules, attribution, storage and wiring.
# Fast and hermetic: no network, no suite loops, no live telemetry or harness store is
# touched, so there is nothing to skip and no skip env is named here.
# Live-safety rule: the live tasks/ row count and .write_failures.log size are reported
# (NOTE), never asserted.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPT="$REPO_ROOT/.scripts/task_metrics_line.sh"
LIVE_TEL="$REPO_ROOT/04_Logs/Telemetry"
live_rows() { cat "$LIVE_TEL"/tasks/*.jsonl 2>/dev/null | wc -l | tr -d ' '; }
live_log() { wc -c < "$LIVE_TEL/.write_failures.log" 2>/dev/null | tr -d ' '; }
LIVE_ROWS_BEFORE="$(live_rows)"; LIVE_LOG_BEFORE="$(live_log)"

TMP="$(cd "$(mktemp -d)" && pwd -P)"
HOLDER_PID=""
cleanup() {
  [ -n "$HOLDER_PID" ] && kill "$HOLDER_PID" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
export TZ=UTC HOME="$TMP/home"
mkdir -p "$HOME"
export TASK_METRICS_NOW=2026-11-20T12:00:00Z
FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then pass "$1"; else fail "$1 (missing '$3' in '$2')"; fi; }

PROJ="$TMP/proj"
STORES="$TMP/stores"
mkdir -p "$PROJ/tests" "$STORES" "$TMP/none" "$TMP/empty_cc" "$TMP/empty_ag"
cat > "$PROJ/tests/test_fixture_gate.sh" <<'EOF'
#!/usr/bin/env bash
# fixture gate. FG_SKIP_SUITES=1 skips the suite loops.
exit 0
EOF

# ---- fixture tools (python3 -I) -------------------------------------------------
cat > "$TMP/rowtool.py" <<'EOF'
import sys, json
K7 = ["lead_time_min", "build_min", "gate_min", "full_gateway_min", "operator_wait_min", "rework_rounds"]
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
cmd, r = sys.argv[2], rows[-1]
if cmd == "keys": print(",".join(r))
elif cmd == "hkeys": print(",".join(r["harness"]))
elif cmd == "vals": print(json.dumps({k: r[k] for k in K7}, separators=(",", ":")))
elif cmd == "get": print(json.dumps(r[sys.argv[3]], separators=(",", ":")))
elif cmd == "count": print(len(rows))
elif cmd == "types":
    ok = all(isinstance(r[k], (int, float)) or r[k] == "n/a" for k in K7)
    print("ok" if ok else "bad")
EOF
rt() { python3 -I "$TMP/rowtool.py" "$@"; }

cat > "$TMP/gen.py" <<'EOF'
import sys, os, json, re, sqlite3, datetime, time
which, out, proj = sys.argv[1], sys.argv[2], sys.argv[3]
SENT = "SECRET-PROMPT-SENTINEL"
UTC = datetime.timezone.utc


def T(h, m, s=0):
    return datetime.datetime(2026, 11, 20, h, m, s, tzinfo=UTC)


def ms(t): return int(t.timestamp() * 1000)
def iso(t): return t.strftime("%Y-%m-%dT%H:%M:%SZ")
def plus(t, s): return t + datetime.timedelta(seconds=s)


GATE = "bash tests/test_fixture_gate.sh"
FULL = "cd %s && %s" % (proj, GATE)
SKIP = "FG_SKIP_SUITES=1 " + GATE
RG = 'cd %s && bash .vault_link/.scripts/run_gateway.sh --task-path "/x/Task A.md"' % proj
OTHER = "/nowhere/other_project"
COORD = "c0ffee00-0000-4000-8000-000000000001"
RUNS = [
    ("pl", "planner", "m-planner", proj, [(T(10, 0, 10), T(10, 10, 10)), (T(10, 11), T(10, 12))], []),
    ("b1", "builder", "m-builder", proj, [(T(10, 15), T(10, 35))], [(T(10, 20), T(10, 22), SKIP)]),
    ("tv", "test-verifier", "m-tv", proj, [(T(10, 40), T(10, 50))], [(T(10, 42), T(10, 46), FULL)]),
    ("b2", "builder", "m-builder", proj, [(T(10, 55), T(11, 5))], []),
    ("va", "validator", "m-val", proj, [(T(11, 10), T(11, 20))], []),
    ("d1", "builder", "m-decoy", OTHER, [(T(10, 30), T(10, 40))], []),
    ("d2", "builder", "m-decoy", proj, [(T(9, 0), T(9, 10))], []),
    ("d3", "general-purpose", "m-decoy", proj, [(T(10, 30), T(10, 40))], []),
]


def mid_of(s, e): return s + (e - s) / 2


# ---- OpenCode (WAL; rows live only in the -wal file while the holder runs) ------
def build_oc():
    d = os.path.join(out, "oc")
    os.makedirs(d)
    c = sqlite3.connect(os.path.join(d, "opencode.db"))
    c.execute("PRAGMA journal_mode=WAL")
    c.execute("PRAGMA wal_autocheckpoint=0")
    c.execute("CREATE TABLE session_v2 (id text PRIMARY KEY, parent_id text, agent text, model text, "
              "directory text, title text, time_created integer)")
    c.execute("CREATE TABLE session_message (id text PRIMARY KEY, session_id text, type text, seq integer, "
              "time_created integer, time_updated integer, data text)")
    c.execute("CREATE TABLE session_part (message_id text, session_id text, ordinal integer, type text, "
              "call_id text, time_created integer, time_updated integer, data text)")
    n = [0]

    def msg(sid, seq, typ, t):
        n[0] += 1
        mid = "m%d" % n[0]
        c.execute("INSERT INTO session_message VALUES (?,?,?,?,?,?,?)",
                  (mid, sid, typ, seq, ms(t), ms(t), json.dumps({"text": SENT})))
        return mid

    def shell(mid, sid, name, cmd, a, b, ordinal=0):
        data = {"type": "tool", "name": name, "state": {"input": {"command": cmd}}}
        c.execute("INSERT INTO session_part VALUES (?,?,?,?,?,?,?,?)",
                  (mid, sid, ordinal, "tool", "call", ms(a), ms(b), json.dumps(data)))

    c.execute("INSERT INTO session_v2 VALUES (?,?,?,?,?,?,?)",
              ("ses_coord", None, None, None, proj, SENT, ms(T(9, 50))))
    for key, role, model, dr, segs, calls in RUNS:
        sid = "ses_" + key
        c.execute("INSERT INTO session_v2 VALUES (?,?,?,?,?,?,?)",
                  (sid, "ses_coord", role, json.dumps({"id": model, "providerID": "p"}), dr, SENT + " Task A",
                   ms(segs[0][0])))
        seq, first = 0, None
        for s, e in segs:
            m1 = msg(sid, seq, "user", s)
            first = first or m1
            m2 = msg(sid, seq + 1, "assistant", mid_of(s, e))
            msg(sid, seq + 2, "idle", e)
            seq += 3
            for a, b, cmd in calls:
                if s <= a <= e:
                    shell(m2, sid, "shell", cmd, a, b)
    msg("ses_coord", 0, "user", T(9, 50))
    mg = msg("ses_coord", 1, "assistant", T(11, 25))
    shell(mg, "ses_coord", "shell", RG, T(11, 25), T(11, 31))
    msg("ses_coord", 2, "assistant", T(11, 39, 30))
    msg("ses_coord", 3, "idle", T(11, 40))
    msg("ses_coord", 4, "user", T(11, 45))
    msg("ses_coord", 5, "assistant", T(11, 46))
    c.commit()
    while not os.path.exists(sys.argv[4]):
        time.sleep(0.1)
    c.close()


# ---- Claude Code -----------------------------------------------------------------
def cc_ts(t): return t.strftime("%Y-%m-%dT%H:%M:%S.000Z")


def user(t, content, pid, **extra):
    d = {"type": "user", "promptId": pid, "timestamp": cc_ts(t), "message": {"role": "user", "content": content}}
    d.update(extra)
    return d


def asst(t, blocks, model="x"):
    return {"type": "assistant", "timestamp": cc_ts(t), "message": {"role": "assistant", "model": model, "content": blocks}}


def tool_result(t, tid, pid):
    return user(t, [{"type": "tool_result", "tool_use_id": tid, "content": "ok"}], pid)


def cc_run_lines(key, segs, model, calls):
    ev = []
    for i, (s, e) in enumerate(segs):
        if i == 0:
            ev.append((s, 0, user(s, "brief " + SENT, "p-%s-0" % key)))
            ev.append((s, 1, user(s, "<system-reminder>reminder</system-reminder>", "p-%s-0" % key, isMeta=True)))
            ev.append((plus(e, -1), 4, user(plus(e, -1), "<task-notification>done</task-notification>",
                                            "p-%s-n" % key, origin={"kind": "task-notification"})))
        else:
            ev.append((s, 0, user(s, "resume " + SENT, "p-%s-%d" % (key, i), isMeta=True,
                                  origin={"kind": "coordinator"})))
        m = mid_of(s, e)
        ev.append((m, 2, asst(m, [{"type": "text", "text": "work"}], model)))
        ev.append((plus(m, 1), 3, tool_result(plus(m, 1), "none-%s-%d" % (key, i), "p-%s-r%d" % (key, i))))
        ev.append((e, 5, asst(e, [{"type": "text", "text": "done"}], model)))
    for j, (a, b, cmd) in enumerate(calls):
        tid = "tu-%s-%d" % (key, j)
        ev.append((a, 2, asst(a, [{"type": "tool_use", "id": tid, "name": "Bash", "input": {"command": cmd}}], model)))
        ev.append((b, 3, tool_result(b, tid, "p-%s-c%d" % (key, j))))
    ev.sort(key=lambda x: (x[0], x[1]))
    return [x[2] for x in ev]


def dump(path, lines):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        for d in lines:
            f.write(json.dumps(d) + "\n")


def build_cc():
    root = os.path.join(out, "cc")
    for key, role, model, dr, segs, calls in RUNS:
        slug = re.sub(r"[^A-Za-z0-9]", "-", dr)
        base = os.path.join(root, slug)
        sid = "sess-main" if dr == proj else "sess-other"
        p = os.path.join(base, sid, "subagents", "agent-%s.jsonl" % key)
        dump(p, cc_run_lines(key, segs, model, calls))
        with open(p[:-6] + ".meta.json", "w") as f:
            json.dump({"agentType": role, "description": SENT}, f)
    base = os.path.join(root, re.sub(r"[^A-Za-z0-9]", "-", proj))
    co = [
        user(T(9, 50), "operator prompt " + SENT, "cp-0"),
        asst(T(11, 25), [{"type": "tool_use", "id": "g1", "name": "Bash", "input": {"command": RG}}]),
        tool_result(T(11, 31), "g1", "cp-1"),
        user(T(11, 35), "<task-notification>bg</task-notification>", "cp-2", origin={"kind": "task-notification"}),
        asst(T(11, 40), [{"type": "text", "text": "idle"}]),
        user(T(11, 45), "operator reply " + SENT, "cp-3"),
    ]
    dump(os.path.join(base, "sess-main.jsonl"), co)


# ---- Antigravity -----------------------------------------------------------------
def hdr(a, b, ok=True):
    h = "Created At: %s\nCompleted At: %s\n" % (iso(a), iso(b))
    return h + h + ("Command exited with code 0\n" if ok else "Command still running\n")


def ag_run_steps(key, role, segs, model, calls, dr, na):
    ev = []
    for i, (s, e) in enumerate(segs):
        if i == 0:
            ev.append((s, 0, dict(source="SYSTEM", type="SYSTEM_MESSAGE", content="sender=system board notice")))
            ev.append((s, 1, dict(source="SYSTEM", type="SYSTEM_MESSAGE",
                                  content="sender=%s assignment %s" % (COORD, SENT))))
            ev.append((s, 2, dict(source="MODEL", type="PLANNER_RESPONSE", model=model, tool_calls=[
                {"name": "read_file", "args": {"Path": "/h/.gemini/config/plugins/kit/agents/%s.md" % role}},
                {"name": "read_file", "args": {"Path": dr + "/CLAUDE.md"}}])))
        else:
            ev.append((s, 0, dict(source="SYSTEM", type="SYSTEM_MESSAGE",
                                  content="sender=%s resume %s" % (COORD, SENT))))
        m = mid_of(s, e)
        ev.append((m, 3, dict(source="MODEL", type="PLANNER_RESPONSE", model=model)))
        ev.append((plus(m, 1), 4, dict(source="MODEL", type="GENERIC", content="output")))
        ev.append((e, 7, dict(source="MODEL", type="PLANNER_RESPONSE", model=model)))
    for a, b, cmd in calls:
        ev.append((a, 5, dict(source="MODEL", type="PLANNER_RESPONSE", model=model, tool_calls=[
            {"name": "run_command", "args": {"CommandLine": cmd, "Cwd": dr}}])))
        known = not (na and key == "tv")
        ev.append((b, 6, dict(source="MODEL", type="GENERIC", content=hdr(a, b, known))))
    ev.sort(key=lambda x: (x[0], x[1]))
    return ev


def write_steps(path, ev):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        for i, (t, _, d) in enumerate(ev):
            d = dict(d, step_index=i, status="DONE", created_at=iso(t))
            f.write(json.dumps(d) + "\n")


def build_ag(name, na):
    root = os.path.join(out, name)
    for key, role, model, dr, segs, calls in RUNS:
        ev = ag_run_steps(key, role, segs, model, calls, dr, na)
        write_steps(os.path.join(root, key + "-brain", ".system_generated", "logs", "transcript_full.jsonl"), ev)
    co = [
        (T(9, 50), 0, dict(source="USER_EXPLICIT", type="USER_INPUT", content="operator " + SENT)),
        (T(11, 25), 1, dict(source="MODEL", type="PLANNER_RESPONSE", model="m-coord", tool_calls=[
            {"name": "run_command", "args": {"CommandLine": RG}}])),
        (T(11, 31), 2, dict(source="MODEL", type="GENERIC", content=hdr(T(11, 25), T(11, 31)))),
        (T(11, 40), 3, dict(source="MODEL", type="PLANNER_RESPONSE", model="m-coord")),
        (T(11, 45), 4, dict(source="USER_EXPLICIT", type="USER_INPUT", content="reply " + SENT)),
    ]
    write_steps(os.path.join(root, COORD, ".system_generated", "logs", "transcript_full.jsonl"), co)


if which == "oc": build_oc()
elif which == "cc": build_cc()
elif which == "ag": build_ag("ag", False)
elif which == "ag_na": build_ag("ag_na", True)
EOF

python3 -I "$TMP/gen.py" cc "$STORES" "$PROJ" || fail "fixture: cc generator"
python3 -I "$TMP/gen.py" ag "$STORES" "$PROJ" || fail "fixture: ag generator"
python3 -I "$TMP/gen.py" ag_na "$STORES" "$PROJ" || fail "fixture: ag_na generator"
STOP="$TMP/holder.stop"
python3 -I "$TMP/gen.py" oc "$STORES" "$PROJ" "$STOP" &
HOLDER_PID=$!
for _ in $(seq 1 100); do [ -f "$STORES/oc/opencode.db-wal" ] && break; sleep 0.1; done
[ -f "$STORES/oc/opencode.db-wal" ] && pass "fixture: opencode WAL present" || fail "fixture: opencode WAL missing"
sleep 0.5
OC_DB="$STORES/oc/opencode.db"
CC_ROOT="$STORES/cc"
AG_ROOT="$STORES/ag"

# ---- task files ------------------------------------------------------------------
TASK_DIR="$TMP/v/02_Tasks/Proj"
mkdir -p "$TASK_DIR"
TASK="$TASK_DIR/Task A.md"
cat > "$TASK" <<'EOF'
---
project: [[Proj]]
status: in_progress
priority: medium
created: 2026-11-20
type: task
orchestrator_run_id: run-20261120T095900Z
---

# Task: Task A

## Verification Gateway

**Test Command:** `bash tests/test_fixture_gate.sh`
EOF
TASK_NORUN="$TMP/v2/02_Tasks/Proj/Task A.md"
mkdir -p "$(dirname "$TASK_NORUN")"
grep -v '^orchestrator_run_id' "$TASK" > "$TASK_NORUN"

SEED='{"ts":"2026-11-20T10:05:00Z","macro":"invoke_planner","status":"success","duration_ms":300000,"error_class":null,"persona":"Executioner","task":"Task A"}'
CASES=0
fresh_case() {
  CASE="$TMP/case_$1"
  mkdir -p "$CASE/tel" "$CASE/digest"
  printf '%s\n' "$SEED" > "$CASE/tel/2026-11.jsonl"
  export TELEMETRY_DIR="$CASE/tel" TASK_METRICS_DIGEST_DIR="$CASE/digest"
  export TASK_METRICS_OPENCODE_DB="$TMP/none/opencode.db"
  export TASK_METRICS_CLAUDE_PROJECTS="$TMP/empty_cc"
  export TASK_METRICS_ANTIGRAVITY_BRAIN="$TMP/empty_ag"
}
run_metrics() { (cd "$PROJ" && bash "$SCRIPT" --task-path "${1:-$TASK}" --project-dir "$PROJ" 2>/dev/null); }
ROWS() { echo "$CASE/tel/tasks/2026-11.jsonl"; }
listing() { find "$1" -type f | sed "s|$1/||" | sort | tr '\n' ' '; }
store_snap() {
  (cd "$STORES" && find . | sort && find . -type f | sort | while IFS= read -r f; do cksum "$f"; done)
}

EXP_VALS='{"lead_time_min":119.8,"build_min":30.0,"gate_min":31.0,"full_gateway_min":10.0,"operator_wait_min":5.0,"rework_rounds":2}'
EXP_MODELS='{"builder":"m-builder","planner":"m-planner","test-verifier":"m-tv","validator":"m-val"}'
EXP_KEYS="task,project,closed_at,run_id,lead_time_min,build_min,gate_min,full_gateway_min,operator_wait_min,rework_rounds,harness"
NA_VALS='{"lead_time_min":"n/a","build_min":"n/a","gate_min":"n/a","full_gateway_min":"n/a","operator_wait_min":"n/a","rework_rounds":"n/a"}'

SNAP_BEFORE="$(store_snap)"
PROJ_BEFORE="$(listing "$PROJ")"

# ---- OpenCode main case: DoD 1, 2, 3, 5, 6 -----------------------------------------
fresh_case oc
export TASK_METRICS_OPENCODE_DB="$OC_DB"
OUT="$(run_metrics)"; RC=$?
eq "oc: exit 0" "$RC" 0
has "oc: status line" "$OUT" "TASK_METRICS: wrote $CASE/tel/tasks/2026-11.jsonl"
eq "oc: one row in tasks file" "$(rt "$(ROWS)" count)" 1
eq "oc: top-level telemetry unchanged" "$(wc -l < "$CASE/tel/2026-11.jsonl" | tr -d ' ')" 1
eq "oc: expected values" "$(rt "$(ROWS)" vals)" "$EXP_VALS"
eq "oc: key list" "$(rt "$(ROWS)" keys)" "$EXP_KEYS"
eq "oc: harness keys" "$(rt "$(ROWS)" hkeys)" "name,models"
eq "oc: harness name" "$(rt "$(ROWS)" get harness | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["name"])')" "opencode"
eq "oc: models" "$(rt "$(ROWS)" get harness | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["models"],separators=(",",":"),sort_keys=True))')" "$EXP_MODELS"
eq "oc: metrics are numbers or n/a" "$(rt "$(ROWS)" types)" ok
eq "oc: run id" "$(rt "$(ROWS)" get run_id)" '"run-20261120T095900Z"'
eq "oc: closed_at" "$(rt "$(ROWS)" get closed_at)" '"2026-11-20T12:00:00Z"'
DG="$CASE/digest/run-20261120T095900Z.md"
eq "oc: one digest task_metrics line" "$(grep -c 'task_metrics \[\[Task A\]\]' "$DG")" 1
has "oc: digest carries full_gateway_min=10.0" "$(cat "$DG")" "full_gateway_min=10.0"
eq "oc: stored file set" "$(listing "$CASE")" "digest/run-20261120T095900Z.md tel/2026-11.jsonl tel/tasks/2026-11.jsonl "
EVIDENCE="$(cat "$(ROWS)" "$DG" "$CASE/tel/.write_failures.log" 2>/dev/null)"
for s in SECRET-PROMPT-SENTINEL tests/test_fixture_gate.sh run_gateway; do
  if printf '%s' "$EVIDENCE" | grep -qF -- "$s"; then fail "oc: output leaks '$s'"; else pass "oc: output free of '$s'"; fi
done
FIRST_ROW_COPY="$(cat "$(ROWS)")"

# ---- no run stamp: row written, no digest ------------------------------------------
fresh_case norun
export TASK_METRICS_OPENCODE_DB="$OC_DB"
run_metrics "$TASK_NORUN" >/dev/null
eq "norun: row written" "$(rt "$(ROWS)" count)" 1
eq "norun: run_id n/a" "$(rt "$(ROWS)" get run_id)" '"n/a"'
eq "norun: no digest file" "$(find "$CASE/digest" -type f | wc -l | tr -d ' ')" 0

# ---- parity across the three adapters ----------------------------------------------
fresh_case oc_p
export TASK_METRICS_OPENCODE_DB="$OC_DB"
run_metrics >/dev/null
OC_KEYS="$(rt "$(ROWS)" keys)"; OC_HK="$(rt "$(ROWS)" hkeys)"; OC_V="$(rt "$(ROWS)" vals)"
fresh_case cc
export TASK_METRICS_CLAUDE_PROJECTS="$CC_ROOT"
run_metrics >/dev/null
eq "cc: expected values" "$(rt "$(ROWS)" vals)" "$EXP_VALS"
eq "cc: key parity with opencode" "$(rt "$(ROWS)" keys)" "$OC_KEYS"
eq "cc: harness key parity" "$(rt "$(ROWS)" hkeys)" "$OC_HK"
eq "cc: harness name" "$(rt "$(ROWS)" get harness | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["name"])')" "claude-code"
eq "cc: models" "$(rt "$(ROWS)" get harness | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["models"],separators=(",",":"),sort_keys=True))')" "$EXP_MODELS"
eq "cc: no notes" "$(cat "$CASE/tel/.write_failures.log" 2>/dev/null | wc -l | tr -d ' ')" 0
fresh_case ag
export TASK_METRICS_ANTIGRAVITY_BRAIN="$AG_ROOT"
run_metrics >/dev/null
eq "ag: expected values" "$(rt "$(ROWS)" vals)" "$EXP_VALS"
eq "ag: key parity with opencode" "$(rt "$(ROWS)" keys)" "$OC_KEYS"
eq "ag: harness key parity" "$(rt "$(ROWS)" hkeys)" "$OC_HK"
eq "ag: harness name" "$(rt "$(ROWS)" get harness | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["name"])')" "antigravity"
eq "ag: models" "$(rt "$(ROWS)" get harness | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["models"],separators=(",",":"),sort_keys=True))')" "$EXP_MODELS"
eq "ag: no notes" "$(cat "$CASE/tel/.write_failures.log" 2>/dev/null | wc -l | tr -d ' ')" 0
eq "parity: opencode values equal fixture timeline" "$OC_V" "$EXP_VALS"

# ---- n/a cases -----------------------------------------------------------------------
fresh_case empty
run_metrics >/dev/null
eq "empty: all seven n/a" "$(rt "$(ROWS)" vals)" "$NA_VALS"
eq "empty: harness n/a" "$(rt "$(ROWS)" get harness)" '{"name":"n/a","models":"n/a"}'
has "empty: no-subagent-runs note" "$(cat "$CASE/tel/.write_failures.log")" "no-subagent-runs"

fresh_case badlayout
python3 -I - "$TMP/bad.db" <<'EOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("CREATE TABLE unrelated (x integer)"); c.commit(); c.close()
EOF
export TASK_METRICS_OPENCODE_DB="$TMP/bad.db"
OUT="$(run_metrics)"; RC=$?
eq "badlayout: exit 0" "$RC" 0
eq "badlayout: all seven n/a" "$(rt "$(ROWS)" vals)" "$NA_VALS"
has "badlayout: layout note" "$(cat "$CASE/tel/.write_failures.log")" "layout:opencode"

fresh_case agna
export TASK_METRICS_ANTIGRAVITY_BRAIN="$STORES/ag_na"
run_metrics >/dev/null
VALS="$(rt "$(ROWS)" vals)"
has "agna: full_gateway_min exactly n/a" "$VALS" '"full_gateway_min":"n/a"'
has "agna: gate_min stays 31.0" "$VALS" '"gate_min":31.0'
has "agna: build_min stays 30.0" "$VALS" '"build_min":30.0'
has "agna: duration note" "$(cat "$CASE/tel/.write_failures.log")" "gateway-duration-unknown:antigravity"

# ---- lower bound from a prior close in the same project -----------------------------
fresh_case lower
mkdir -p "$CASE/tel/tasks"
echo '{"task":"Other","project":"Proj","closed_at":"2026-11-20T10:12:00Z","run_id":"n/a","lead_time_min":1.0,"build_min":1.0,"gate_min":1.0,"full_gateway_min":1.0,"operator_wait_min":1.0,"rework_rounds":0,"harness":{"name":"opencode","models":"n/a"}}' > "$CASE/tel/tasks/2026-11.jsonl"
export TASK_METRICS_OPENCODE_DB="$OC_DB"
run_metrics >/dev/null
VALS="$(rt "$(ROWS)" vals)"
eq "lower: planner excluded" "$VALS" '{"lead_time_min":105.0,"build_min":30.0,"gate_min":20.0,"full_gateway_min":10.0,"operator_wait_min":5.0,"rework_rounds":1}'
eq "lower: two rows in the file" "$(rt "$(ROWS)" count)" 2

# ---- duplicate row ---------------------------------------------------------------------
fresh_case dup
export TASK_METRICS_OPENCODE_DB="$OC_DB"
run_metrics >/dev/null
OUT="$(run_metrics)"
eq "dup: still one row" "$(rt "$(ROWS)" count)" 1
has "dup: skipped duplicate" "$OUT" "skipped duplicate"
has "dup: duplicate-row note" "$(cat "$CASE/tel/.write_failures.log")" "duplicate-row"
eq "dup: one digest line" "$(grep -c 'task_metrics \[\[Task A\]\]' "$CASE/digest/run-20261120T095900Z.md")" 1

# ---- best effort -------------------------------------------------------------------------
fresh_case besteffort
echo "not a dir" > "$CASE/tel/tasks"
export TASK_METRICS_OPENCODE_DB="$OC_DB"
OUT="$(run_metrics)"; RC=$?
eq "besteffort: exit 0" "$RC" 0
has "besteffort: status line printed" "$OUT" "TASK_METRICS:"
eq "besteffort: one task_metrics note" "$(grep -c 'task_metrics:' "$CASE/tel/.write_failures.log")" 1

# ---- wiring: every close writes the row ------------------------------------------------
wire_sandbox() {
  W="$TMP/$1"
  mkdir -p "$W/02_Tasks/Proj"
  cp -R "$REPO_ROOT/.scripts" "$W/.scripts"
  echo '{"persona":"Executioner"}' > "$W/.session_state.json"
  cp "$TASK" "$W/02_Tasks/Proj/Task A.md"
  WTASK="$W/02_Tasks/Proj/Task A.md"
}
run_close() {
  (cd "$PROJ" && bash "$W/.scripts/set_task_status.sh" --task-path "$WTASK" --from-status in_progress \
    --to-status done --source-persona Executioner >/dev/null 2>&1)
}
if command -v jq >/dev/null 2>&1; then
  wire_sandbox w1
  fresh_case wire1
  export TASK_METRICS_OPENCODE_DB="$OC_DB"
  run_close; RC=$?
  eq "wiring: close exits 0" "$RC" 0
  eq "wiring: status flipped" "$(grep -c '^status: done$' "$WTASK")" 1
  eq "wiring: exactly one row" "$(rt "$(ROWS)" count)" 1
  eq "wiring: row values" "$(rt "$(ROWS)" vals)" "$EXP_VALS"

  wire_sandbox w2
  fresh_case wire2
  echo "garbage" > "$TMP/corrupt.db"
  export TASK_METRICS_OPENCODE_DB="$TMP/corrupt.db"
  echo "not a dir" > "$CASE/tel/tasks"
  run_close; RC=$?
  eq "wiring corrupt: close exits 0" "$RC" 0
  eq "wiring corrupt: status flipped" "$(grep -c '^status: done$' "$WTASK")" 1

  wire_sandbox w3
  fresh_case wire3
  (cd "$PROJ" && bash "$W/.scripts/set_task_status.sh" --task-path "$WTASK" --from-status in_progress \
    --to-status blocked --source-persona Executioner >/dev/null 2>&1)
  eq "wiring: non-done flip writes no row" "$(ls "$CASE/tel/tasks" 2>/dev/null | wc -l | tr -d ' ')" 0
else
  fail "wiring: jq missing (required by persona_check.sh)"
fi

# ---- stores untouched, no stray files ----------------------------------------------------
[ "$(store_snap)" = "$SNAP_BEFORE" ] && pass "stores: byte-identical, no files added" || fail "stores changed during runs"
eq "project dir: no new files" "$(listing "$PROJ")" "$PROJ_BEFORE"
kill_holder() { touch "$STOP"; wait "$HOLDER_PID" 2>/dev/null; HOLDER_PID=""; }
kill_holder

# ---- static checks ----------------------------------------------------------------------
for p in curl wget 'http://' 'https://' 'claude -p' 'opencode run' 'gemini ' title description; do
  if grep -qF -- "$p" "$SCRIPT"; then fail "static: script contains '$p'"; else pass "static: script free of '$p'"; fi
done
for p in mkdtemp copy2; do
  grep -qF -- "$p" "$SCRIPT" && pass "static: script uses $p" || fail "static: script lacks $p"
done
grep -qxF '04_Logs/Telemetry/tasks/' "$REPO_ROOT/.gitignore" && pass "static: .gitignore has tasks/" || fail "static: .gitignore lacks tasks/"
git -C "$REPO_ROOT" check-ignore -q 04_Logs/Telemetry/tasks/2026-11.jsonl && pass "static: tasks row path is git-ignored" || fail "static: tasks row path not git-ignored"
grep -qF 'task_metrics_line.sh' "$REPO_ROOT/.scripts/set_task_status.sh" && pass "static: set_task_status calls the script" || fail "static: set_task_status lacks the call"

# ---- live safety (reported, never asserted) ---------------------------------------------
echo "NOTE: live tasks/ rows before=$LIVE_ROWS_BEFORE after=$(live_rows)"
echo "NOTE: live .write_failures.log bytes before=$LIVE_LOG_BEFORE after=$(live_log)"

if [ "$FAILS" -eq 0 ]; then echo "ALL GREEN"; exit 0; fi
echo "$FAILS FAILED"
exit 1
