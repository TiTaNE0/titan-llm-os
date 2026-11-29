"""Acceptance fixtures: one timeline, three native harness layouts. Usage: gen_fixtures.py <out> <proj>"""
import sys, os, json, re, sqlite3, datetime as dt
out, proj = sys.argv[1], sys.argv[2]
SENT = "SECRET-PROMPT-SENTINEL"
U = dt.timezone.utc
def T(h, m, s=0): return dt.datetime(2026, 11, 20, h, m, s, tzinfo=U)
def ms(t): return int(t.timestamp() * 1000)
def iso(t): return t.strftime("%Y-%m-%dT%H:%M:%SZ")
def mid(a, b): return a + (b - a) / 2
GATE = "bash tests/test_fixture_gate.sh"
FULL = "cd %s && %s" % (proj, GATE)
SKIP = "FG_SKIP_SUITES=1 " + GATE
RG = 'bash .vault_link/.scripts/run_gateway.sh --task-path "/x/Task A.md"'
COORD = "c0ffee00-0000-4000-8000-000000000001"
OTHER = "/nowhere/other"
# key, role, model, dir, segments, shell calls
RUNS = [
 ("pl", "planner", "m-planner", proj, [(T(10,0,10), T(10,10,10)), (T(10,11), T(10,12))], []),
 ("b1", "builder", "m-builder", proj, [(T(10,15), T(10,35))], [(T(10,20), T(10,22), SKIP)]),
 ("tv", "test-verifier", "m-tv", proj, [(T(10,40), T(10,50))], [(T(10,42), T(10,46), FULL)]),
 ("b2", "builder", "m-builder", proj, [(T(10,55), T(11,5))], []),
 ("va", "validator", "m-val", proj, [(T(11,10), T(11,20))], []),
 ("x1", "builder", "m-decoy", OTHER, [(T(10,30), T(10,40))], []),
 ("x2", "builder", "m-decoy", proj, [(T(9,0), T(9,10))], []),
 ("x3", "general-purpose", "m-decoy", proj, [(T(10,30), T(10,40))], []),
]
def dump(path, rows):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        for r in rows: f.write(json.dumps(r) + "\n")

# ---- Claude Code
def cts(t): return t.strftime("%Y-%m-%dT%H:%M:%S.000Z")
def cu(t, c, pid, **x):
    d = {"type": "user", "promptId": pid, "timestamp": cts(t), "message": {"role": "user", "content": c}}
    d.update(x); return d
def ca(t, blocks, model="x"):
    return {"type": "assistant", "timestamp": cts(t), "message": {"role": "assistant", "model": model, "content": blocks}}
def ctr(t, tid, pid): return cu(t, [{"type": "tool_result", "tool_use_id": tid, "content": "ok"}], pid)
def cc():
    root = os.path.join(out, "cc")
    for key, role, model, d, segs, calls in RUNS:
        ev = []
        for i, (s, e) in enumerate(segs):
            if i == 0:
                ev += [(s, 0, cu(s, "brief " + SENT, "p%s0" % key)),
                       (s, 1, cu(s, "<system-reminder>r</system-reminder>", "p%s0" % key, isMeta=True)),
                       (e - dt.timedelta(seconds=1), 4, cu(e - dt.timedelta(seconds=1), "<task-notification>n</task-notification>", "pn", origin={"kind": "task-notification"}))]
            else:
                ev.append((s, 0, cu(s, "resume", "p%s%d" % (key, i), isMeta=True, origin={"kind": "coordinator"})))
            m = mid(s, e)
            ev += [(m, 2, ca(m, [{"type": "text", "text": "w"}], model)),
                   (m + dt.timedelta(seconds=1), 3, ctr(m + dt.timedelta(seconds=1), "none%s%d" % (key, i), "pr%s%d" % (key, i))),
                   (e, 5, ca(e, [{"type": "text", "text": "d"}], model))]
        for j, (a, b, cmd) in enumerate(calls):
            tid = "tu%s%d" % (key, j)
            ev += [(a, 2, ca(a, [{"type": "tool_use", "id": tid, "name": "Bash", "input": {"command": cmd}}], model)), (b, 3, ctr(b, tid, "pc%s%d" % (key, j)))]
        ev.sort(key=lambda x: (x[0], x[1]))
        slug = re.sub(r"[^A-Za-z0-9]", "-", d)
        p = os.path.join(root, slug, "sess-main" if d == proj else "sess-o", "subagents", "agent-%s.jsonl" % key)
        dump(p, [x[2] for x in ev])
        json.dump({"agentType": role, "description": SENT}, open(p[:-6] + ".meta.json", "w"))
    co = [cu(T(9,50), "op " + SENT, "c0"),
          ca(T(11,25), [{"type": "tool_use", "id": "g1", "name": "Bash", "input": {"command": RG}}]),
          ctr(T(11,31), "g1", "c1"), ca(T(11,40), [{"type": "text", "text": "idle"}]), cu(T(11,45), "reply", "c3")]
    dump(os.path.join(root, re.sub(r"[^A-Za-z0-9]", "-", proj), "sess-main.jsonl"), co)

# ---- Antigravity
def hdr(a, b, ok=True):
    h = "Created At: %s\nCompleted At: %s\n" % (iso(a), iso(b))
    return h + h + ("Command exited with code 0\n" if ok else "Command still running\n")
