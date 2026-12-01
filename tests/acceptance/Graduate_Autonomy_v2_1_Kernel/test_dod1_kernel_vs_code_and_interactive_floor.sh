#!/usr/bin/env bash
# Acceptance for Graduate_Autonomy_v2_1_Kernel, checks the gateway (tests/test_autonomy_v21_kernel_text.sh) does not make:
#  - each registered atom entry carries every flag and exit code its script header documents;
#  - the kernel's caps and verdict sets equal the shipped code and the kit agents;
#  - the ladder routing in section 1.4 is closed (every rung names its successor);
#  - no hunk loosens interactive behaviour (human gates, E5 halt, Orchestrator-only scoping stay);
#  - every Orchestrator-only rule is scoped to Orchestrator runs.
# Read-only; no git, no gateway run.
set -uo pipefail
export LC_ALL=C ACC_SKIP_GATEWAY=1
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
SA="$VAULT/03_Brain/System_Agents.md"; TR="$VAULT/03_Brain/Tool_Registry.md"; AR="$VAULT/03_Brain/Agent_Roles.md"
SC="$VAULT/.scripts"
KIT="${KIT_DIR:-$HOME/AI_Workflow/claude-agent-kit}"
BT='`'
FAILED=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; FAILED=1; }
sect() { awk -v h="$2" 'index($0,h)==1{on=1;print;next} on&&/^##(#)? /{exit} on' "$1"; }
entry() { sect "$TR" "### ${BT}$1${BT}"; }
in_() { printf '%s' "$2" | grep -qF -- "$3" && ok "$1" || bad "$1 (missing: $3)"; }
out_() { printf '%s' "$2" | grep -qF -- "$3" && bad "$1 (unexpected: $3)" || ok "$1"; }

# Header comment block of a script (leading '#' lines after the shebang, up to the first non-comment).
header() { awk 'NR>1 && /^#/ {print; next} NR>1 {exit}' "$SC/$1.sh"; }

# (1) every long flag in the script's Usage/Invocation lines is named in the registry entry.
for n in log_decision decision_lookup loop_counter council_call dispatch_baseline task_rollback sweep_attention \
         prune_task_branches task_lane quick_lane_guard worktree_arbiter arbiter_score; do
  e="$(entry "$n")"
  [ -n "$e" ] || { bad "$n: registry entry found"; continue; }
  flags="$(sed -n 's/^## .*//;p' /dev/null; grep -ohE -e '(^|[ \[(<|])--[a-z][a-z-]+' "$SC/$n.sh" | sed 's/^[^-]*//' | sort -u)"
  # restrict to flags the script actually parses: a case arm like `--flag)` or `--flag|`.
  parsed="$(grep -ohE -e '^[[:space:]]*(--[a-z][a-z-]+)(\|[^)]*)?\)' "$SC/$n.sh" | grep -oE -e '--[a-z][a-z-]+' | sort -u)"
  [ -n "$parsed" ] || parsed="$flags"
  miss=""
  for f in $parsed; do
    case "$f" in --help|--dry-run) [ "$n" = prune_task_branches ] || continue ;; esac
    printf '%s' "$e" | grep -qF -- "$f" || miss="$miss $f"
  done
  [ -z "$miss" ] && ok "$n: entry names every flag the script parses" || bad "$n: entry lacks flags:$miss"
done

# (2) every exit code in the script header's exit-code list is stated in the entry's error line.
for n in task_lane quick_lane_guard loop_counter council_call worktree_arbiter arbiter_score dispatch_baseline task_rollback sweep_attention log_decision; do
  e="$(entry "$n")"
  codes="$(header "$n" | awk '/Exit codes/{on=1;next} on' | sed -n 's/^#[[:space:]]*\([0-9][0-9]*\)\([[:space:]][[:space:]]*\).*/\1/p' | sort -un)"
  [ -n "$codes" ] || { bad "$n: parsed exit codes from header"; continue; }
  errl="$(printf '%s\n' "$e" | grep -E '^- \*\*Errors|^- \*\*Outputs' )"
  miss=""
  for c in $codes; do
    [ "$c" = 0 ] && continue
    printf '%s' "$errl" | grep -qE -- "(exit |exits |E[0-9] \(exit |[^0-9])$c([^0-9]|$)" || miss="$miss $c"
  done
  [ -z "$miss" ] && ok "$n: entry states every header exit code ($(echo $codes))" || bad "$n: entry omits exit codes:$miss"
done

