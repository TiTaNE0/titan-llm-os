#!/usr/bin/env bash
# Gateway for Graduate_Autonomy_v2_1_Kernel: the kernel text states the Orchestrator v2.1 autonomy rules
# (spec gate decide mode, resolution ladder with keepers and caps, close gate and quick lane, responsibility
# matrix H1-H4, council peer rule, the section 7 steps), Tool_Registry registers the shipped atoms and equals
# the scripts' enums, Agent_Roles lists the allowed tools, and the retired wording is gone.
# Every check message starts with its hunk ID, so a rejected hunk's checks are removed with it.
# Read-only on the vault; the RED controls work on copies in a mktemp dir. No git, no suite loops.
# Optional env: KIT_DIR (kit checkout; same meaning as in tests/test_git_flow_followups.sh).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SA="$REPO_ROOT/03_Brain/System_Agents.md"
TR="$REPO_ROOT/03_Brain/Tool_Registry.md"
AR="$REPO_ROOT/03_Brain/Agent_Roles.md"
NAT="$REPO_ROOT/00_Templates/Needs_Attention_Template.md"
SCRIPTS="$REPO_ROOT/.scripts"
KIT_FP="${KIT_DIR:-$HOME/AI_Workflow/claude-agent-kit}/global/agents/failure-panel.md"
NOTE='/graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.'
F_NOTE='/graduate 2026-11-30 by [[Git flow F - fixes before publication of the epic branch model]]; approval delegated by operator.'
E_NOTE='by [[Git flow E - graduate the epic branch model into the kernel]]'
LADDER='log_decision decision_lookup loop_counter council_call dispatch_baseline task_rollback worktree_arbiter arbiter_score sweep_attention prune_task_branches'
LANE='task_lane quick_lane_guard'
ALL="$LADDER $LANE"
EXEC_GATED='log_decision task_rollback sweep_attention task_lane worktree_arbiter'
BT='`'
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
has() { grep -qF -- "$2" "$1" && pass "$3" || fail "$3"; }
lacks() { grep -qF -- "$2" "$1" && fail "$3" || pass "$3"; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# Section from a line starting with $2 up to the next heading of level <= $3 ('##' or '###').
section() {
  awk -v h="$2" -v lvl="$3" '
    index($0, h) == 1 { on = 1; print; next }
    on && lvl == "###" && /^##(#)? / { exit }
    on && lvl == "##" && /^## / { exit }
    on' "$1"
}

# hs <file> <label> <tag> <string>...: one has-check per string, tagged with its hunk ID.
hs() {
  local f="$1" label="$2" tag="$3" s
  shift 3
  for s in "$@"; do
    grep -qF -- "$s" "$f" && pass "$tag: $label has: ${s:0:60}" || fail "$tag: $label has: ${s:0:60}"
  done
}

# ls_ <file> <label> <tag> <string>...: one lacks-check per string.
ls_() {
  local f="$1" label="$2" tag="$3" s
  shift 3
  for s in "$@"; do
    grep -qF -- "$s" "$f" && fail "$tag: $label lacks: ${s:0:60}" || pass "$tag: $label lacks: ${s:0:60}"
  done
}

# Space-separated word list: commas and pipes become spaces, whitespace is collapsed.
words() { printf '%s' "$1" | tr ',|' '  ' | tr -s ' \t\n' ' ' | sed 's/^ //; s/ $//'; }

# Text between "`{ " and " }`" on the first line of $1 (file) that contains $2.
brace_list() { grep -F -- "$2" "$1" | head -1 | sed -n 's/.*`{ \(.*\) }`.*/\1/p'; }

entry_of() { section "$1" "### ${BT}$2${BT}" '###'; }

# ---- hunk anchors that must appear exactly once in the kernel ----------------
RULE_ANCHORS='PROCEED | SIMPLIFY | CUT | SPLIT | RESPEC | FORK | DEFER | HUMAN
**Blocker-resolution delegation (resolution ladder
`pm_decision` 2, `council` 2, `arbitration` 1
An exhausted cap defers the task and never stops the run.
**Transition (until [[Resolution_Ladder_Wiring]] lands):**
**Quick lane** ([[Quick_Lane_Routing]])
`quick_lane_close: true`
### 1.6 Responsibility Matrix
**H1 spend:**
**H2 irreversible external action:**
**H3 business pivot:**
**H4 owner hands or credentials:**
Human-Only wins.
MIT, Apache or BSD
A paid dependency is H1.
**Council peer (T3 of § 1.4).**
5.8. **Lane:**
**Housekeeping**'

# Prints each anchor whose line count in $1 is not exactly 1; empty when all are present once.
missing_rules() {
  local f="$1" a
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    [ "$(grep -cF -- "$a" "$f")" = 1 ] || printf '%s\n' "$a"
  done <<EOF
$RULE_ANCHORS
EOF
  return 0
}

SA_RETIRED='RETRY_BUILD(hints) | RESPEC | ESCALATE
Escalation: rubric fail OR PM flag
any FIX/BLOCK verdict or FAIL result
anything else escalates via `queue_attention`
`queue_attention(orphaned_lock)` for orphans
MAX_TASKS / budget / no-progress
`queue_attention(no_progress)` + stop
Max 3 iterations; on 4th failure
If `run_result == FAIL`
If `run_result == PASS`: continue.
close fail → `queue_attention` + skip
Planner, researcher, spec-writer and validator subagents
an **escalation path** to the human
`ESCALATE` or `RESPEC` → `panel_escalate`'

# retired_in <file> <newline-separated strings>: prints the strings found in the file.
retired_in() {
  local f="$1" s
  while IFS= read -r s; do
    [ -n "$s" ] && grep -qF -- "$s" "$f" && printf '%s\n' "$s"
  done <<EOF
$2
EOF
  return 0
}

# The hunked kernel text: 1.4, 1.5, 1.6 and the three macros that carry hunks.
hunked() {
  local f="$1" h
  for h in '### 1.4' '### 1.5' '### 1.6'; do section "$f" "$h" '###'; done
  for h in '### `/execute_task' '### `/orchestrator_tick' '### `/publish'; do section "$f" "$h" '###'; done
}

# Prints the registry problems found for $1 (kernel file) and $2 (registry file); empty when consistent.
unregistered() {
  local sa="$1" tr="$2" n e s blk N hk
  for n in $ALL; do
    [ "$(grep -cxF -- "### ${BT}$n${BT}" "$tr")" = 1 ] || printf 'no single heading for %s\n' "$n"
    e="$(entry_of "$tr" "$n")"
    printf '%s' "$e" | grep -qF -- "**Script:** ${BT}.vault_link/.scripts/$n.sh${BT}" || printf 'entry of %s lacks its Script line\n' "$n"
    [ -f "$SCRIPTS/$n.sh" ] || printf 'script %s.sh does not exist\n' "$n"
    grep -qF -- "${BT}$n${BT}" "$sa" || printf 'kernel does not mention %s\n' "$n"
    case " $EXEC_GATED " in
      *" $n "*)
        printf '%s' "$e" | grep -qF -- 'Persona Gate:** Executioner' || printf 'entry of %s lacks Persona Gate Executioner\n' "$n"
        grep -qF -- 'persona_check.sh' "$SCRIPTS/$n.sh" 2>/dev/null || printf 'script %s lacks persona_check.sh\n' "$n" ;;
      *)
        printf '%s' "$e" | grep -qF -- 'Persona Gate:** Executioner' && printf 'entry of %s names Executioner but is ungated\n' "$n"
        grep -qF -- 'persona_check.sh' "$SCRIPTS/$n.sh" 2>/dev/null && printf 'script %s is gated but its entry says it is not\n' "$n" ;;
    esac
  done
  blk="$(awk 'index($0, "## 🤖 Orchestrator") == 1 { on = 1; print; next } on && $0 == "---" { exit } on' "$AR")"
  for n in $LADDER; do
    printf '%s' "$blk" | grep -qF -- "${BT}$n${BT}" || printf 'Agent_Roles Orchestrator block lacks %s\n' "$n"
  done
  printf '%s' "$blk" | grep -qF -- 'resolution ladder' || printf 'Agent_Roles Orchestrator block lacks resolution ladder\n'
  printf '%s' "$blk" | grep -F -- 'Executioner session' | grep -qF -- "${BT}prune_task_branches${BT}" \
    || printf 'Agent_Roles Executioner-session clause lacks prune_task_branches\n'
  hk="$TMP/hunked.$$"; hunked "$sa" > "$hk"
  for s in "$SCRIPTS"/*.sh; do
    N="$(basename "$s" .sh)"
    case "$N" in lib_*) continue ;; esac
    if grep -qE -- "${BT}${N}([^A-Za-z0-9_]|\$)" "$hk"; then
      [ "$(grep -cxF -- "### ${BT}$N${BT}" "$tr")" -ge 1 ] || printf 'kernel names %s but Tool_Registry has no entry\n' "$N"
    fi
  done
  rm -f "$hk"
  return 0
}

# Prints the registry-versus-script enum mismatches of $1 (registry file); empty when equal.
registry_mismatches() {
  local tr="$1" a b qa st wt line
  qa="$(entry_of "$tr" queue_attention)"
  printf '%s' "$qa" > "$TMP/qa.$$"
  a="$(words "$(brace_list "$TMP/qa.$$" '`state` ∈')")"
  b="$(words "$(sed -n 's/^ALLOWED_STATES="\(.*\)"$/\1/p' "$SCRIPTS/queue_attention.sh" | head -1)")"
  [ "$a" = "$b" ] || printf 'queue_attention states differ: [%s] vs script [%s]\n' "$a" "$b"
  a="$(words "$(grep -F -- '`trigger` ∈' "$TMP/qa.$$" | head -1 | sed -n 's/.*`{ \(.*\) }`.*/\1/p')")"
  b="$(words "$(sed -n 's/^ALLOWED_TRIGGERS="\(.*\)"$/\1/p' "$SCRIPTS/queue_attention.sh" | head -1)")"
  [ "$a" = "$b" ] || printf 'queue_attention triggers differ: [%s] vs script [%s]\n' "$a" "$b"
  st="$(entry_of "$tr" set_task_status)"
  printf '%s' "$st" > "$TMP/st.$$"
  a="$(words "$(brace_list "$TMP/st.$$" '`<enum>` ∈')")"
  b="$(words "$(sed -n 's/^ALLOWED_STATUSES="\(.*\)"$/\1/p' "$SCRIPTS/set_task_status.sh" | head -1)")"
  [ "$a" = "$b" ] || printf 'set_task_status enum differs: [%s] vs script [%s]\n' "$a" "$b"
  wt="$(entry_of "$tr" write_task_section)"
  a="$(words "$(printf '%s' "$wt" | grep -F -- 'section: enum[' | head -1 | sed -n 's/.*section: enum\[\([^]]*\)\].*/\1/p')")"
  line="$(grep -E '^ *research_notes\|.*\) *;;' "$SCRIPTS/write_task_section.sh" | head -1)"
  b="$(words "$(printf '%s' "$line" | sed 's/^ *//; s/).*//')")"
  [ -n "$a" ] && [ "$a" = "$b" ] || printf 'write_task_section sections differ: [%s] vs script [%s]\n' "$a" "$b"
  line="$(grep -E '^ *test_verifier\|.*\) *;;' "$SCRIPTS/loop_counter.sh" | head -1 | sed 's/^ *//; s/).*//')"
  [ -n "$line" ] && entry_of "$tr" loop_counter | grep -qF -- "$line" || printf 'loop_counter entry lacks the script loop list [%s]\n' "$line"
  rm -f "$TMP/qa.$$" "$TMP/st.$$"
  return 0
}

NOTE_ANCHORS='A1@@**Spec-gate delegation (§ 8.2):**
A2@@pm-reviewer (decide mode only
B1@@These delegations apply **only to runs
B2@@**Blocker-resolution delegation
B3@@**Transition (until
C1@@**Orchestrator amendment (graduated 2026-07-07):**
C2@@**Quick lane** ([[Quick_Lane_Routing]])
E1@@**Council peer (T3 of § 1.4).**
F1@@5.8. **Lane:**
F2@@is advisory; the gateway judge alone decides
F3@@2. **Ownership / stale-lock
F4@@3. **STOP (§3):**
F5@@5. **Once-per-run guard**
F6@@6. **Spec gate (§1.4):**
F7@@7. **Failure panel
F8@@8. **REPORT**
P1@@3. **Route on its exit code:**'

# Prints "<hunk> lacks the note" for each anchor whose first line in $1 does not carry the note.
missing_notes() {
  local f="$1" row tag anchor line
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    tag="${row%%@@*}"; anchor="${row#*@@}"
    line="$(grep -F -m1 -- "$anchor" "$f")"
    [ -n "$line" ] && printf '%s' "$line" | grep -qF -- "$NOTE" || printf '%s lacks the note\n' "$tag"
  done <<EOF
$NOTE_ANCHORS
EOF
  return 0
}

# --- (1) T0: the legacy task gateway, literally ---------------------------------
if (cd "$REPO_ROOT" && grep -q 'human_only' 03_Brain/System_Agents.md && grep -q 'deferred' 03_Brain/System_Agents.md && grep -q 'council_call' 03_Brain/Tool_Registry.md); then
  pass "T0: legacy gateway greps pass"
else
  fail "T0: legacy gateway greps pass"
fi

# --- (2) rules present exactly once -----------------------------------------------
m="$(missing_rules "$SA")"
[ -z "$m" ] && pass "A1/B2/B3/C2/D1/E1/F1/F8: every rule anchor appears exactly once" || fail "A1/B2/B3/C2/D1/E1/F1/F8: anchors not exactly once: $m"

# --- (3) section content ------------------------------------------------------------
S14="$TMP/s14"; section "$SA" '### 1.4' '###' > "$S14"
S15="$TMP/s15"; section "$SA" '### 1.5' '###' > "$S15"
S16="$TMP/s16"; section "$SA" '### 1.6' '###' > "$S16"
OT="$TMP/ot"; section "$SA" '### `/orchestrator_tick' '###' > "$OT"
EX="$TMP/ex"; section "$SA" '### `/execute_task' '###' > "$EX"
PB="$TMP/pb"; section "$SA" '### `/publish' '###' > "$PB"
for f in "$S14" "$S15" "$S16" "$OT" "$EX" "$PB"; do
  [ -s "$f" ] && pass "T1: section $(basename "$f") found" || fail "T1: section $(basename "$f") found"
done

hs "$S14" "1.4" B2 'Human-Only check' 'T1 decision lookup' 'T2 PM Decider' 'T3 council' 'T4 worktree arbiter' 'T5 circuit breaker' \
  '`human_only`' '`deferred`' 'once wired (Transition below)' \
  '`spec_gate`, `close_gate`, `no_progress`, `orphaned_lock`, `panel_escalate`, `retries_exhausted`' \
  '`worktree_arbiter`' '`arbiter_score`'
hs "$S14" "1.4" A1 'fresh instance, never the one that reviewed the spec' 'write_task_section --section pm_decision' \
  'never edits the gateway command, tests or `03_Brain/`'
hs "$S14" "1.4" C2 '`quick_lane_guard`' '`task_lane`' 'a failing recorded gateway run' \
  'Interactive, human-driven macros are unchanged' '**Outside Orchestrator runs, § 1.3 stands unchanged.**' '§ 1.3 Git flow rule 4'

hs "$S15" "1.5" E1 '`council.peer`' 'PEER_UNAVAILABLE' '`claude -p` stays forbidden' 'not proven read-only' 'exit 9' \
  'TITAN_COUNCIL_DEPTH' '3200 characters' 'agy print mode' 'a second concurrent council' \
  'the swarm-route rule for gate roles above is unchanged' \
  'spec-writer, planner, pm-reviewer, validator, failure-panel, test-verifier' 'operator-configured one-shot swarm route'
ls_ "$S15" "1.5" E1 'The only peer path'

hs "$S16" "1.6" D1 'Applies only to Orchestrator runs' 'interactive runs keep every human gate'

hs "$OT" "/orchestrator_tick" F3 '`stale_lock_scan --host-project' 'no `orphaned_lock` entries for scope projects other than the host project'
hs "$OT" "/orchestrator_tick" F5 '`dispatch_baseline`' "Step 5.7 switch to the task's integration branch"
hs "$OT" "/orchestrator_tick" F7 'RETRY_BUILD(hints) | RESPEC(direction) | PM(question) | ARBITRATE(option A; option B) | DEFER(reason)' '`council_call`'
hs "$OT" "/orchestrator_tick" F8 '`prune_task_branches`' '`sweep_attention`' '[[Attention_Queue_Shared_Lock]]'
hs "$OT" "/orchestrator_tick" F4 'it never stops the run'
hs "$OT" "/orchestrator_tick" F6 '6. **Spec gate' '7. **Failure panel' '8. **REPORT**' 'up to 3 reviewer rounds' \
  '`drift_check`, § 1.3 Git flow rule 6' 'The tick never publishes' 'Every resume rebuilds from Step 1.'

hs "$EX" "/execute_task" F2 '`TL=PASS`' 'is advisory; the gateway judge alone decides' '`--max 2`'
hs "$EX" "/execute_task" A2 'pm-reviewer (decide mode only' 'persist their own task section by calling `write_task_section`'
hs "$EX" "/execute_task" F1 '5.7. **Integration branch:**' '`task_lane`'

hs "$PB" "/publish" P1 'any other verdict (`RESPEC`, `PM`, `ARBITRATE` or `DEFER`) → `panel_escalate`' 'Never run by `/orchestrator_tick`'

grep -F '**Orchestrator amendment (graduated 2026-07-07):**' "$SA" | grep -qF 'resolution ladder' \
  && pass "C1: the Orchestrator amendment line names the resolution ladder" || fail "C1: the Orchestrator amendment line names the resolution ladder"

hs "$NAT" "Needs_Attention_Template" N1 '[[Resolution_Ladder_Wiring]]' '§ 1.4 Transition' \
  '`spec_gate | close_gate | retries_exhausted | no_progress | orphaned_lock | panel_escalate | retro_promote | drift_conflict | publish_gate | human_only`'

# --- (4) failure-panel verdict set ----------------------------------------------------
STEP7="$(grep -F '7. **Failure panel' "$OT" | head -1)"
for t in RETRY_BUILD RESPEC 'PM(' ARBITRATE DEFER; do
  printf '%s' "$STEP7" | grep -qF -- "$t" && pass "F7: tick step 7 names $t" || fail "F7: tick step 7 names $t"
done
if [ -f "$KIT_FP" ]; then
  KL="$(grep -F -- '- Line 1:' "$KIT_FP" | head -1)"
  for t in RETRY_BUILD RESPEC 'PM(' ARBITRATE DEFER; do
    printf '%s' "$KL" | grep -qF -- "$t" && pass "F7: kit failure-panel Line 1 names $t" || fail "F7: kit failure-panel Line 1 names $t"
  done
else
  echo "NOTE: kit failure-panel not found; verdict cross-check skipped"
fi

# --- (5) retired wording -----------------------------------------------------------------
r="$(retired_in "$SA" "$SA_RETIRED")"; [ -z "$r" ] && pass "F: System_Agents has no retired wording" || fail "F: System_Agents still has: $r"
r="$(retired_in "$TR" '{ todo, in_progress, done, blocked, delegated }
enum[research_notes, spec, validator_report, verification_output]
Subagents (planner, researcher, spec-writer, validator) persist')"
[ -z "$r" ] && pass "G: Tool_Registry has no retired wording" || fail "G: Tool_Registry still has: $r"
ls_ "$AR" "Agent_Roles" H1 'escalate ambiguity to the async queue'
ls_ "$NAT" "Needs_Attention_Template" N1 'Until [[Graduate_Autonomy_v2_1_Kernel]] lands'

# --- (6) Tool_Registry cross-references ------------------------------------------------------
u="$(unregistered "$SA" "$TR")"
[ -z "$u" ] && pass "G7/H2: every atom is registered, scripted, gated as shipped and listed" || fail "G7/H2: registry problems: $u"

# --- (7) the registry equals the scripts' enums ------------------------------------------------
u="$(registry_mismatches "$TR")"
[ -z "$u" ] && pass "G1/G2/G4/G7: registry enums equal the scripts" || fail "G1/G2/G4/G7: enum mismatches: $u"
R1="$(grep -F '1. **No tool calls another tool' "$TR")"
for w in '`sweep_attention` may call `resolve_attention`' '`worktree_arbiter` may call `loop_counter` and `arbiter_score`' \
         '`arbiter_score` may call `run_gateway`' '`drift_check` may call `queue_attention`' \
         '`publish` may call `queue_attention`, `panel_guard` and `run_gateway`' 'with two carve-outs.' "$F_NOTE" "$NOTE"; do
  printf '%s' "$R1" | grep -qF -- "$w" && pass "G8: Rule 1 has: ${w:0:60}" || fail "G8: Rule 1 has: ${w:0:60}"
done
[ "$(grep -cxF -- '## Resolution Ladder Atoms (Orchestrator v2.1)' "$TR")" = 1 ] \
  && pass "G7: the Resolution Ladder Atoms section appears once" || fail "G7: the Resolution Ladder Atoms section appears once"
entry_of "$TR" council_call | grep -qF -- 'round 1 only, and only when an id is present' \
  && pass "G7: council_call entry states when the conversation id is printed" || fail "G7: council_call entry states when the conversation id is printed"

# --- (8) amendment notes -----------------------------------------------------------------------
u="$(missing_notes "$SA")"; [ -z "$u" ] && pass "DoD2: every System_Agents hunk carries the note" || fail "DoD2: $u"
grep -qF -- "$NOTE" "$S16" && pass "D1: 1.6 carries the note" || fail "D1: 1.6 carries the note"
for pair in "$SA:18" "$TR:22" "$AR:2" "$NAT:1"; do
  f="${pair%:*}"; want="${pair##*:}"; n="$(grep -cF -- "$NOTE" "$f")"
  [ "$n" -ge "$want" ] && pass "DoD2: $(basename "$f") carries the note ($n)" || fail "DoD2: $(basename "$f") notes $n (want >= $want)"
done
for n in write_task_section set_task_status update_kanban queue_attention fetch_next_task stale_lock_scan $ALL; do
  entry_of "$TR" "$n" | grep -qF -- "$NOTE" && pass "G: $n entry carries the note" || fail "G: $n entry carries the note"
done
for f in "$SA" "$TR"; do
  n="$(grep -cF -- "$E_NOTE" "$f")"
  [ "$n" -ge 12 ] && pass "keep: $(basename "$f") keeps the Git flow E notes ($n)" || fail "keep: $(basename "$f") Git flow E notes: $n (want >= 12)"
done

# --- (9) scope ---------------------------------------------------------------------------------------
n="$(grep -c '^### .[/]' "$SA")"
[ "$n" = 21 ] && pass "scope: 21 macro headings, no macro added" || fail "scope: macro headings $n (want 21)"

# --- (10) RED controls ---------------------------------------------------------------------------------
RED="$TMP/red"; mkdir -p "$RED"
cp "$SA" "$RED/sa1"; printf '%s\n' 'RETRY_BUILD(hints) | RESPEC | ESCALATE' >> "$RED/sa1"
[ -n "$(retired_in "$RED/sa1" "$SA_RETIRED")" ] && pass "RED1: retired wording is detected" || fail "RED1: retired wording is detected"
grep -vF -- '**H3 business pivot:**' "$SA" > "$RED/sa2"
[ -n "$(missing_rules "$RED/sa2")" ] && pass "RED2: a missing H3 line is detected" || fail "RED2: a missing H3 line is detected"
grep -vxF -- "### ${BT}council_call${BT}" "$TR" > "$RED/tr3"
[ -n "$(unregistered "$SA" "$RED/tr3")" ] && pass "RED3: a missing council_call entry is detected" || fail "RED3: a missing council_call entry is detected"
sed '/`state` ∈/ s/, human_only }/ }/' "$TR" > "$RED/tr4"
[ -n "$(registry_mismatches "$RED/tr4")" ] && pass "RED4: a state list without human_only is detected" || fail "RED4: a state list without human_only is detected"
awk 'index($0, "### 1.4") == 1 { print; print "Gate keeper `task_metrics_line`"; next } { print }' "$SA" > "$RED/sa5"
[ -n "$(unregistered "$RED/sa5" "$TR")" ] && pass "RED5: an unregistered atom named in the kernel is detected" || fail "RED5: an unregistered atom named in the kernel is detected"
awk -v note="$NOTE" 'index($0, "**Blocker-resolution delegation") { i = index($0, note); if (i) $0 = substr($0, 1, i - 1) } { print }' "$SA" > "$RED/sa6"
[ -n "$(missing_notes "$RED/sa6")" ] && pass "RED6: a B2 line without the note is detected" || fail "RED6: a B2 line without the note is detected"
grep -vF -- '**Transition (until [[Resolution_Ladder_Wiring]] lands):**' "$SA" > "$RED/sa7"
[ -n "$(missing_rules "$RED/sa7")" ] && pass "RED7: a missing Transition line is detected" || fail "RED7: a missing Transition line is detected"

# --- (11) exit ---------------------------------------------------------------------------------------------
if [ "$FAILS" -eq 0 ]; then echo "ALL GREEN"; exit 0; fi
echo "$FAILS check(s) failed"; exit 1
