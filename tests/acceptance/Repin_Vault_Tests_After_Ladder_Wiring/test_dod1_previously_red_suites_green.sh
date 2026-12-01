#!/usr/bin/env bash
# DoD 1: every vault test that went red after the Resolution_Ladder_Wiring merge is green again, and the
# repinned checks themselves actually ran and passed (not an early exit before them).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# run_suite <name> <expected-rc> <cmd...> : bounded, skip env set, output kept in $TMP/<name>.out
run_suite() {
  local n="$1" want="$2" rc; shift 2
  ( cd "$VAULT" && ACC_SKIP_GATEWAY=1 bounded 150 "$@" ) > "$TMP/$n.out" 2>&1; rc=$?
  [ "$rc" -eq 142 ] && { fail "$n timed out"; return; }
  eq "$n exit code" "$rc" "$want"
  if grep -q '^FAIL' "$TMP/$n.out"; then fail "$n prints FAIL lines: $(grep -m3 '^FAIL' "$TMP/$n.out" | tr '\n' '|')"; else pass "$n prints no FAIL line"; fi
}
# ran <name> <exact PASS/ok label> : the suite output contains the check's pass line
ran() { grep -qxF -- "$2" "$TMP/$1.out" && pass "$1 ran: $2" || fail "$1 never passed: $2"; }

run_suite fw 0 env ECF_SKIP_SUITES=1 bash tests/test_execute_task_coordinator_firewall.sh
ran fw "PASS: DoD3 Builder failure section phrases"
ran fw "PASS: DoD4 Step 16 has: | queued close_gate | deferred (<rung>)>"

O="tests/acceptance/$FW_DIR"
run_suite orch 0 bash "$O/test_dod3_builder_failure_orchestrator.sh"
for l in "Orchestrator branch has no menu/HALT" "Orchestrator branch routes builder_failure to the Resolution ladder" \
  "ladder table maps builder_failure to T3 (build class)" "T5 queue command found" "T5 queue command exits 0 in the sandbox" \
  "queue entry has 'state: close_gate'" "queue entry has 'source: orchestrator'" "queue entry has 'reason: circuit breaker: task_rollback E3: fixture'" \
  "exactly one queue entry" "T5 deferred route reports Step 16 outcome deferred (<rung>)" "Step 16 outcome list includes deferred (<rung>)"; do
  ran orch "PASS: $l"
done
run_suite nt 0 bash "$O/test_dod3_dod4_no_takeover_rules.sh"
ran nt "PASS: Steps 11-13 never skipped"
run_suite intr 0 bash "$O/test_dod3_builder_failure_interactive.sh"
run_suite dod7 0 bash "$O/test_dod7_gateway_skip_mode.sh"

run_suite pm 0 bash tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh
ran pm "ok: escalate source mapping"
ran pm "ok: escalate reviewer flag routes to the Resolution ladder"

run_suite close 0 bash tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh
ran close "ok: exec Step 16 pin kept"
ran close "ok: tick Step 5 outcome set"

# skip mode exits 1 by design: it prints the not-a-gateway-pass banner
run_suite chain 1 env CHAIN_SKIP_SUITES=1 bash tests/test_chain_consolidation.sh
grep -qxF 'suites skipped: not a gateway pass' "$TMP/chain.out" && pass "chain consolidation skip banner" || fail "chain consolidation skip banner missing"
ran chain "PASS: DoD2 states 4 agent starts"
ran chain "PASS: DoD2 description 4-agent"
done_
