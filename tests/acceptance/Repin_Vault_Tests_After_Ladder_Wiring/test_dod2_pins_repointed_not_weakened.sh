#!/usr/bin/env bash
# DoD 2: each repointed pin names the new kit wording and nothing was deleted, loosened or disabled.
# Strongest check: the pre-repin test (fixed commit 08bbf31, not HEAD) with ONLY the documented pin substitutions applied is
# byte-identical to the edited test on disk, so no other line (no check, no skip) moved.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
cd "$VAULT" || exit 1
BASE=08bbf31b764672be096f12484e1f9600b43865f4

BT='`'
P_ROUTE="go to ${BT}§ Resolution ladder${BT} with input ${BT}builder_failure${BT}"
P_S16='| queued close_gate | deferred (<rung>)>'
P_NT='Step 12 and Step 13 in lane chain; lane quick continues at Q5.'
P_ESC_SRC="${BT}--source orchestrator${BT} applies to this degraded and not-persisted case."
P_ESC_FLAG="- Reviewer FLAG with REV = 2 → ${BT}§ Resolution ladder${BT} with input ${BT}reviewer_flag${BT}; the evidence is the findings flattened to one line."
P_TICK='<outcome: queued spec_gate | queued close_gate | closed | deferred (<rung>) | skipped>'

# every new pin is a verbatim sentence of the current kit text
for pin in "$P_ROUTE" "$P_S16" "Steps 11-13 are never skipped: after a successful retry the run continues through Step 11, Step 12 and Step 13 in lane chain; lane quick continues at Q5." \
  "$P_ESC_SRC" "$P_ESC_FLAG" \
  "Lane chain: go to ${BT}§ Resolution ladder${BT} with input ${BT}builder_failure${BT}; the evidence is the item 3 report, flattened to one line." \
  "| ${BT}builder_failure${BT} | § Builder failure | build | T3 |" "the Step 16 outcome is ${BT}deferred (<rung>)${BT}"; do
  in_file "$EXEC_MD" "$pin" && pass "kit execute_task.md contains pin: $pin" || fail "pin not in kit execute_task.md: $pin"
done
in_file "$TICK_MD" "$P_TICK" && pass "kit orchestrator_tick.md contains the Step 5 outcome set" || fail "tick Step 5 outcome set not in kit text"
grep -qF -- '--state close_gate --source orchestrator --run-id "$ORCH_RUN_ID" --reason "circuit breaker: $CB_FAIL"' "$EXEC_MD" && pass "kit T5 queue line carries close_gate/orchestrator/circuit breaker" || fail "kit T5 queue line differs from the test's expectation"

# retired wording is gone from each edited test; new wording is present
f="tests/test_execute_task_coordinator_firewall.sh"
! in_file "$f" "'--state no_progress'" && ! in_file "$f" "'queued no_progress'" && pass "firewall gateway: no retired no_progress pin" || fail "firewall gateway still pins no_progress"
in_file "$f" "$P_ROUTE" && in_file "$f" "'$P_S16'" && pass "firewall gateway: new pins present" || fail "firewall gateway: new pins missing"
f="tests/acceptance/$FW_DIR/test_dod3_builder_failure_orchestrator.sh"
! in_file "$f" 'no_progress' && pass "orchestrator acceptance: no no_progress left" || fail "orchestrator acceptance still mentions no_progress"
f="tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh"
! in_file "$f" 'pm_reviewer` applies to the reviewer-flag case' && in_file "$f" "$P_ESC_SRC" && in_file "$f" "$P_ESC_FLAG" && pass "PM revision loop: old pin gone, both new halves pinned" || fail "PM revision loop pins wrong"
f="tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh"
! in_file "$f" 'no_progress' && in_file "$f" "$P_S16" && in_file "$f" "$P_TICK" && pass "close wiring: old pins gone, new pins present" || fail "close wiring pins wrong"

