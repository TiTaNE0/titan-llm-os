#!/usr/bin/env bash
# DoD3 (Orchestrator): under a run id there is no menu; the builder failure routes to the Resolution ladder
# (builder_failure -> T3), and the T5 control-plane queue line, verbatim, lands a close_gate entry in the
# sandbox Needs_Attention queue; the deferred route and Step 16 can report the outcome.
. "$(dirname "$0")/_lib.sh"
sandbox; project
section "$ET" '^## Builder failure$' > "$TMP/bf"
section "$ET" '^## Resolution ladder$' > "$TMP/rl"

grep -qF 'Under an Orchestrator run (`$ORCH_RUN_ID` non-empty) there is no menu and no HALT:' "$TMP/bf" && pass "Orchestrator branch has no menu/HALT" || fail "Orchestrator no-HALT rule missing"
grep -qF 'Lane chain: go to `§ Resolution ladder` with input `builder_failure`; the evidence is the item 3 report, flattened to one line.' "$TMP/bf" && pass "Orchestrator branch routes builder_failure to the Resolution ladder" || fail "ladder routing line missing"
grep -qF '| `builder_failure` | § Builder failure | build | T3 |' "$TMP/rl" && pass "ladder table maps builder_failure to T3 (build class)" || fail "ladder table row missing"
Q="$(fenced "$TMP/rl" '^CB_TASK=' | grep -F 'queue_attention.sh --task "[[$CB_TASK]]"')"
[ -n "$Q" ] && pass "T5 queue command found" || { fail "T5 queue command missing"; done_; }
RID="run-20261111T000000Z"
run_block "$Q" ORCH_RUN_ID="$RID" CB_TASK="$TASK" CB_FAIL="task_rollback E3: fixture" TELEMETRY_DIR="$SB/04_Logs/Telemetry"
eq "T5 queue command exits 0 in the sandbox" "$RC" 0
E="$(grep -F "[[$TASK]]" "$SB/Needs_Attention.md" 2>/dev/null)"
for f in 'state: close_gate' 'source: orchestrator' "run_id: $RID" 'reason: circuit breaker: task_rollback E3: fixture'; do
  case "$E" in *"$f"*) pass "queue entry has '$f'" ;; *) fail "queue entry lacks '$f' (got '$E')" ;; esac
done
eq "exactly one queue entry" "$(grep -cF "[[$TASK]]" "$SB/Needs_Attention.md" 2>/dev/null)" 1
grep -qF 'the Step 16 outcome is `deferred (<rung>)`' "$TMP/rl" && pass "T5 deferred route reports Step 16 outcome deferred (<rung>)" || fail "T5 deferred route missing"
section "$ET" '^## Step 16' | grep -qF '| queued close_gate | deferred (<rung>)>' && pass "Step 16 outcome list includes deferred (<rung>)" || fail "Step 16 lacks deferred (<rung>)"
done_