# (3) caps in kernel equal the caps documented in loop_counter.sh; loop names equal the enum.
hl="$(header loop_counter)"
for pair in 'pm_decision:2' 'council:2' 'arbitration:1' 'test_verifier:2'; do
  l="${pair%%:*}"; m="${pair##*:}"
  printf '%s' "$hl" | grep -E "^#[[:space:]]+$l[[:space:]]" | grep -qE -- "--max $m" && ok "loop_counter.sh documents $l --max $m" || bad "loop_counter.sh documents $l --max $m"
done
b2="$(grep -F '**Blocker-resolution delegation' "$SA")"
in_ "kernel caps = loop_counter caps" "$b2" '`pm_decision` 2, `council` 2, `arbitration` 1'
in_ "kernel: council at most two rounds" "$b2" 'at most two rounds'
in_ "kernel: arbiter at most once per task" "$b2" 'at most once per task'
in_ "registry: loop_counter lists every loop" "$(entry loop_counter)" 'test_verifier|pm_decision|council|arbitration'

# (4) kernel verdict sets equal the kit agents (skip, with a note, when the kit is absent).
a1="$(grep -F '**Spec-gate delegation' "$SA")"
if [ -f "$KIT/global/agents/pm-reviewer.md" ]; then
  kv="$(grep -F -- '- Line 1 is the verdict token:' "$KIT/global/agents/pm-reviewer.md" | head -1)"
  for v in PROCEED SIMPLIFY CUT SPLIT RESPEC FORK DEFER 'HUMAN(H1'; do
    in_ "kit pm-reviewer verdict $v" "$kv" "$v"
  done
  in_ "kernel verdict set is the same eight verdicts" "$a1" 'PROCEED | SIMPLIFY | CUT | SPLIT | RESPEC | FORK | DEFER | HUMAN(H1-H4)'
  grep -qF 'pm_decision' "$KIT/global/hooks/bash_write_task_section_only.sh" && ok "kit hook maps pm-reviewer to pm_decision" || bad "kit hook maps pm-reviewer to pm_decision"
else
  echo "NOTE: kit pm-reviewer not found; kit cross-check skipped"
fi

# (5) the ladder is closed: each rung names where it goes next, in order.
in_ "ladder: rung 0 to T5" "$b2" 'the task goes to T5'
in_ "ladder: T1 no match to T2" "$b2" 'no match goes to T2'
in_ "ladder: T2 FORK to T3, DEFER to T5, HUMAN to rung 0" "$b2" 'FORK goes to T3, DEFER to T5, HUMAN to rung 0'
in_ "ladder: T3 ARBITRATE to T4" "$b2" 'a round-2 reject (ARBITRATE) goes to T4'
in_ "ladder: T4 no green option to T5" "$b2" 'no green option goes to T5'
in_ "ladder: T5 rollback, deferred, Deferred column" "$b2" '`task_rollback` saves the task'"'"'s diff'
in_ "ladder: T5 status move" "$b2" '`set_task_status` moves the task from `in_progress` to `deferred`'
in_ "ladder: T5 kanban move" "$b2" '`update_kanban` moves its card to a `Deferred` column'
in_ "ladder: deferred only leaves by a human board move" "$b2" 'goes back to `todo` only by a human board move'
in_ "ladder: a cap never stops the run" "$b2" 'never stops the run'
in_ "ladder: no blind retry" "$b2" 'never blind-retried'
# rung 0 trigger is the shipped queue_attention flag
in_ "ladder: rung 0 uses queue_attention --trigger" "$b2" 'queue_attention --state human_only --trigger <H1-H4>'

# (6) Human-Only matrix and dependency rule: four triggers, paid is H1, restriction beats default.
s16="$(sect "$SA" '### 1.6')"
for t in H1 H2 H3 H4; do in_ "1.6 defines $t" "$s16" "**$t "; done
in_ "1.6 H1 covers paid dependencies" "$s16" 'paid dependencies'
in_ "1.6 H2 covers pushing or merging the default branch" "$s16" 'pushing or merging the default branch'
in_ "1.6 project restriction wins over the free-license default" "$s16" 'wins over that default'
in_ "1.6 other licenses are DEFER or HUMAN" "$s16" 'DEFER or HUMAN'
in_ "1.6 Human-Only wins over the autonomous zone" "$s16" 'Human-Only wins'
in_ "1.6 is Orchestrator-only" "$s16" 'Applies only to Orchestrator runs'
# the triggers named in the kernel equal the script's enum
tg="$(sed -n 's/^ALLOWED_TRIGGERS="\(.*\)"$/\1/p' "$SC/queue_attention.sh")"
[ "$tg" = "H1 H2 H3 H4" ] && ok "queue_attention triggers are exactly H1-H4" || bad "queue_attention triggers are exactly H1-H4 (got '$tg')"

