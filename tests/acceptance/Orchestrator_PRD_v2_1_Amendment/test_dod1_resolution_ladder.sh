#!/usr/bin/env bash
# DoD 1: section 4.3 resolution ladder: rungs in order, closed verdict set, caps, defer never stops the run.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
chk() {
  local f="$1" s p0 p1 p2 p3 p4 p5 pc r0 t2 t3 t4 t5 caps v
  s="$(sec "$f" '^### 4\.3')"; nonempty "4.3" "$s"
  rei "4.3 keeps the inner loop paragraph" "$s" 'inner loop|gather context'
  rei "4.3 keeps the retry re-entry rule" "$s" 'Retry re-entry rule.*(do \*\*not\*\* re-spec|re-spec)'
  re  "4.3 has the ladder lead" "$s" '\*\*Resolution ladder \(v2\.1\)\.\*\*'
  nre "4.3 no old RETRY_BUILD routing" "$s" 'RETRY_BUILD'
  nre "4.3 no ESCALATE verdict" "$s" '(^|[^A-Za-z_])ESCALATE([^A-Za-z_]|$)'
  nrei "4.3 no longer parks blockers in the queue entry-and-skip" "$s" 'queue entry \+ skip|write a \[\[Needs_Attention\]\] entry and skip'
  re  "4.3 says panel_escalate and retries_exhausted are not queued" "$s" 'panel_escalate.*retries_exhausted.*no longer queued'
  p0="$(pos "$s" 'Human-Only check')"; p1="$(pos "$s" 'T1.*decision lookup')"
  p2="$(pos "$s" 'T2.*PM Decider')";   p3="$(pos "$s" 'T3.*council')"
  p4="$(pos "$s" 'T4.*worktree arbiter')"; p5="$(pos "$s" 'T5.*circuit breaker')"
  pc="$(pos "$s" 'Caps per task')"
  if [ -n "$p0" ] && [ -n "$p1" ] && [ -n "$p2" ] && [ -n "$p3" ] && [ -n "$p4" ] && [ -n "$p5" ] && [ -n "$pc" ] \
     && [ "$p0" -lt "$p1" ] && [ "$p1" -lt "$p2" ] && [ "$p2" -lt "$p3" ] && [ "$p3" -lt "$p4" ] && [ "$p4" -lt "$p5" ] && [ "$p5" -lt "$pc" ]; then
    ok "rungs appear in order: Human-Only, T1, T2, T3, T4, T5, then caps"
  else
    bad "rungs appear in order: Human-Only [$p0], T1 [$p1], T2 [$p2], T3 [$p3], T4 [$p4], T5 [$p5], caps [$pc]"; return
  fi
  rei "inputs list rubric fail" "$s" 'Inputs.*rubric fail'
  rei "inputs list reviewer flag, FIX, BLOCK, FAIL" "$s" 'Inputs.*reviewer flag.*FIX.*BLOCK.*FAIL'
  rei "inputs list max-3 loop / E5 and no-progress" "$s" 'Inputs.*E5.*no-progress'
  rei "a lock holder is not a ladder input" "$s" 'lock holder is not a ladder input'
  r0="$(lines "$s" "$p0" "$((p1 - 1))")"
  re  "rung 0 refers to H1-H4" "$r0" 'H1-H4'
  re  "rung 0 writes a human_only entry" "$r0" 'human_only'
  re  "rung 0 sends the task to T5" "$r0" 'T5'
  rei "rung 0 lets the run continue" "$r0" 'run continues'
  rei "T1 reads 04_Logs/Decisions/<project>.md" "$(lines "$s" "$p1" "$((p2 - 1))")" '04_Logs/Decisions/<project>\.md'
  rei "T1 no match goes to T2" "$(lines "$s" "$p1" "$((p2 - 1))")" 'no match.*T2'
  t2="$(lines "$s" "$p2" "$((p3 - 1))")"
  rei "T2 verdict set is closed" "$t2" 'closed'
  re  "T2 lists exactly the eight verdicts in order" "$t2" 'PROCEED.*SIMPLIFY.*CUT.*SPLIT.*RESPEC.*FORK.*DEFER.*HUMAN'
  for v in PROCEED SIMPLIFY CUT SPLIT RESPEC FORK DEFER HUMAN; do
    re "T2 defines verdict $v on its own line" "$t2" "^[[:space:]]*- $v[[:space:]]"
  done
  re  "PROCEED never over a rubric fail" "$t2" 'PROCEED.*never over a rubric fail'
  re  "SIMPLIFY keeps the same DoD" "$t2" 'SIMPLIFY.*same DoD'
  rei "CUT only drops what no DoD item requires" "$t2" 'CUT.*no DoD'
  re  "SPLIT mints tasks through create_task" "$t2" 'SPLIT.*create_task'
  re  "RESPEC re-passes the spec gate" "$t2" 'RESPEC.*(4\.4)'
  re  "FORK goes to T3" "$t2" 'FORK.*T3'
  re  "DEFER goes to T5" "$t2" 'DEFER.*T5'
  re  "HUMAN needs an H1-H4 trigger and the rung 0 path" "$t2" 'HUMAN.*H1-H4.*rung 0'
  t3="$(lines "$s" "$p3" "$((p4 - 1))")"
  rei "T3 is cross-engine with one peer from a different engine" "$t3" 'cross-engine.*one peer from a different engine'
  rei "T3 allows two rounds at most then goes to T4" "$t3" 'two rounds at most.*T4'
  rei "T3 agreement is applied and logged" "$t3" 'agreement applies.*logs'
  t4="$(lines "$s" "$p4" "$((p5 - 1))")"
  rei "T4 builds both options in two worktrees from one base" "$t4" 'two git worktrees from the same base'
  rei "T4 runs the gateway on each" "$t4" 'gateway runs on each'
  rei "T4 exactly one green wins" "$t4" 'exactly one green wins'
  rei "T4 both green: PM Decider picks with cited basis" "$t4" 'both are green.*PM Decider picks.*cited basis'
  rei "T4 none green goes to T5" "$t4" 'none is green.*T5'
  rei "T4 removes both worktrees" "$t4" 'both worktrees are removed'
  t5="$(lines "$s" "$p5" "$((pc - 1))")"
  re  "T5 sets status deferred" "$t5" 'status: `deferred`'
  rei "T5 rolls back uncommitted task work" "$t5" 'uncommitted task work is rolled back'
  rei "T5 releases the lock" "$t5" 'lock is released'
  rei "T5 never leaves a task in_progress" "$t5" 'no escalation leaves a task `in_progress`'
  rei "T5 writes a decision-memory entry" "$t5" 'decision-memory entry'
  rei "T5 moves to the next task" "$t5" 'run moves to the next task'
  rei "deferred task is not fetched" "$t5" 'not fetched'
  rei "deferred task returns to Todo only by human board move" "$t5" 'Todo.*only by a human board move'
  caps="$(lines "$s" "$pc" "$((pc + 0))")"
  re  "caps: 2 PM decisions, 2 councils, 1 arbitration" "$caps" '2 PM decisions, 2 councils, 1 arbitration'
  rei "caps are counted by loop_counter.sh" "$caps" 'loop_counter\.sh'
  re  "exhausted cap defers the task and never stops the run" "$s" 'An exhausted cap defers the task and never stops the run\.'
}
chk "$PRD"
# Cross-section consistency: STOP row defers on no-progress, section 1 points at the ladder.
re  "section 3 STOP: same error twice defers the task (T5)" "$(sec "$PRD" '^## 3\.')" 'same error twice.*defers that task.*T5'
re  "section 3 keeps MAX_TASKS and budget as run-level STOP" "$(sec "$PRD" '^## 3\.')" 'MAX_TASKS.*budget ceiling.*run-level STOP'
rei "section 1 routes ambiguity to the ladder" "$(sec "$PRD" '^## 1\.')" 'resolution ladder \(§ 4\.3\)'
rei "section 1: only Human-Only items reach the queue" "$(sec "$PRD" '^## 1\.')" 'only Human-Only items'
# RED controls on mutated copies.
red "verdict FORK renamed"             chk "$(mut r1 's/FORK/FORX/g')"
red "council cap changed to 5"         chk "$(mut r2 's/2 councils/5 councils/')"
red "cap statement weakened"           chk "$(mut r3 's/never stops the run/stops the run/')"
red "T5 renamed (no circuit breaker)"  chk "$(mut r4 's/circuit breaker/stopper/g')"
red "T3 and T4 labels swapped order"   chk "$(mut r5 's/T4 worktree arbiter/T3 worktree arbiter/; s/T3 council/T4 council/')"
red "caps line removed"                chk "$(mut r6 '/Caps per task/d')"
red "RETRY_BUILD routing reintroduced" chk "$(mut r7 's/^\*\*Retry re-entry rule:\*\*/RETRY_BUILD(hints) | RESPEC | ESCALATE. &/')"
finish
