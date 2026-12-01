#!/usr/bin/env bash
# test_repin_ladder_wiring.sh - gateway for Repin_Vault_Tests_After_Ladder_Wiring.
# Runs the repinned suites in skip mode, regression-tests the SIGPIPE-safe chain-consolidation helpers
# on a text over 64 KiB, proves every repinned pin can fail (RED control on a mutant copy of the kit
# command text) and checks the live Needs_Attention.md is byte-identical. Nothing nests a full gateway.
# RLW_SKIP_SUITES=1 skips only section 2 (the nested repinned-suite runs); everything else always runs.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR ACC_SKIP_GATEWAY

VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
KIT="${KIT_ROOT:-$HOME/AI_Workflow/claude-agent-kit}"
TMP="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$TMP"' EXIT
ACC="$VAULT/tests/acceptance"
FW_DIR="Execute_Task_Coordinator_Source_Firewall"
FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
# bounded <secs> <cmd...> : macOS has no timeout; exit 142 means the alarm fired
bounded() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
# has_prefix <file> <fixed string> : some line of the file starts with the string
has_prefix() { awk -v p="$2" 'index($0, p) == 1 { found = 1 } END { exit !found }' "$1"; }
queue_sum() { if [ -f "$VAULT/Needs_Attention.md" ]; then cksum < "$VAULT/Needs_Attention.md"; else echo no-queue; fi; }

[ -f "$KIT/project-template/.claude/commands/execute_task.md" ] || { echo "FAIL: kit runbooks not found under $KIT"; exit 1; }

# --- 1. queue snapshot ---
Q_BEFORE="$(queue_sum)"

# --- 2. repinned suites ---
# suite_green <label> <out-name> <cmd...> : exit 0 and no line starting FAIL
suite_green() {
  local label="$1" out="$TMP/$2.out" rc; shift 2
  (cd "$VAULT" && ACC_SKIP_GATEWAY=1 bounded 150 "$@") > "$out" 2>&1; rc=$?
  if [ "$rc" -eq 142 ]; then fail "$label timed out"
  elif [ "$rc" -ne 0 ]; then fail "$label exited $rc"
  elif grep -q '^FAIL' "$out"; then fail "$label has FAIL lines"
  else pass "$label green"; fi
}
if [ "${RLW_SKIP_SUITES:-}" = 1 ]; then
  echo "suites skipped: RLW_SKIP_SUITES=1"
else
  suite_green "firewall gateway (ECF_SKIP_SUITES=1)" fw env ECF_SKIP_SUITES=1 bash tests/test_execute_task_coordinator_firewall.sh
  suite_green "firewall DoD3 builder failure (orchestrator)" s_orch bash "tests/acceptance/$FW_DIR/test_dod3_builder_failure_orchestrator.sh"
  suite_green "firewall DoD3/DoD4 no-takeover rules" s_nt bash "tests/acceptance/$FW_DIR/test_dod3_dod4_no_takeover_rules.sh"
  suite_green "firewall DoD3 builder failure (interactive)" s_int bash "tests/acceptance/$FW_DIR/test_dod3_builder_failure_interactive.sh"
  suite_green "PM Step 8 revision loop" s_pm bash tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh
  suite_green "close_task integrate runbook wiring" s_close bash tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh
  # exit 1 is by design in skip mode: it prints the not-a-gateway-pass banner
  (cd "$VAULT" && ACC_SKIP_GATEWAY=1 CHAIN_SKIP_SUITES=1 bounded 150 bash tests/test_chain_consolidation.sh) > "$TMP/chain.out" 2>&1; rc=$?
  if [ "$rc" -eq 142 ]; then fail "chain consolidation (CHAIN_SKIP_SUITES=1) timed out"
  elif grep -q '^FAIL:' "$TMP/chain.out"; then fail "chain consolidation (CHAIN_SKIP_SUITES=1) has FAIL lines"
  elif ! grep -qx 'suites skipped: not a gateway pass' "$TMP/chain.out"; then fail "chain consolidation (CHAIN_SKIP_SUITES=1) lacks the skip banner"
  else pass "chain consolidation (CHAIN_SKIP_SUITES=1) green"; fi
fi

