#!/usr/bin/env bash
# DoD 6: the verification gateway stays green (skip mode) and the live queue file is byte-identical before
# and after. Also proves the gateway can fail: a kit whose text lacks the new wording turns it red, and a
# change to the queue during a run (scratch vault copy, never the live file) is caught.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
cd "$VAULT" || exit 1
GW=tests/test_repin_ladder_wiring.sh

user_sum() { { git diff HEAD -- Welcome.md 05_Content; git ls-files --others --exclude-standard -- 05_Content | xargs -I{} shasum {} 2>/dev/null; } | shasum; }
Q0="$(queue_sum)"; B0="$(brain_sum)"; K0="$(kit_text_sum)"; U0="$(user_sum)"

( RLW_SKIP_SUITES=1 bounded 150 bash "$GW" ) > "$TMP/gw.out" 2>&1; RC=$?
[ "$RC" -eq 142 ] && fail "gateway (RLW_SKIP_SUITES=1) timed out"
eq "gateway (RLW_SKIP_SUITES=1) exit code" "$RC" 0
grep -q '^FAIL' "$TMP/gw.out" && fail "gateway prints FAIL: $(grep -m3 '^FAIL' "$TMP/gw.out" | tr '\n' '|')" || pass "gateway prints no FAIL line"
grep -qxF 'ALL GREEN' "$TMP/gw.out" && pass "gateway prints ALL GREEN" || fail "gateway did not print ALL GREEN"
grep -qxF 'suites skipped: RLW_SKIP_SUITES=1' "$TMP/gw.out" && pass "skip mode banner printed" || fail "skip banner missing"
grep -q '^PASS: firewall gateway' "$TMP/gw.out" && fail "skip mode still ran the nested suites" || pass "skip mode runs no nested suite"
[ "$(grep -c '^PASS: RED ' "$TMP/gw.out")" -ge 15 ] && pass "gateway ran at least 15 RED controls ($(grep -c '^PASS: RED ' "$TMP/gw.out"))" || fail "gateway ran fewer than 15 RED controls"
grep -qxF 'PASS: live Needs_Attention.md unchanged' "$TMP/gw.out" && pass "gateway's own queue check passed" || fail "gateway's queue check line missing"

eq "live Needs_Attention.md byte-identical after the gateway run" "$(queue_sum)" "$Q0"
eq "03_Brain tracked content unchanged after the run" "$(brain_sum)" "$B0"
eq "kit command text unchanged after the run" "$(kit_text_sum)" "$K0"
eq "user's own dirty files (Welcome.md, 05_Content) unchanged after the run" "$(user_sum)" "$U0"

# the gateway is not vacuously green: a kit without the new wording makes it fail
KM="$TMP/kit_mutant"; mkdir -p "$KM/project-template/.claude/commands" "$KM/global/agents" "$KM/docs/cld"
cp "$CMDS/close_task.md" "$CMDS/orchestrator_tick.md" "$KM/project-template/.claude/commands/"
mutate "$EXEC_MD" "$KM/project-template/.claude/commands/execute_task.md" ' | deferred (<rung>)' ''
cp "$KIT/global/agents/pm-reviewer.md" "$KM/global/agents/"; cp "$KIT/docs/cld/pm-reviewer.md" "$KM/docs/cld/"
( KIT_ROOT="$KM" RLW_SKIP_SUITES=1 bounded 150 bash "$GW" ) > "$TMP/gwm.out" 2>&1; RC=$?
[ "$RC" -eq 1 ] && pass "gateway exits 1 on a kit that lacks the new Step 16 wording" || fail "gateway on mutant kit exited $RC, want 1"
grep -q '^FAIL' "$TMP/gwm.out" && pass "gateway prints FAIL lines on the mutant kit" || fail "gateway printed no FAIL line on the mutant kit"
grep -qE '^[0-9]+ check\(s\) failed$' "$TMP/gwm.out" && pass "gateway prints '<n> check(s) failed'" || fail "gateway lacks the failure summary"
grep -qxF 'ALL GREEN' "$TMP/gwm.out" && fail "gateway prints ALL GREEN on the mutant kit" || pass "gateway does not claim ALL GREEN on the mutant kit"

# queue change during a gateway run is detected: scratch vault copy, queue touched by a background writer
SV="$TMP/scratch_vault"; mkdir -p "$SV"
cp -R "$VAULT/tests" "$SV/tests"; cp -R "$VAULT/.scripts" "$SV/.scripts"; cp -R "$VAULT/00_Templates" "$SV/00_Templates"
printf 'queue stub\n' > "$SV/Needs_Attention.md"
( sleep 2; printf 'late write\n' >> "$SV/Needs_Attention.md" ) &
WR=$!
( cd "$SV" && RLW_SKIP_SUITES=1 bounded 150 bash tests/test_repin_ladder_wiring.sh ) > "$TMP/gwq.out" 2>&1; RC=$?
wait "$WR" 2>/dev/null
[ "$RC" -eq 1 ] && pass "gateway exits 1 when the queue file changes during the run" || fail "gateway on queue change exited $RC, want 1"
grep -qxF 'FAIL: live Needs_Attention.md changed' "$TMP/gwq.out" && pass "gateway reports 'live Needs_Attention.md changed'" || fail "queue-change line missing"
# and it stays green when the queue is left alone in the same scratch vault
( cd "$SV" && RLW_SKIP_SUITES=1 bounded 150 bash tests/test_repin_ladder_wiring.sh ) > "$TMP/gwq2.out" 2>&1; RC=$?
eq "gateway in the scratch vault is green when the queue is untouched" "$RC" 0

eq "live Needs_Attention.md still byte-identical at the end" "$(queue_sum)" "$Q0"
done_
