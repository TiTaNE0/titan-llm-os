#!/usr/bin/env bash
# task_metrics_line.sh
#
# One metrics row per closed task, computed from data the harness stores already hold
# (OpenCode SQLite, Claude Code transcripts, Antigravity transcripts). No model call, no
# agent self-report. Stores are opened read-only (OpenCode through a private temp copy).
#
# Row: <TELEMETRY_DIR>/tasks/<YYYY-MM>.jsonl (kept out of the top-level *.jsonl glob that
# metrics_aggregate.sh reads). Under an Orchestrator run (frontmatter orchestrator_run_id)
# one readable line is also appended to that run digest via run_digest.sh.
#
# Usage: task_metrics_line.sh --task-path <path> [--project-dir <dir>]
# Env:   TELEMETRY_DIR, TASK_METRICS_OPENCODE_DB, TASK_METRICS_CLAUDE_PROJECTS,
#        TASK_METRICS_ANTIGRAVITY_BRAIN, TASK_METRICS_DIGEST_DIR, TASK_METRICS_NOW (test seams)
# Exit:  always 0 (best-effort). Stdout: one line, "TASK_METRICS: wrote <file>" or
#        "TASK_METRICS: skipped <reason>". Diagnostics go to .write_failures.log as one note.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAULT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TELEMETRY_DIR="${TELEMETRY_DIR:-$VAULT_DIR/04_Logs/Telemetry}"

TASK_PATH=""
PROJECT_DIR=""
BAD_ARGS=0
while [ $# -gt 0 ]; do
  case "$1" in
    --task-path)   [ $# -ge 2 ] || { BAD_ARGS=1; break; }; TASK_PATH="$2"; shift 2 ;;
    --project-dir) [ $# -ge 2 ] || { BAD_ARGS=1; break; }; PROJECT_DIR="$2"; shift 2 ;;
    *)             BAD_ARGS=1; shift ;;
  esac
done

TASK_NAME="$(basename "${TASK_PATH:-unknown}" .md)"

note() {
  mkdir -p "$TELEMETRY_DIR" 2>/dev/null || true
  printf '%s\tnote\ttask_metrics:task=%s:%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$TASK_NAME" "$1" \
    >> "$TELEMETRY_DIR/.write_failures.log" 2>/dev/null || true
}

finish() { echo "TASK_METRICS: $1"; exit 0; }

[ "$BAD_ARGS" -eq 0 ] && [ -n "$TASK_PATH" ] || { note "bad-args"; finish "skipped bad-args"; }
[ -f "$TASK_PATH" ] || { note "bad-args"; finish "skipped missing-task"; }
command -v python3 >/dev/null 2>&1 || { note "python3-missing"; finish "skipped python3-missing"; }

if [ -z "$PROJECT_DIR" ]; then
  PROJECT_DIR="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)" || PROJECT_DIR="$PWD"
fi

