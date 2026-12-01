#!/usr/bin/env bash
# DoD 4: every repointed or added pin can fail. Each mutant is a scratch copy of the kit command text
# with the pinned wording removed wholesale (different surgery from the task gateway's own mutants);
# the target test must print the expected FAIL line, a clean copy must not, and nothing live is touched.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

BT='`'
mk_kit() { # <dir>
  mkdir -p "$1/project-template/.claude/commands" "$1/global/agents" "$1/docs/cld"
  cp "$CMDS/execute_task.md" "$CMDS/close_task.md" "$CMDS/orchestrator_tick.md" "$1/project-template/.claude/commands/"
  cp "$KIT/global/agents/pm-reviewer.md" "$1/global/agents/"; cp "$KIT/docs/cld/pm-reviewer.md" "$1/docs/cld/"
}
mk_vault() { # <dir> ; scratch vault, real .scripts copy (never a symlink to the live vault)
  local d="$1" t="$ACC/$FW_DIR"
  mkdir -p "$d/tests/acceptance/$FW_DIR" "$d/.claude/commands" "$d/00_Templates"
  cp "$t/_lib.sh" "$t/test_dod3_builder_failure_orchestrator.sh" "$t/test_dod3_dod4_no_takeover_rules.sh" "$d/tests/acceptance/$FW_DIR/"
  cp "$CMDS/execute_task.md" "$CMDS/close_task.md" "$d/.claude/commands/"
  cp -R "$VAULT/.scripts" "$d/.scripts"
  cp "$VAULT/00_Templates/Needs_Attention_Template.md" "$VAULT/00_Templates/Task_Template.md" "$d/00_Templates/"
}
# run <kind> <dir> <out> ; sets RC. Kinds: fw orch nt pm close
run() {
  local kind="$1" d="$2" out="$3" t="$2/tests/acceptance/$FW_DIR"
  case "$kind" in
    fw)    (cd "$VAULT" && KIT_ROOT="$d" ECF_SKIP_SUITES=1 ACC_SKIP_GATEWAY=1 bounded 150 bash tests/test_execute_task_coordinator_firewall.sh) > "$out" 2>&1 ;;
    orch)  (cd "$VAULT" && ACC_SKIP_GATEWAY=1 bounded 150 bash "$t/test_dod3_builder_failure_orchestrator.sh") > "$out" 2>&1 ;;
    nt)    (cd "$VAULT" && ACC_SKIP_GATEWAY=1 bounded 150 bash "$t/test_dod3_dod4_no_takeover_rules.sh") > "$out" 2>&1 ;;
    pm)    (cd "$VAULT" && KIT_ROOT="$d" ACC_SKIP_GATEWAY=1 bounded 150 bash tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh) > "$out" 2>&1 ;;
    close) (cd "$VAULT" && KIT_ROOT="$d" ACC_SKIP_GATEWAY=1 bounded 150 bash tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh) > "$out" 2>&1 ;;
  esac
  RC=$?
}
target() { # <kind> <dir> <exec|tick>
  case "$1:$3" in
    orch:exec|nt:exec) echo "$2/.claude/commands/execute_task.md" ;;
    *:exec) echo "$2/project-template/.claude/commands/execute_task.md" ;;
    *:tick) echo "$2/project-template/.claude/commands/orchestrator_tick.md" ;;
  esac
}
N=0
EXPECT_ALL=""
# red <kind> <label> <expected line prefix> <exec|tick> <fixed string to cut> [replacement]
red() {
  local kind="$1" label="$2" expect="$3" which="$4" from="$5" to="${6-}" d out f
  N=$((N + 1)); d="$TMP/m$N"; out="$TMP/m$N.out"
  case "$kind" in orch|nt) mk_vault "$d" ;; *) mk_kit "$d" ;; esac
  f="$(target "$kind" "$d" "$which")"
  mutate "$f" "$f.new" "$from" "$to"
  if cmp -s "$f" "$f.new"; then fail "RED $label: mutation did not change the file"; return; fi
  mv "$f.new" "$f"
  run "$kind" "$d" "$out"
  if [ "$RC" -eq 142 ]; then fail "RED $label: timed out"; return; fi
  [ "$RC" -ne 0 ] && has_line_prefix "$out" "$expect" && pass "RED $label" || fail "RED $label: rc=$RC, expected line not found: $expect"
}
# red_line: the whole kit line containing <needle> is deleted
red_line() {
  local kind="$1" label="$2" expect="$3" which="$4" needle="$5" d out f
  N=$((N + 1)); d="$TMP/m$N"; out="$TMP/m$N.out"
  case "$kind" in orch|nt) mk_vault "$d" ;; *) mk_kit "$d" ;; esac
  f="$(target "$kind" "$d" "$which")"
  M_N="$needle" perl -ne 'print unless index($_, $ENV{M_N}) >= 0' "$f" > "$f.new"
  if cmp -s "$f" "$f.new"; then fail "RED $label: line deletion did not change the file"; return; fi
  mv "$f.new" "$f"
  run "$kind" "$d" "$out"
  if [ "$RC" -eq 142 ]; then fail "RED $label: timed out"; return; fi
  [ "$RC" -ne 0 ] && has_line_prefix "$out" "$expect" && pass "RED $label" || fail "RED $label: rc=$RC, expected line not found: $expect"
}