# Comparisons are against the fixed pre-repin commit, never HEAD: once this task is committed HEAD holds the
# repinned text and a later unrelated edit to one of these files must not turn the checks red.
base() { git show "$BASE:$1"; }
# expected <file> <out> : pre-repin text with ONLY the documented pin substitutions applied; returns 1 when the
# file has no substitution recipe (the orchestrator acceptance is a one-for-one rewrite)
expected() {
  local f="$1" out="$2"
  base "$f" > "$TMP/sub.in"
  case "$f" in
    tests/test_execute_task_coordinator_firewall.sh)
      mutate "$TMP/sub.in" "$TMP/sub.1" "'--state no_progress'" "'$P_ROUTE'"
      mutate "$TMP/sub.1" "$out" "'queued no_progress'" "'$P_S16'" ;;
    tests/acceptance/$FW_DIR/test_dod3_dod4_no_takeover_rules.sh)
      mutate "$TMP/sub.in" "$out" 'Step 12 and Step 13.' "$P_NT" ;;
    tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh)
      mutate "$TMP/sub.in" "$TMP/sub.1" "'| queued no_progress>'" "'$P_S16'"
      mutate "$TMP/sub.1" "$out" "'<outcome: queued spec_gate | queued close_gate | closed | skipped>'" "'$P_TICK'" ;;
    tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh)
      # one pin replaced, one line added right after it
      mutate "$TMP/sub.in" "$out" "'${BT}--source pm_reviewer${BT} applies to the reviewer-flag case'" "'$P_ESC_SRC'
has \"escalate reviewer flag routes to the Resolution ladder\" \"\$ESC\" '$P_ESC_FLAG'" ;;
    tests/test_chain_consolidation.sh)
      # printf-pipe becomes here-string, same grep flag
      perl -pe 's/printf \x27%s\\n\x27 "\$2" \| grep (-q\w) -- "\$3"/grep $1 -- "\$3" <<< "\$2"/' "$TMP/sub.in" > "$out" ;;
    *) return 1 ;;
  esac
}
# diff_side <left|right> <a> <b> : lines only in a (left) or only in b (right), blank lines dropped
diff_side() { local m='>'; [ "$1" = left ] && m='<'; diff "$2" "$3" | sed -n "s/^$m //p" | grep -v '^[[:space:]]*$' || true; }
# site_lines <file> : the lines this task added, i.e. the documented substitution sites only
site_lines() {
  local f="$1" i; i="$TMP/exp.$(printf '%s' "$f" | cksum | cut -d' ' -f1)"
  if expected "$f" "$i"; then base "$f" > "$TMP/site.base"; diff_side right "$TMP/site.base" "$i"
  else base "$f" > "$TMP/site.base"; diff_side right "$TMP/site.base" "$f" | grep -E 'ladder|builder_failure|close_gate|deferred|CB_|\$TMP/rl|T5' || true; fi
}

# While the task diff is uncommitted the comparison is strict (byte equality below, scan over the whole diff vs the
# pre-repin commit). After the commit, later unrelated edits are tolerated: the site-only proof below applies, and the
# scan still covers every added line vs the pre-repin commit except additions to the envp list line of the chain test.
if git cat-file -e HEAD:tests/test_repin_ladder_wiring.sh 2>/dev/null; then COMMITTED=1; else COMMITTED=0; fi

# no skip / disable / wildcard / swallow introduced anywhere in the lines added vs the pre-repin commit
for f in "${EDITED[@]}"; do
  if [ -z "$(site_lines "$f")" ]; then fail "$f: no substitution-site lines found vs pre-repin commit, loosening scan has nothing to scan"; continue; fi
  base "$f" > "$TMP/scan.base"
  d="$(diff_side right "$TMP/scan.base" "$f")"
  # a later task may extend the envp list of the chain test with its own *_SKIP_SUITES entry
  [ "$COMMITTED" = 1 ] && [ "$f" = tests/test_chain_consolidation.sh ] && d="$(grep -vE '^[[:space:]]*envp=""; \[ "\$b" = ' <<< "$d" || true)"
  bad="$(perl -ne 'print "$.:$_" if /_SKIP|SKIP_|\bexit 0\b|\|\| true|\.\*|\.\+|grep -[a-z]*E|^\s*#\s*(pass|fail|has|eq|grep)\b|^\s*:\s/' <<< "$d" || true)"
  # want_re keeps its pre-existing -qE; the flag sequence of the chain helpers is pinned separately below
  [ "$f" = tests/test_chain_consolidation.sh ] && bad="$(grep -v 'grep -qE' <<< "$bad" || true)"
  [ -z "$bad" ] && pass "$f: added lines add no skip/disable/wildcard" || fail "$f: suspicious added lines: $bad"