# --- 3. helper regression (DoD 3) ---
CHAIN="$VAULT/tests/test_chain_consolidation.sh"
NEEDLE='EARLY_NEEDLE_LINE'
BIG="$(printf '%s\n' "$NEEDLE"; head -c 300000 /dev/zero | tr '\0' x | fold -w 100)"
[ "${#BIG}" -ge 262144 ] && pass "regression text is at least 256 KiB (${#BIG})" || fail "regression text too small (${#BIG})"
HELPERS="$(for h in want deny want_re deny_w; do awk -v h="$h" '$0 ~ "^" h "\\(\\) \\{" { f = 1 } f { print } f && /^}/ { f = 0 }' "$CHAIN"; done)"
[ "$(printf '%s\n' "$HELPERS" | grep -cE '^(want|deny|want_re|deny_w)\(\) \{')" -eq 4 ] && pass "four helper definitions extracted" || fail "helper extraction did not find all four"
# helper_result <helper> <label> <text> <pattern> : PASS or FAIL as the real helper reported it
helper_result() { ( set -o pipefail; pass() { echo PASS; }; fail() { echo FAIL; }; eval "$HELPERS"; "$@" ); }
eq "want finds an offset-0 match in a 256 KiB text" "$(helper_result want t "$BIG" "$NEEDLE")" PASS
eq "deny reports an offset-0 match in a 256 KiB text" "$(helper_result deny t "$BIG" "$NEEDLE")" FAIL
eq "want_re finds an offset-0 match in a 256 KiB text" "$(helper_result want_re t "$BIG" '^EARLY_NEEDLE')" PASS
eq "deny_w reports an offset-0 match in a 256 KiB text" "$(helper_result deny_w t "$BIG" "$NEEDLE")" FAIL
eq "want reports an absent string in a 256 KiB text" "$(helper_result want t "$BIG" ABSENT_STRING_NOT_THERE)" FAIL
old_want() { ( set -o pipefail; pass() { echo PASS; }; fail() { echo FAIL; }; if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "$1"; else fail "$1"; fi ); }
eq "RED: pre-fix printf-pipe want misses the same text (SIGPIPE under pipefail)" "$(old_want t "$BIG" "$NEEDLE")" FAIL
eq "chain consolidation has no printf-pipe grep -q helper left" "$(grep -c '"$2" | grep -q' "$CHAIN")" 0

# --- 4. RED controls (DoD 4) ---
CMDS="$KIT/project-template/.claude/commands"
mk_kit() { # <dir>
  mkdir -p "$1/project-template/.claude/commands" "$1/global/agents" "$1/docs/cld"
  cp "$CMDS/execute_task.md" "$CMDS/close_task.md" "$CMDS/orchestrator_tick.md" "$1/project-template/.claude/commands/"
  cp "$KIT/global/agents/pm-reviewer.md" "$1/global/agents/"; cp "$KIT/docs/cld/pm-reviewer.md" "$1/docs/cld/"
}
mk_vault() { # <dir> ; scratch vault for the firewall acceptance tests, real .scripts copy
  local d="$1" t="$VAULT/tests/acceptance/$FW_DIR"
  mkdir -p "$d/tests/acceptance/$FW_DIR" "$d/.claude/commands" "$d/00_Templates"
  cp "$t/_lib.sh" "$t/test_dod3_builder_failure_orchestrator.sh" "$t/test_dod3_dod4_no_takeover_rules.sh" "$d/tests/acceptance/$FW_DIR/"
  cp "$CMDS/execute_task.md" "$CMDS/close_task.md" "$d/.claude/commands/"
  cp -R "$VAULT/.scripts" "$d/.scripts"
  cp "$VAULT/00_Templates/Needs_Attention_Template.md" "$VAULT/00_Templates/Task_Template.md" "$d/00_Templates/"
}
# run_kind <kind> <scratch dir> <out file> ; sets RC
run_kind() {
  local kind="$1" d="$2" out="$3" t="$d/tests/acceptance/$FW_DIR"
  case "$kind" in
    fw) (cd "$VAULT" && KIT_ROOT="$d" ECF_SKIP_SUITES=1 ACC_SKIP_GATEWAY=1 bounded 150 bash tests/test_execute_task_coordinator_firewall.sh) > "$out" 2>&1 ;;
    orch) (cd "$VAULT" && ACC_SKIP_GATEWAY=1 bounded 150 bash "$t/test_dod3_builder_failure_orchestrator.sh") > "$out" 2>&1 ;;
    nt) (cd "$VAULT" && ACC_SKIP_GATEWAY=1 bounded 150 bash "$t/test_dod3_dod4_no_takeover_rules.sh") > "$out" 2>&1 ;;
    pm) (cd "$VAULT" && KIT_ROOT="$d" ACC_SKIP_GATEWAY=1 bounded 150 bash tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh) > "$out" 2>&1 ;;
    close) (cd "$VAULT" && KIT_ROOT="$d" ACC_SKIP_GATEWAY=1 bounded 150 bash tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh) > "$out" 2>&1 ;;
  esac
  RC=$?
}
scratch_for() { case "$1" in orch|nt) mk_vault "$2" ;; *) mk_kit "$2" ;; esac; }
target_file() { # <kind> <dir> <exec|tick>
  case "$1:$3" in
    orch:exec|nt:exec) echo "$2/.claude/commands/execute_task.md" ;;
    *:exec) echo "$2/project-template/.claude/commands/execute_task.md" ;;
    *:tick) echo "$2/project-template/.claude/commands/orchestrator_tick.md" ;;
  esac
}
N=0
# red <kind> <label> <expected line prefix> <sed expr> [exec|tick]
red() {
  local kind="$1" label="$2" expect="$3" expr="$4" which="${5:-exec}" d f out
  N=$((N + 1)); d="$TMP/m$N"; out="$TMP/m$N.out"
  scratch_for "$kind" "$d"; f="$(target_file "$kind" "$d" "$which")"
  sed "$expr" "$f" > "$f.new"
  if cmp -s "$f" "$f.new"; then fail "RED $label: mutation did not change the file"; return; fi
  mv "$f.new" "$f"
  printf '%s\n' "$expect" >> "$TMP/expect.$kind"
  run_kind "$kind" "$d" "$out"
  if [ "$RC" -eq 142 ]; then fail "RED $label: timed out"
  elif has_prefix "$out" "$expect"; then pass "RED $label"
  else fail "RED $label: expected line not found: $expect"; fi
}
# clean_control <kind> : the unmutated scratch copy must not print any expected line of that kind
clean_control() {
  local kind="$1" d="$TMP/clean_$1" out="$TMP/clean_$1.out" e bad=0
  scratch_for "$kind" "$d"; run_kind "$kind" "$d" "$out"
  [ "$RC" -eq 142 ] && { fail "clean $kind: timed out"; return; }
  case "$kind" in orch|nt) [ "$RC" -eq 0 ] && pass "clean $kind exits 0" || fail "clean $kind exited $RC" ;; esac
  while IFS= read -r e; do
    has_prefix "$out" "$e" && { fail "clean $kind prints the RED line: $e"; bad=1; }
  done < "$TMP/expect.$kind"
  [ "$bad" -eq 0 ] && pass "clean $kind prints none of its RED lines"
}