def ag(name, na):
    root = os.path.join(out, name)
    for key, role, model, d, segs, calls in RUNS:
        ev = []
        for i, (s, e) in enumerate(segs):
            if i == 0:
                ev += [(s, 0, dict(source="SYSTEM", type="SYSTEM_MESSAGE", content="sender=system notice")),
                       (s, 1, dict(source="SYSTEM", type="SYSTEM_MESSAGE", content="sender=%s go" % COORD)),
                       (s, 2, dict(source="MODEL", type="PLANNER_RESPONSE", model=model, tool_calls=[
                           {"name": "read_file", "args": {"Path": "/h/.gemini/plugins/kit/agents/%s.md" % role}},
                           {"name": "read_file", "args": {"Path": d + "/CLAUDE.md"}}]))]
            else:
                ev.append((s, 0, dict(source="SYSTEM", type="SYSTEM_MESSAGE", content="sender=%s resume" % COORD)))
            m = mid(s, e)
            ev += [(m, 3, dict(source="MODEL", type="PLANNER_RESPONSE", model=model)),
                   (m + dt.timedelta(seconds=1), 4, dict(source="MODEL", type="GENERIC", content="out")),
                   (e, 7, dict(source="MODEL", type="PLANNER_RESPONSE", model=model))]
        for a, b, cmd in calls:
            ev += [(a, 5, dict(source="MODEL", type="PLANNER_RESPONSE", model=model, tool_calls=[{"name": "run_command", "args": {"CommandLine": cmd, "Cwd": d}}])),
                   (b, 6, dict(source="MODEL", type="GENERIC", content=hdr(a, b, not (na and key == "tv"))))]
        ev.sort(key=lambda x: (x[0], x[1]))
        dump(os.path.join(root, key + "-brain", ".system_generated", "logs", "transcript_full.jsonl"),
             [dict(x[2], step_index=i, status="DONE", created_at=iso(x[0])) for i, x in enumerate(ev)])
    co = [(T(9,50), dict(source="USER_EXPLICIT", type="USER_INPUT", content="op")),
          (T(11,25), dict(source="MODEL", type="PLANNER_RESPONSE", model="m-c", tool_calls=[{"name": "run_command", "args": {"CommandLine": RG}}])),
          (T(11,31), dict(source="MODEL", type="GENERIC", content=hdr(T(11,25), T(11,31)))),
          (T(11,40), dict(source="MODEL", type="PLANNER_RESPONSE", model="m-c")),
          (T(11,45), dict(source="USER_EXPLICIT", type="USER_INPUT", content="reply"))]
    dump(os.path.join(root, COORD, ".system_generated", "logs", "transcript_full.jsonl"),
         [dict(x[1], step_index=i, status="DONE", created_at=iso(x[0])) for i, x in enumerate(co)])

# ---- OpenCode (plain journal mode; WAL recovery is covered by the builder gateway)
def oc():
    d = os.path.join(out, "oc"); os.makedirs(d)
    c = sqlite3.connect(os.path.join(d, "opencode.db"))
    c.execute("CREATE TABLE session_v2 (id text PRIMARY KEY, parent_id text, agent text, model text, directory text, title text, time_created integer)")
    c.execute("CREATE TABLE session_message (id text PRIMARY KEY, session_id text, type text, seq integer, time_created integer, time_updated integer, data text)")
    c.execute("CREATE TABLE session_part (message_id text, session_id text, ordinal integer, type text, call_id text, time_created integer, time_updated integer, data text)")
    n = [0]
    def msg(sid, seq, typ, t):
        n[0] += 1; i = "m%d" % n[0]
        c.execute("INSERT INTO session_message VALUES (?,?,?,?,?,?,?)", (i, sid, typ, seq, ms(t), ms(t), json.dumps({"text": SENT}))); return i
    def part(i, sid, cmd, a, b):
        c.execute("INSERT INTO session_part VALUES (?,?,?,?,?,?,?,?)", (i, sid, 0, "tool", "c", ms(a), ms(b),
                  json.dumps({"type": "tool", "name": "shell", "state": {"input": {"command": cmd}}})))
    c.execute("INSERT INTO session_v2 VALUES (?,?,?,?,?,?,?)", ("coord", None, None, None, proj, SENT, ms(T(9,50))))
    for key, role, model, dr, segs, calls in RUNS:
        sid = "s_" + key
        c.execute("INSERT INTO session_v2 VALUES (?,?,?,?,?,?,?)", (sid, "coord", role, json.dumps({"id": model}), dr, SENT, ms(segs[0][0])))
        seq = 0
        for s, e in segs:
            msg(sid, seq, "user", s); m2 = msg(sid, seq + 1, "assistant", mid(s, e)); msg(sid, seq + 2, "idle", e); seq += 3
            for a, b, cmd in calls:
                if s <= a <= e: part(m2, sid, cmd, a, b)
    msg("coord", 0, "user", T(9,50)); mg = msg("coord", 1, "assistant", T(11,25)); part(mg, "coord", RG, T(11,25), T(11,31))
    msg("coord", 2, "assistant", T(11,39,30)); msg("coord", 3, "idle", T(11,40)); msg("coord", 4, "user", T(11,45)); msg("coord", 5, "assistant", T(11,46))
    c.commit(); c.close()
cc(); ag("ag", False); ag("ag_na", True); oc()
