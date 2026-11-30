#!/usr/bin/env bash
# DoD 4: section 5 queue takes only human_only and retro_promote; section 6 no orphaned_lock entries for other
# projects (host-holder routing unchanged); section 11 drops the two lifted non-goals.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
chk() {
  local f="$1" s5 s6 s8 s11 stateline srcline example legacy w
  s5="$(sec "$f" '^## 5\.')"; s6="$(sec "$f" '^## 6\.')"; s8="$(sec "$f" '^## 8\.')"; s11="$(sec "$f" '^## 11\.')"
  nonempty "5" "$s5"; nonempty "6" "$s6"; nonempty "11" "$s11"
  rei "5 states the queue takes only human_only and retro_promote from an Orchestrator run" "$s5" 'takes only `human_only` and `retro_promote` entries'
  rei "5 says every other blocker goes through the ladder" "$s5" 'every other blocker is resolved by the ladder \(§ 4\.3\)'
  stateline="$(printf '%s\n' "$s5" | grep -E '\*\*state\*\*')"
  nonempty "5 state-set bullet" "$stateline"
  re  "5 state set contains human_only and retro_promote" "$stateline" 'human_only.*retro_promote'
  for legacy in spec_gate close_gate no_progress retries_exhausted panel_escalate orphaned_lock drift_conflict publish_gate synthesizer; do
    nre "5 state set does not list $legacy" "$stateline" "$legacy"
  done
  srcline="$(printf '%s\n' "$s5" | grep -E '\*\*source\*\*')"
  re  "5 source set unchanged (queue_attention.sh accepts these three)" "$srcline" 'orchestrator \| pm_reviewer \| failure_panel'
  example="$(printf '%s\n' "$s5" | grep -E '^[[:space:]]*- \[ \] \[\[')"
  re  "5 example line: human_only with the unchanged field order and an H trigger reason" "$example" '\[\[[^]]+\]\] \| state: human_only \| source: (orchestrator|pm_reviewer|failure_panel) \| run_id: [^|]+ \| queued: [0-9T:Z-]+ \| reason: H[1-4] '
  rei "5 resolve and dedup bullet kept" "$s5" 'dedups only unchecked task\+state\+run_id'
  rei "5 retro_promote comes from /retrospective via the atom" "$s5" 'retro_promote.*/retrospective.*atom'
  rei "5 old gate states are now ladder inputs" "$s5" 'spec_gate.*close_gate.*retries_exhausted.*no_progress.*panel_escalate.*ladder inputs'
  rei "5 orphaned_lock no longer written" "$s5" 'orphaned_lock. is no longer written'
  rei "5 legacy entries are cleared by the queue sweep (13)" "$s5" 'legacy entries.*queue sweep \(§ 13\)'
  rei "5 drift_conflict goes to decision memory" "$s5" 'drift_conflict. is logged to decision memory'
  rei "5 publish_gate only from human-run /publish" "$s5" 'publish_gate. is written only by the human-run `/publish`'
  rei "5 escalated task is set deferred and the run continues" "$s5" 'escalated task is set `deferred` \(T5.*run continues'
  nrei "5 no longer says the escalated task is skipped" "$s5" 'It skips the escalated task'
  rei "5 the loop never blocks on a human" "$s5" 'never blocks on a human'
  # section 6
  rei "6 keeps the run-id stamp" "$s6" 'stamps `orchestrator_run_id`'
  rei "6 keeps resume of owned tasks" "$s6" 'may resume tasks it owns'
  rei "6 free holder fetches" "$s6" '\(`free`\) fetches'
  rei "6 resume: stamped holder, live or dead, adopted and resumed, re-stamped by task_owner" "$s6" 'stamped holder.*live or dead \(`resume`\).*adopted and resumed.*task_owner'
  rei "6 human: unstamped holder stops the tick" "$s6" 'unstamped holder \(`human`\)'
  rei "6 escalated: open entry not orphaned_lock stops the tick" "$s6" 'open queue entry whose state is not `orphaned_lock` \(`escalated`\) stop the tick with a digest line'
  rei "6 lock never force-flipped" "$s6" 'never force-flipped'
  rei "6 a resumed task that fails enters the ladder" "$s6" 'resumed task then fails.*resolution ladder'
  rei "6 no orphaned_lock entries for other projects" "$s6" 'no `orphaned_lock` entries for other projects'
  rei "6 reason: each project handles its own lock" "$s6" 'each project.s own tick handles its own lock'
  nrei "6 does not mention T5 or deferral of lock holders" "$s6" 'T5|circuit breaker'
  rei "8 ratification paragraph names the kernel graduate task" "$s8" 'Graduate_Autonomy_v2_1_Kernel'
  rei "8 kernel governs until graduation" "$s8" 'kernel text governs runs'
  rei "8 host holder routing unchanged" "$s8" 'host-project holder routing.*unchanged'
  # section 11
  rei "11 heading is Non-Goals" "$(grep -E '^## 11\.' "$f")" '^## 11\. Non-Goals$'
  rei "11 keeps cross-project parallelism as a non-goal" "$s11" 'Cross-project parallelism'
  rei "11 keeps widened session_state non-goal" "$s11" 'Widened multi-session `\.session_state\.json`'
  rei "11 keeps /synthesize redesign non-goal" "$s11" '/synthesize. redesign'
  rei "11 worktrees are for arbitration only" "$s11" 'Worktrees are for arbitration only.*T4.*never per-task isolation.*never parallel task execution'
  nrei "11 drops LLM judge with approval authority" "$s11" 'LLM judge'
  nrei "11 drops per-task worktree isolation non-goal" "$s11" 'Worktree-per-task isolation'
  rei "2 no per-task worktree, arbitration only" "$(sec "$f" '^## 2\.')" 'only for T4 arbitration'
  nrei "2 old 'No worktrees' bullet gone" "$(sec "$f" '^## 2\.')" '\*\*No worktrees\.\*\*'
}
chk "$PRD"
red "legacy state added to state set"  chk "$(mut r1 '/\*\*state\*\*/ s/human_only \| retro_promote/human_only | retro_promote | spec_gate/')"
red "example line back to spec_gate"   chk "$(mut r2 's/state: human_only \| source/state: spec_gate | source/')"
red "orphaned_lock rule dropped from 6" chk "$(mut r3 's/no `orphaned_lock` entries for other projects/orphans are queued/')"
red "host holder resume wording gone"  chk "$(mut r4 's/is adopted and resumed/is left alone/')"
red "lifted non-goal returns"          chk "$(mut r5 's/^- \*\*Cross-project parallelism\.\*\*/- **Worktree-per-task isolation.** &/')"
red "arbitration-only non-goal gone"   chk "$(mut r6 '/Worktrees are for arbitration only/d')"
red "queue statement dropped"          chk "$(mut r7 's/takes only `human_only` and `retro_promote` entries/takes any entries/')"
red "escalated task skipped again"     chk "$(mut r8 's/The escalated task is set `deferred`/It skips the escalated task; set `deferred`/')"
finish