S16='s/ | deferred (<rung>)>/>/'
R_ROUTE='s/with input `builder_failure`/with input `builder_fail`/'
red fw "firewall DoD3 routing phrase" 'FAIL: DoD3 Builder failure section phrases' "$R_ROUTE"
grep -qF '  missing: go to `§ Resolution ladder` with input `builder_failure`' "$TMP/m$N.out" && pass "RED firewall DoD3 routing phrase names the missing string" || fail "RED firewall DoD3 routing phrase: missing line not printed"
red fw "firewall DoD4 Step 16" 'FAIL: DoD4 Step 16 missing: | queued close_gate | deferred (<rung>)>' "$S16"
red orch "orchestrator routing line" 'FAIL: ladder routing line missing' "$R_ROUTE"
red orch "ladder table row" 'FAIL: ladder table row missing' '/^| `builder_failure` |/d'
red orch "T5 queue command" 'FAIL: T5 queue command missing' '/--reason "circuit breaker: /d'
red orch "queue entry state" "FAIL: queue entry lacks 'state: close_gate'" '/--reason "circuit breaker: /s/--state close_gate/--state spec_gate/'
red orch "queue entry source" "FAIL: queue entry lacks 'source: orchestrator'" '/--reason "circuit breaker: /s/--source orchestrator/--source pm_reviewer/'
red orch "queue entry reason" "FAIL: queue entry lacks 'reason: circuit breaker: task_rollback E3: fixture'" 's/--reason "circuit breaker: /--reason "breaker: /'
red orch "T5 deferred route" 'FAIL: T5 deferred route missing' 's/the Step 16 outcome is `deferred (<rung>)`/the Step 16 outcome is `deferred`/'
red orch "Step 16 list" 'FAIL: Step 16 lacks deferred (<rung>)' "$S16"
red nt "Steps 11-13 never skipped" 'FAIL: never-skipped rule missing' 's/ in lane chain; lane quick continues at Q5\././'
red pm "escalate source mapping" 'FAIL: escalate source mapping (missing: ' 's/`--source orchestrator` applies to this degraded and not-persisted case\.//'
red pm "escalate reviewer flag route" 'FAIL: escalate reviewer flag routes to the Resolution ladder (missing: ' '/^- Reviewer FLAG with REV = 2 → /d'
red close "exec Step 16 pin" 'FAIL: exec Step 16 pin kept (missing [' "$S16"
red close "tick Step 5 outcome set" 'FAIL: tick Step 5 outcome set (missing [' 's/ | deferred (<rung>) | skipped>/ | skipped>/' tick
for k in fw orch nt pm close; do clean_control "$k"; done

# --- 5. queue check (DoD 6) ---
[ "$(queue_sum)" = "$Q_BEFORE" ] && pass "live Needs_Attention.md unchanged" || fail "live Needs_Attention.md changed"

# --- 6. result ---
if [ "$FAILS" -eq 0 ]; then echo "ALL GREEN"; exit 0; fi
echo "$FAILS check(s) failed"; exit 1