core() {
  python3 -I - "$TASK_PATH" "$PROJECT_DIR" "$TELEMETRY_DIR" <<'PY'
import sys, os, re, json, glob, signal, shutil, tempfile, sqlite3, datetime

KIT = {"planner", "pm-reviewer", "builder", "backend-builder", "frontend-builder",
       "test-verifier", "validator", "failure-panel", "researcher", "spec-writer",
       "story-writer"}
BUILD = {"builder", "backend-builder", "frontend-builder"}
GATE = {"planner", "pm-reviewer", "test-verifier", "validator"}
NA = "n/a"
KEYS7 = ("lead_time_min", "build_min", "gate_min", "full_gateway_min",
         "operator_wait_min", "rework_rounds")

notes = []


class Timeout(BaseException):
    pass


def on_alarm(*_):
    raise Timeout()


def note(r):
    if r not in notes:
        notes.append(r)


def ts_ms(v):
    if isinstance(v, (int, float)):
        return int(v)
    s = str(v).strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    d = datetime.datetime.fromisoformat(s)
    if d.tzinfo is None:
        d = d.replace(tzinfo=datetime.timezone.utc)
    return int(d.timestamp() * 1000)


def mins(ms):
    return max(0.0, round(ms / 60000.0, 1))


def read_jsonl(path):
    out = []
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if isinstance(d, dict):
                out.append(d)
    return out


# ---- task file -----------------------------------------------------------------
def read_task(path):
    fm, body, c = {}, [], 0
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if line == "---":
                c += 1
                continue
            if c == 1:
                m = re.match(r"([A-Za-z_]+):\s*(.*?)\s*$", line)
                if m:
                    fm[m.group(1)] = m.group(2)
            else:
                body.append(line)
    proj = re.sub(r"^\[\[|\]\]$", "", fm.get("project", "")).strip()
    if not proj:
        proj = os.path.basename(os.path.dirname(os.path.abspath(path)))
    run_id = fm.get("orchestrator_run_id", "")
    if not re.match(r"^[A-Za-z0-9._-]+$", run_id):
        run_id = NA
    cmd = ""
    for line in body:
        m = re.search(r"\*\*Test Command:\*\*\s*(.+)", line)
        if m:
            cmd = m.group(1).strip().strip("`").strip()
            break
    return {"task": os.path.basename(path)[:-3] if path.endswith(".md") else os.path.basename(path),
            "project": proj, "run_id": run_id, "created": fm.get("created", ""), "cmd": cmd}


# ---- full-gateway predicate ----------------------------------------------------
class Gate:
    def __init__(self, cmd, proj_dir):
        self.cmd, self.sig, self.skips = cmd, None, {"ACC_SKIP_GATEWAY"}
        for tok in cmd.split():
            if "/" in tok or tok.endswith(".sh") or tok.endswith(".py"):
                self.sig = tok
                break
        if self.sig:
            try:
                with open(os.path.join(proj_dir, self.sig), "r", errors="replace") as f:
                    head = "".join(f.readline() for _ in range(20))
                for m in re.finditer(r"([A-Z][A-Z0-9_]*SKIP[A-Z0-9_]*)=1", head):
                    self.skips.add(m.group(1))
            except OSError:
                pass

    def skip_env(self, c):
        for var in self.skips:
            for m in re.finditer(r"(?<![A-Za-z0-9_])" + re.escape(var) + r"=([^\s;&|]*)", c):
                if m.group(1).strip("'\"") not in ("", "0"):
                    return True
        return False

    def full(self, c):
        if re.search(r"(^|[\s;&|(/])run_gateway\.sh\s+--task-path", c):
            return True
        if not self.cmd:
            return False
        if self.sig:
            pat = (r"(?:^|[;&|(])\s*(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*"
                   r"(?:(?:bash|sh|zsh)(?:\s+-\S+)*\s+)?(?:\./)?" + re.escape(self.sig) +
                   r"(?=$|[\s;&|)])")
            executes = re.search(pat, c) is not None
        else:
            executes = self.cmd in c
        return executes and not self.skip_env(c)


# ---- shared helpers ------------------------------------------------------------
def dir_forms(d):
    forms = {d.rstrip("/") or "/", os.path.realpath(d).rstrip("/") or "/"}
    return forms


def dir_match(d, forms):
    d = str(d)
    return any(d == f or d.startswith(f + "/") for f in forms)


def clip(segs, lo, hi):
    return sum(max(0, min(e, hi) - max(s, lo)) for s, e in segs)


def mk_run(role, start, segs, models, gw, lo, hi):
    return {"role": role, "start": start, "busy": clip(segs, lo, hi),
            "segments": max(1, len(segs)), "models": set(m for m in models if m), "gw": gw}


def sum_gw(items):
    return None if any(i is None for i in items) else sum(items)


# ---- OpenCode adapter ----------------------------------------------------------
def shell_cmd(data):
    d = json.loads(data)
    if d.get("name") == "shell":
        return str((d.get("state") or {}).get("input", {}).get("command", ""))
    return None


def oc_model(raw):
    if not raw:
        return ""
    try:
        m = json.loads(raw)
        if isinstance(m, dict):
            return str(m.get("id") or m.get("modelID") or raw)
    except ValueError:
        pass
    return str(raw)


def oc_segments(rows):
    segs, s, last, on = [], 0, 0, False
    for typ, t in rows:
        if typ == "idle":
            if on:
                segs.append((s, t))
                on = False
        else:
            if not on:
                s, on = t, True
            last = t
    if on:
        segs.append((s, last))
    return segs


def oc_adapter(W):
    db = os.environ.get("TASK_METRICS_OPENCODE_DB") or os.path.expanduser("~/.local/share/opencode/opencode.db")
    if not os.path.isfile(db):
        return [], [], []
    tmp = tempfile.mkdtemp(prefix="task_metrics_")
    try:
        for suffix in ("", "-wal", "-shm"):
            if os.path.isfile(db + suffix):
                shutil.copy2(db + suffix, os.path.join(tmp, "opencode.db" + suffix))
        con = sqlite3.connect(os.path.join(tmp, "opencode.db"))
        try:
            return oc_read(con, W)
        finally:
            con.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def oc_read(con, W):
    lo, hi, notes_l = W["lo"], W["hi"], []
    runs, parents = [], []
    q = ("SELECT id, parent_id, agent, model, directory, time_created FROM session_v2 "
         "WHERE parent_id IS NOT NULL AND time_created BETWEEN ? AND ?")
    for sid, pid, agent, model, directory, tc in con.execute(q, (lo, hi)).fetchall():
        if agent not in KIT or not dir_match(directory, W["forms"]):
            continue
        rows = con.execute("SELECT type, time_created FROM session_message WHERE session_id=? ORDER BY seq",
                           (sid,)).fetchall()
        gw = 0
        for data, c, u in con.execute("SELECT data, time_created, time_updated FROM session_part "
                                      "WHERE session_id=? AND type='tool'", (sid,)).fetchall():
            cmd = shell_cmd(data)
            if cmd is not None and W["gate"].full(cmd):
                gw += max(0, u - c)
        runs.append(mk_run(agent, tc, oc_segments(rows), [oc_model(model)], gw, lo, hi))
        if pid not in parents:
            parents.append(pid)
    coords = []
    for pid in parents:
        if con.execute("SELECT 1 FROM session_v2 WHERE id=?", (pid,)).fetchone() is None:
            notes_l.append("coordinator-missing:opencode")
            coords.append({"gw": None, "wait": None})
            continue
        gw = wait = 0
        for data, c, u in con.execute("SELECT data, time_created, time_updated FROM session_part "
                                      "WHERE session_id=? AND type='tool' AND time_created BETWEEN ? AND ?",
                                      (pid, lo, hi)).fetchall():
            d = json.loads(data)
            cmd = shell_cmd(data)
            if cmd is not None and W["gate"].full(cmd):
                gw += max(0, u - c)
            if d.get("name") == "question":
                wait += max(0, u - c)
        idle = None
        for typ, t in con.execute("SELECT type, time_created FROM session_message WHERE session_id=? ORDER BY seq",
                                  (pid,)).fetchall():
            if typ == "idle":
                idle = t
            elif typ == "user":
                if idle is not None and lo <= t <= hi:
                    wait += max(0, t - idle)
                idle = None
        coords.append({"gw": gw, "wait": wait})
    return runs, coords, notes_l


# ---- Claude Code adapter -------------------------------------------------------
def blocks(d):
    c = (d.get("message") or {}).get("content")
    return c if isinstance(c, list) else []


def text_of(d):
    c = (d.get("message") or {}).get("content")
    if isinstance(c, str):
        return c
    for b in blocks(d):
        if isinstance(b, dict) and b.get("type") == "text":
            return str(b.get("text", ""))
    return ""


def has_tool_result(d):
    return any(isinstance(b, dict) and b.get("type") == "tool_result" for b in blocks(d))


def cc_segments(lines):
    segs, start, last, n_user, prev_pid = [], None, None, 0, None
    for d in lines:
        if d.get("type") not in ("user", "assistant") or "timestamp" not in d:
            continue
        t = ts_ms(d["timestamp"])
        if start is None:
            start = t
        elif d["type"] == "user" and n_user > 0 and not has_tool_result(d):
            origin = (d.get("origin") or {}).get("kind")
            pid = d.get("promptId")
            if origin == "coordinator":
                opens = True
            elif origin is None and not d.get("isMeta"):
                opens = pid is None or prev_pid is None or pid != prev_pid
            else:
                opens = False
            if opens:
                segs.append((start, last))
                start = t
        if d["type"] == "user":
            n_user += 1
            prev_pid = d.get("promptId")
        last = t
    if start is not None:
        segs.append((start, last))
    return segs


def cc_calls(lines, W, lo_hi=None):
    """Return (full gateway ms or None, askuser wait ms) over Bash/AskUserQuestion calls."""
    uses, asks, results = {}, {}, {}
    for d in lines:
        if "timestamp" not in d:
            continue
        t = ts_ms(d["timestamp"])
        for b in blocks(d):
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use":
                if lo_hi and not (lo_hi[0] <= t <= lo_hi[1]):
                    continue
                if b.get("name") == "Bash" and W["gate"].full(str((b.get("input") or {}).get("command", ""))):
                    uses[b.get("id")] = t
                elif b.get("name") == "AskUserQuestion":
                    asks[b.get("id")] = t
            elif b.get("type") == "tool_result":
                results[b.get("tool_use_id")] = t
    gw = sum_gw([results[i] - t if i in results else None for i, t in uses.items()])
    wait = sum(max(0, results[i] - t) for i, t in asks.items() if i in results)
    return gw, wait


def cc_coord(path, W):
    lines = read_jsonl(path)
    gw, wait = cc_calls(lines, W, (W["lo"], W["hi"]))
    prev = None
    for d in lines:
        if "timestamp" not in d:
            continue
        t = ts_ms(d["timestamp"])
        if (d.get("type") == "user" and not d.get("isMeta") and not d.get("isCompactSummary")
                and not has_tool_result(d)
                and (d.get("origin") or {}).get("kind") != "task-notification"
                and not text_of(d).startswith("<task-notification>")
                and W["lo"] <= t <= W["hi"] and prev is not None):
            wait += max(0, t - prev)
        prev = t
    return {"gw": gw, "wait": wait}


def cc_adapter(W):
    root = os.environ.get("TASK_METRICS_CLAUDE_PROJECTS") or os.path.expanduser("~/.claude/projects")
    runs, coords, notes_l, sessions = [], [], [], {}
    slugs = []
    for f in sorted(W["forms"]):
        s = re.sub(r"[^A-Za-z0-9]", "-", f)
        if s not in slugs:
            slugs.append(s)
    for slug in slugs:
        base = os.path.join(root, slug)
        for p in sorted(glob.glob(os.path.join(glob.escape(base), "*", "subagents", "agent-*.jsonl"))):
            if os.path.getmtime(p) * 1000 < W["lo"]:
                continue
            try:
                with open(p[:-6] + ".meta.json", "r", encoding="utf-8") as f:
                    meta = json.load(f)
            except (OSError, ValueError):
                meta = {}
            role = meta.get("agentType")
            lines = read_jsonl(p)
            stamped = [d for d in lines if "timestamp" in d]
            if role not in KIT or not stamped:
                continue
            start = ts_ms(stamped[0]["timestamp"])
            if not (W["lo"] <= start <= W["hi"]):
                continue
            models = [str((d.get("message") or {}).get("model", "")) for d in lines if d.get("type") == "assistant"]
            models = [m for m in models if m and m != "<synthetic>"] or [str(meta.get("model", ""))]
            gw, _ = cc_calls(lines, W)
            runs.append(mk_run(role, start, cc_segments(lines), models, gw, W["lo"], W["hi"]))
            sessions[os.path.join(base, os.path.basename(os.path.dirname(os.path.dirname(p))) + ".jsonl")] = 1
    for path in sorted(sessions):
        if os.path.isfile(path):
            coords.append(cc_coord(path, W))
        else:
            notes_l.append("coordinator-missing:claude-code")
            coords.append({"gw": None, "wait": None})
    return runs, coords, notes_l


# ---- Antigravity adapter -------------------------------------------------------
def ag_strings(step):
    for tc in step.get("tool_calls") or []:
        for v in (tc.get("args") or {}).values():
            if isinstance(v, str):
                yield v


def ag_header_ms(content, label):
    m = re.search(label + r":\s*(\S+)", content)
    return ts_ms(m.group(1)) if m else None


def ag_full_calls(steps, W, window=False):
    """Yield gateway durations (ms or None) for full-gateway run_command calls."""
    used = set()
    for i, st in enumerate(steps):
        for tc in st.get("tool_calls") or []:
            cmd = str((tc.get("args") or {}).get("CommandLine", ""))
            if tc.get("name") != "run_command" or not W["gate"].full(cmd):
                continue
            if window and not (W["lo"] <= ts_ms(st["created_at"]) <= W["hi"]):
                continue
            dur = None
            for j in range(i + 1, len(steps)):
                c = str(steps[j].get("content", ""))
                if j not in used and c.startswith("Created At:") and "Command exited with code" in c:
                    used.add(j)
                    a, b = ag_header_ms(c, "Created At"), ag_header_ms(c, "Completed At")
                    dur = None if a is None or b is None else max(0, b - a)
                    break
            yield dur


def ag_segments(steps):
    msg = ("SYSTEM_MESSAGE", "USER_INPUT")
    segs, start, last = [], None, None
    for i, st in enumerate(steps):
        t = ts_ms(st["created_at"])
        if start is None:
            start = t
        elif st.get("type") in msg and steps[i - 1].get("type") not in msg:
            segs.append((start, last))
            start = t
        last = t
    if start is not None:
        segs.append((start, last))
    return segs


def ag_role(steps):
    for st in steps:
        if st.get("source") != "MODEL":
            continue
        for tc in st.get("tool_calls") or []:
            if tc.get("name") == "read_file":
                m = re.search(r"/agents/([a-z-]+)\.md$", str((tc.get("args") or {}).get("Path", "")))
                if m:
                    return m.group(1)
    return None


def ag_coord(root, sid, W, notes_l):
    path = os.path.join(root, sid, ".system_generated", "logs", "transcript_full.jsonl")
    if not os.path.isfile(path):
        notes_l.append("coordinator-missing:antigravity")
        return {"gw": None, "wait": None}
    steps = [s for s in read_jsonl(path) if "created_at" in s]
    gws = list(ag_full_calls(steps, W, window=True))
    if None in gws:
        notes_l.append("gateway-duration-unknown:antigravity")
    wait = 0
    for i, st in enumerate(steps):
        t = ts_ms(st["created_at"])
        if (i > 0 and st.get("type") == "USER_INPUT" and st.get("source") == "USER_EXPLICIT"
                and W["lo"] <= t <= W["hi"]):
            wait += max(0, t - ts_ms(steps[i - 1]["created_at"]))
    return {"gw": sum_gw(gws), "wait": wait}


def ag_adapter(W):
    root = os.environ.get("TASK_METRICS_ANTIGRAVITY_BRAIN") or os.path.expanduser("~/.gemini/antigravity/brain")
    runs, notes_l, senders = [], [], []
    pat = os.path.join(glob.escape(root), "*", ".system_generated", "logs", "transcript_full.jsonl")
    for p in sorted(glob.glob(pat)):
        if os.path.getmtime(p) * 1000 < W["lo"]:
            continue
        steps = [s for s in read_jsonl(p) if "created_at" in s]
        if not steps:
            continue
        role = ag_role(steps)
        start = ts_ms(steps[0]["created_at"])
        if role not in KIT or not (W["lo"] <= start <= W["hi"]):
            continue
        if not any(f in s for st in steps for s in ag_strings(st) for f in W["forms"]):
            continue
        models = [str(st.get("model", "")) for st in steps if st.get("source") == "MODEL"]
        durs = list(ag_full_calls(steps, W))
        if None in durs:
            notes_l.append("gateway-duration-unknown:antigravity")
        runs.append(mk_run(role, start, ag_segments(steps), models, sum_gw(durs), W["lo"], W["hi"]))
        for st in steps:
            if st.get("type") == "SYSTEM_MESSAGE":
                m = re.search(r"sender=([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})", str(st.get("content", "")))
                if m:
                    if m.group(1) not in senders:
                        senders.append(m.group(1))
                    break
    coords = [ag_coord(root, s, W, notes_l) for s in senders]
    if runs and not senders:
        notes_l.append("coordinator-missing:antigravity")
        coords.append({"gw": None, "wait": None})
    return runs, coords, notes_l


ADAPTERS = (("opencode", oc_adapter), ("claude-code", cc_adapter), ("antigravity", ag_adapter))


# ---- window --------------------------------------------------------------------
def window_start(info, tel, prior_closed):
    starts = []
    for p in glob.glob(os.path.join(glob.escape(tel), "*.jsonl")):
        for d in read_jsonl(p):
            dur = d.get("duration_ms")
            if d.get("task") == info["task"] and isinstance(dur, (int, float)) and 0 <= dur <= 86400000:
                try:
                    starts.append(ts_ms(d["ts"]) - int(dur))
                except (KeyError, ValueError):
                    pass
    key = re.sub(r"[^A-Za-z0-9_.-]", "_", info["task"])
    for p in glob.glob(os.path.join(glob.escape(tel), ".timers", "*__" + glob.escape(key) + ".tmp")):
        try:
            with open(p, "r") as f:
                starts.append(int(f.read().strip()))
        except (OSError, ValueError):
            pass
    if not starts:
        return None
    s = min(starts)
    floors = list(prior_closed)
    try:
        floors.append(int(datetime.datetime.strptime(info["created"], "%Y-%m-%d").timestamp() * 1000))
    except ValueError:
        pass
    return max([s] + floors)


# ---- aggregation ---------------------------------------------------------------
def aggregate(runs, coords, close_ms):
    gws = [r["gw"] for r in runs] + [c["gw"] for c in coords]
    builders = [r for r in runs if r["role"] in BUILD]
    by_role = {}
    for r in runs:
        by_role[r["role"]] = by_role.get(r["role"], 0) + 1
    rework = sum(max(0, n - 1) for n in by_role.values()) + sum(r["segments"] - 1 for r in runs)
    waits = [c["wait"] for c in coords]
    build_ok = all(r["gw"] is not None for r in builders)
    models = {}
    for r in runs:
        models.setdefault(r["role"], set()).update(r["models"])
    models = {k: ",".join(sorted(v)) for k, v in sorted(models.items()) if v}
    return {
        "lead_time_min": mins(close_ms - min(r["start"] for r in runs)),
        "build_min": mins(sum(r["busy"] - r["gw"] for r in builders)) if build_ok else NA,
        "gate_min": mins(sum(r["busy"] for r in runs if r["role"] in GATE)),
        "full_gateway_min": NA if None in gws else mins(sum(gws)),
        "operator_wait_min": NA if (not waits or None in waits) else mins(sum(waits)),
        "rework_rounds": rework,
    }, models


def compute(info, proj_dir, tel, close_ms, prior_closed):
    na = ({k: NA for k in KEYS7}, {"name": NA, "models": NA})
    ws = window_start(info, tel, prior_closed)
    if ws is None or ws >= close_ms:
        note("no-window-start")
        return na
    W = {"lo": ws - 2000, "hi": close_ms, "forms": dir_forms(proj_dir), "gate": Gate(info["cmd"], proj_dir)}
    results = {}
    for name, fn in ADAPTERS:
        try:
            results[name] = fn(W)
        except Exception as e:
            note("layout:%s:%s" % (name, type(e).__name__))
            results[name] = ([], [], [])
    best = max(len(r[0]) for r in results.values())
    if best == 0:
        note("no-subagent-runs")
        return na
    winners = [n for n, _ in ADAPTERS if len(results[n][0]) == best]
    if len(winners) > 1:
        note("multiple-harnesses:" + ",".join(winners))
    runs, coords, anotes = results[winners[0]]
    for n in anotes:
        note(n)
    vals, models = aggregate(runs, coords, close_ms)
    return vals, {"name": winners[0], "models": models or NA}


# ---- storage -------------------------------------------------------------------
def prior_rows(tdir):
    rows = []
    for p in glob.glob(os.path.join(glob.escape(tdir), "*.jsonl")):
        rows.extend(read_jsonl(p))
    return rows


def digest_line(row):
    h = row["harness"]
    models = h["models"]
    m = NA if models == NA else ",".join("%s:%s" % kv for kv in models.items())
    return ("task_metrics [[%s]] harness=%s lead_time_min=%s build_min=%s gate_min=%s "
            "full_gateway_min=%s operator_wait_min=%s rework_rounds=%s models=%s"
            % (row["task"], h["name"], row["lead_time_min"], row["build_min"], row["gate_min"],
               row["full_gateway_min"], row["operator_wait_min"], row["rework_rounds"], m))


def write_row(tdir, row):
    try:
        os.makedirs(tdir, exist_ok=True)
        path = os.path.join(tdir, row["closed_at"][:7] + ".jsonl")
        with open(path, "a", encoding="utf-8") as f:
            f.write(json.dumps(row, ensure_ascii=False, separators=(",", ":")) + "\n")
        return path
    except Exception as e:
        note("write-failed:" + type(e).__name__)
        return None


def main():
    task_path, proj_dir, tel = sys.argv[1:4]
    signal.signal(signal.SIGALRM, on_alarm)
    signal.alarm(60)
    info = read_task(task_path)
    now = os.environ.get("TASK_METRICS_NOW")
    close_ms = ts_ms(now) if now else int(datetime.datetime.now(datetime.timezone.utc).timestamp() * 1000)
    closed_at = datetime.datetime.fromtimestamp(close_ms / 1000, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    tdir = os.path.join(tel, "tasks")
    prior = prior_rows(tdir)
    if any(r.get("project") == info["project"] and r.get("task") == info["task"] for r in prior):
        note("duplicate-row")
        return "SKIP=duplicate"
    closed = []
    for r in prior:
        try:
            if r.get("project") == info["project"]:
                closed.append(ts_ms(r["closed_at"]))
        except (KeyError, ValueError):
            pass
    try:
        vals, harness = compute(info, proj_dir, tel, close_ms, closed)
    except BaseException as e:
        note("timeout" if isinstance(e, Timeout) else "layout:core:" + type(e).__name__)
        vals, harness = {k: NA for k in KEYS7}, {"name": NA, "models": NA}
    signal.alarm(0)
    row = {"task": info["task"], "project": info["project"], "closed_at": closed_at, "run_id": info["run_id"]}
    row.update(vals)
    row["harness"] = harness
    path = write_row(tdir, row)
    if path is None:
        return "SKIP=write-failed"
    out = ["WROTE=" + path]
    if info["run_id"] != NA:
        out += ["DIGEST_RUN_ID=" + info["run_id"], "DIGEST_LINE=" + digest_line(row)]
    return "\n".join(out)


try:
    result = main()
except BaseException as e:
    note("layout:core:" + type(e).__name__)
    result = "SKIP=error"
print(result)
if notes:
    print("NOTES=" + ";".join(notes))
PY
}

OUT="$(core 2>/dev/null)" || OUT=""

WROTE=""; SKIP=""; NOTES=""; D_ID=""; D_LINE=""
while IFS= read -r l; do
  case "$l" in
    WROTE=*)          WROTE="${l#WROTE=}" ;;
    SKIP=*)           SKIP="${l#SKIP=}" ;;
    NOTES=*)          NOTES="${l#NOTES=}" ;;
    DIGEST_RUN_ID=*)  D_ID="${l#DIGEST_RUN_ID=}" ;;
    DIGEST_LINE=*)    D_LINE="${l#DIGEST_LINE=}" ;;
  esac
done <<EOF
$OUT
EOF

if [ -z "$WROTE" ] && [ -z "$SKIP" ]; then
  NOTES="${NOTES:+$NOTES;}layout:core:crash"
  SKIP="error"
fi

if [ -n "$WROTE" ] && [ -n "$D_ID" ] && [ -n "$D_LINE" ]; then
  DIGEST_ARGS=(--run-id "$D_ID" --line "$D_LINE")
  [ -n "${TASK_METRICS_DIGEST_DIR:-}" ] && DIGEST_ARGS+=(--digest-dir "$TASK_METRICS_DIGEST_DIR")
  "$SCRIPT_DIR/run_digest.sh" "${DIGEST_ARGS[@]}" >/dev/null 2>&1 || NOTES="${NOTES:+$NOTES;}digest-failed"
fi

[ -n "$NOTES" ] && note "$NOTES"

if [ -n "$WROTE" ]; then finish "wrote $WROTE"; fi
finish "skipped $SKIP"