# (7) interactive floor: no hunk loosens a human-driven run.
s13="$(sect "$SA" '### 1.3')"
s14="$(sect "$SA" '### 1.4')"
ex="$(sect "$SA" '### `/execute_task')"
in_ "interactive: 1.3 close is user-triggered only" "$s13" '`/close_task` is a **user-triggered macro only.** The agent must NEVER call it autonomously'
in_ "interactive: 1.3 amendment is scoped to Orchestrator" "$s13" 'Outside Orchestrator runs, § 1.3 stands unchanged.'
in_ "interactive: 1.4 only for Orchestrator persona" "$s14" 'apply **only to runs under the Orchestrator persona**'
in_ "interactive: 1.4 macros unchanged" "$s14" 'Interactive, human-driven macros are unchanged'
in_ "interactive: 1.4 every gate stays a checkpoint" "$s14" 'every gate below stays a checkpoint'
in_ "interactive: 1.4 close gate keeps outside-Orchestrator sentence" "$(grep -F '**Close-gate delegation' "$SA")" '**Outside Orchestrator runs, § 1.3 stands unchanged.**'
in_ "interactive: 1.5 keeps the swarm-route sentence" "$(sect "$SA" '### 1.5')" 'operator-configured one-shot swarm route'
in_ "interactive: /execute_task still halts for the spec gate" "$ex" '8. **HALT for spec gate.**'
in_ "interactive: /execute_task still halts for the close gate" "$ex" '13. **HALT for close gate.**'
in_ "interactive: /execute_task still says do not auto-close" "$ex" 'Do NOT auto-close (§ 1.3)'
in_ "interactive: E5 still halts for manual review" "$ex" 'Halt for manual review'
in_ "interactive: ladder E5 reroute is Orchestrator-only" "$ex" 'Under an Orchestrator run E5 does not halt'
in_ "interactive: quick lane still halts for build authorization" "$ex" 'Interactively the quick lane still halts for build authorization and for `/close_task`'
in_ "interactive: E5 error class still defined" "$ex" 'E5 if test loop fails to converge'
in_ "interactive: test loop is stricter or equal (two fix cycles, third is E5)" "$ex" 'the third failing gateway result is E5'
in_ "interactive: single-writer rule keeps its Bash scoping text" "$ex" 'Bash scoped'
out_ "interactive: nothing says a human gate is skipped" "$s14" 'skip the human'
# every new 1.4 rule is gated behind the Transition: no claim that the runbooks already do it.
in_ "Transition: ladder not live until wiring lands" "$s14" 'once wired (Transition below)'
in_ "Transition: runs keep today's queue escalation" "$s14" "keep today's queue escalation"
in_ "Transition: no baseline, no housekeeping yet" "$s14" 'record no dispatch baseline and run no housekeeping'
# tick: ladder text sits only in the orchestrator_tick/ 1.4 text, never in the /execute_task interactive step list outside the Orchestrator caveat
in_ "Agent_Roles: ladder atoms listed for Orchestrator only" "$(awk 'index($0,"## 🤖 Orchestrator")==1{on=1;print;next} on&&$0=="---"{exit} on' "$AR")" 'resolution-ladder atoms'
out_ "Agent_Roles: other personas gained no ladder atoms" "$(awk 'index($0,"## 🤖 Orchestrator")==1{skip=1} skip&&$0=="---"{skip=0;next} !skip' "$AR")" 'worktree_arbiter'

# (8) retired phrases are gone from every kernel file and the template, and from live registry/roles wording.
for f in "$SA" "$TR" "$AR" "$VAULT/00_Templates/Needs_Attention_Template.md"; do
  for p in 'Until [[Graduate_Autonomy_v2_1_Kernel]] lands' 'RETRY_BUILD(hints) | RESPEC | ESCALATE' 'escalate ambiguity to the async queue' \
           'Escalation: rubric fail OR PM flag' 'registration deferred' 'deferred to /graduate' 'deferred to a later /graduate'; do
    grep -qF -- "$p" "$f" && bad "$(basename "$f") still has retired phrase: $p" || ok "$(basename "$f") lacks: $p"
  done
done

# (9) Welcome.md needs no sync: macro count unchanged and none of the new atoms is a macro heading.
n="$(grep -c '^### .[/]' "$SA")"
[ "$n" = 21 ] && ok "macro count stays 21" || bad "macro count is $n"

[ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }
echo FAILED >&2; exit 1