done

# grep flag sequence of the chain helpers is unchanged (-qF, -qF, -qE, -qw)
flags() { grep -oE 'grep -q[A-Za-z]* --' | tr '\n' ' '; }
helpers() { sed -n '/^want() {/,/^eq() {/p'; }
old_flags="$(base tests/test_chain_consolidation.sh | helpers | flags)"
new_flags="$(helpers < "$CHAIN" | flags)"
eq "chain helpers keep their grep flags in order" "$new_flags" "$old_flags"
eq "chain helper flags are -qF -qF -qE -qw" "$new_flags" 'grep -qF -- grep -qF -- grep -qE -- grep -qw -- '

# check labels: every pre-repin label is still present (only the four retired orchestrator labels may change)
labels() { sed -nE 's/.*[[:space:](](pass|fail|has|hasnt|eq|want|deny|want_re|deny_w|require_all|expect)[[:space:]]+"([^"]*)".*/\2/p' | sort -u; }
RETIRED='queue command found
queue_attention accepts the no_progress escalation (exit 0)
routes to Step 15 with outcome queued no_progress
Step 16 outcome list includes queued no_progress
queue command missing
Step 15 routing missing
Step 16 lacks queued no_progress'
for f in "${EDITED[@]}"; do
  lost="$(comm -23 <(base "$f" | labels) <(labels < "$f") | grep -vxF -f <(printf '%s\n' "$RETIRED") || true)"
  [ -z "$lost" ] && pass "$f: no check label lost" || fail "$f: labels lost: $(tr '\n' '|' <<< "$lost")"
done

# exact-substitution proof: pre-repin content + documented substitutions == file on disk. When the file has
# since gained unrelated edits (only allowed once the task is committed), the proof narrows to the sites: every
# substituted-in line is present and every retired line is gone.
subst_check() { # <file>
  local f="$1" i; i="$TMP/exp.$(printf '%s' "$f" | cksum | cut -d' ' -f1)"
  expected "$f" "$i" || return 0
  if cmp -s "$i" "$f"; then pass "$f: equals pre-repin text plus only the documented substitutions"; return; fi
  if [ "$COMMITTED" = 0 ]; then fail "$f: differs from pre-repin text by more than the documented substitutions: $(diff "$i" "$f" | head -8 | tr '\n' '|')"; return; fi
  local line miss=""; base "$f" > "$TMP/site.base"
  while IFS= read -r line; do grep -qxF -- "$line" "$f" || miss="$miss|missing: $line"; done < <(diff_side right "$TMP/site.base" "$i")
  while IFS= read -r line; do ! grep -qxF -- "$line" "$f" || miss="$miss|retired line still present: $line"; done < <(diff_side left "$TMP/site.base" "$i")
  [ -z "$miss" ] && pass "$f: documented substitution sites intact (file has later unrelated edits)" || fail "$f: differs from pre-repin text by more than the documented substitutions: $(head -c 600 <<< "$miss")"
}
for f in "${EDITED[@]}"; do subst_check "$f"; done

# orchestrator acceptance: one-for-one rewrite never has fewer checks than before
f="tests/acceptance/$FW_DIR/test_dod3_builder_failure_orchestrator.sh"
oldn="$(base "$f" | grep -cE '(pass|fail|eq) "')"; newn="$(grep -cE '(pass|fail|eq) "' "$f")"
[ "$newn" -ge "$oldn" ] && pass "orchestrator acceptance keeps at least as many check lines ($newn >= $oldn)" || fail "orchestrator acceptance lost checks ($newn < $oldn)"
# no edited test is disabled by mode bits or an early exit before its checks
for f in "${EDITED[@]}"; do
  [ -f "$f" ] && ! grep -qE '^[[:space:]]*exit 0[[:space:]]*$' "$f" && pass "$f: no bare early 'exit 0'" || { base "$f" | grep -qE '^[[:space:]]*exit 0[[:space:]]*$' && pass "$f: bare exit 0 pre-existing" || fail "$f: bare early exit 0 added"; }
done
done_