ROUTE="go to ${BT}§ Resolution ladder${BT} with input ${BT}builder_failure${BT}"
T5="--state close_gate --source orchestrator --run-id \"\$ORCH_RUN_ID\" --reason \"circuit breaker:"
S16CUT=' | deferred (<rung>)'

# firewall gateway (coordinator source firewall)
red fw "firewall gateway: routing phrase removed" 'FAIL: DoD3 Builder failure section phrases' exec "$ROUTE" 'go to the runbook'
red fw "firewall gateway: Step 16 deferred outcome removed" 'FAIL: DoD4 Step 16 missing: | queued close_gate | deferred (<rung>)>' exec "$S16CUT"
# orchestrator acceptance
red orch "orchestrator: routing sentence removed" 'FAIL: ladder routing line missing' exec "Lane chain: $ROUTE; the evidence is the item 3 report, flattened to one line." 'Lane chain: handled elsewhere.'
red_line orch "orchestrator: ladder table row deleted" 'FAIL: ladder table row missing' exec "| ${BT}builder_failure${BT} | § Builder failure |"
red_line orch "orchestrator: T5 queue line deleted" 'FAIL: T5 queue command missing' exec 'circuit breaker: $CB_FAIL'
red orch "orchestrator: T5 state changed" "FAIL: queue entry lacks 'state: close_gate'" exec "$T5" "--state spec_gate --source orchestrator --run-id \"\$ORCH_RUN_ID\" --reason \"circuit breaker:"
red orch "orchestrator: T5 source changed" "FAIL: queue entry lacks 'source: orchestrator'" exec "$T5" "--state close_gate --source pm_reviewer --run-id \"\$ORCH_RUN_ID\" --reason \"circuit breaker:"
red orch "orchestrator: T5 run id changed" "FAIL: queue entry lacks 'run_id: run-20261111T000000Z'" exec "$T5" "--state close_gate --source orchestrator --run-id \"run-20250101T000000Z\" --reason \"circuit breaker:"
red orch "orchestrator: T5 reason prefix dropped" "FAIL: queue entry lacks 'reason: circuit breaker: task_rollback E3: fixture'" exec '--reason "circuit breaker: $CB_FAIL"' '--reason "$CB_FAIL"'
red orch "orchestrator: T5 deferred route removed" 'FAIL: T5 deferred route missing' exec "the Step 16 outcome is ${BT}deferred (<rung>)${BT}" 'the outcome is reported'
red orch "orchestrator: Step 16 deferred outcome removed" 'FAIL: Step 16 lacks deferred (<rung>)' exec "$S16CUT"
# no-takeover acceptance: both halves of the new tail are needed
red nt "no-takeover: lane tail removed" 'FAIL: never-skipped rule missing' exec ' in lane chain; lane quick continues at Q5.' '.'
red nt "no-takeover: only the quick clause removed" 'FAIL: never-skipped rule missing' exec '; lane quick continues at Q5.' '.'
# PM revision loop
red pm "PM: source mapping sentence removed" 'FAIL: escalate source mapping (missing: ' exec "${BT}--source orchestrator${BT} applies to this degraded and not-persisted case." ''
red pm "PM: reviewer_flag input renamed" 'FAIL: escalate reviewer flag routes to the Resolution ladder (missing: ' exec "with input ${BT}reviewer_flag${BT}; the evidence is the findings flattened" "with input ${BT}reviewer_x${BT}; the evidence is the findings flattened"
red_line pm "PM: reviewer FLAG routing bullet deleted" 'FAIL: escalate reviewer flag routes to the Resolution ladder (missing: ' exec '- Reviewer FLAG with REV = 2 → '
# close wiring
red close "close: exec Step 16 deferred outcome removed" 'FAIL: exec Step 16 pin kept (missing [' exec "$S16CUT"
red close "close: tick Step 5 deferred outcome removed" 'FAIL: tick Step 5 outcome set (missing [' tick "$S16CUT"
red close "close: tick Step 5 outcome reordered" 'FAIL: tick Step 5 outcome set (missing [' tick 'closed | deferred (<rung>) | skipped>' 'deferred (<rung>) | closed | skipped>'

# clean controls: an unmutated scratch copy prints none of the FAIL lines above and runs green.
# The firewall gateway on a scratch kit (command text only, no install.sh or kit tests) can only differ
# from green on its two kit-environment checks (DoD6); every text pin must pass.
for kind in fw orch nt pm close; do
  d="$TMP/clean_$kind"; out="$TMP/clean_$kind.out"
  case "$kind" in orch|nt) mk_vault "$d" ;; *) mk_kit "$d" ;; esac
  run "$kind" "$d" "$out"
  if [ "$kind" = fw ]; then
    stray="$(grep '^FAIL' "$out" | grep -vE '^FAIL: (kit test_no_inline_mutations|check-opencode)' || true)"
    [ -z "$stray" ] && pass "clean fw copy: no text-pin FAIL (only scratch-kit environment checks differ)" || fail "clean fw copy prints text-pin FAIL: $(tr '\n' '|' <<< "$stray")"
  else
    eq "clean $kind copy exits 0" "$RC" 0
    grep -q '^FAIL' "$out" && fail "clean $kind copy prints FAIL: $(grep -m2 '^FAIL' "$out" | tr '\n' '|')" || pass "clean $kind copy prints no FAIL line"
  fi
done
done_
