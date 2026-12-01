#!/usr/bin/env bash
# DoD 3: lanes, housekeeping, responsibility matrix (H1-H4, dependency rule), decision memory.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
chk() {
  local f="$1" s12 s13 s14 s15 all h
  all="$(cat "$f")"
  s12="$(sec "$f" '^## 12\. Lanes')"; s13="$(sec "$f" '^## 13\. Housekeeping')"
  s14="$(sec "$f" '^## 14\. Responsibility Matrix')"; s15="$(sec "$f" '^## 15\. Decision Memory')"
  nonempty "12 Lanes" "$s12"; nonempty "13 Housekeeping" "$s13"; nonempty "14 Responsibility Matrix" "$s14"; nonempty "15 Decision Memory" "$s15"
  # Lanes
  rei "lanes: two lanes quick and full" "$s12" 'two lanes.*quick.*full'
  rei "quick lane: one builder agent, no spec, no reviewer" "$s12" 'one builder agent.*no spec and no reviewer'
  rei "quick lane keeper is gateway PASS plus the diff guard" "$s12" 'keeper is gateway PASS plus the diff guard'
  rei "diff guard: changed paths are named by the task" "$s12" 'every changed path is a path the task names'
  rei "diff guard protects 03_Brain/, 01_Projects/, existing tests, gateway command" "$s12" '03_Brain/.*01_Projects/.*existing test.*gateway command'
  rei "diff guard has a size bound" "$s12" 'size bound'
  rei "gateway FAIL or diff-guard trip: automatic promotion to the full chain" "$s12" 'gateway FAIL or a diff-guard trip.*automatic promotion to the full chain'
  rei "promotion: no queue entry, no ladder rung spent, logged" "$s12" 'no queue entry and no ladder rung spent.*logged'
  rei "full lane chain is spec, reviewer, builder, validator" "$s12" 'spec, reviewer, builder, validator'
  # Housekeeping
  rei "housekeeping runs once per run at end of run" "$s13" 'once per run.*end of run'
  rei "branch prune is local only, merged only" "$s13" 'local task branches already merged.*never remote, never unmerged'
  rei "queue sweep resolves entries of done or archived tasks" "$s13" 'resolves open entries whose task is done or archived'
  rei "queue sweep uses one resolve_attention.sh call per entry" "$s13" 'one `resolve_attention\.sh` call per entry'
  rei "queue sweep has no atom yet, names the follow-up" "$s13" 'no atom yet.*Attention_Queue_Per_Run_Sweep_Atom'
  rei "housekeeping never stops the run and is logged to the digest" "$s13" 'local-only, logged to the run digest, and never stop the run'
  # Responsibility matrix
  rei "autonomous zone is named" "$s14" 'autonomous zone'
  for h in "H1 spend:paid" "H2 irreversible external action:(pushing|publishing|deploy)" "H3 business pivot:(mission|pricing|audience)" "H4 owner hands or credentials:(2FA|secrets|logins)"; do
    rei "matrix row ${h%%:*}" "$s14" "\\| ${h%%:*} \\|.*${h#*:}"
  done
  rei "dependency rule: free MIT, Apache or BSD decided by PM Decider and logged" "$s14" 'free dependency under MIT, Apache or BSD is decided by the PM Decider and logged'
  rei "dependency rule: project-level restriction wins" "$s14" 'dependency or bundle restriction.*wins'
  rei "dependency rule: paid dependency is H1" "$s14" 'paid dependency is H1'
  rei "Human-Only wins over the autonomous zone" "$s14" 'Human-Only wins'
  # Decision memory
  rei "decision memory path" "$s15" '04_Logs/Decisions/<project>\.md'
  rei "decision memory: one file per project, append-only" "$s15" 'one file per project.*append-only'
  rei "decision memory is written through Decision_Log_Atoms" "$s15" 'Decision_Log_Atoms'
  rei "decision line fields: date, task, rung, verdict, basis, blocker signature" "$s15" 'date, task, rung.*verdict, basis.*blocker signature'
  # numbering and order
  local n11 n12 n13 n14 n15
  n11="$(grep -nE '^## 11\. ' "$f" | head -1 | cut -d: -f1)"; n12="$(grep -nE '^## 12\. Lanes' "$f" | head -1 | cut -d: -f1)"
  n13="$(grep -nE '^## 13\. Housekeeping' "$f" | head -1 | cut -d: -f1)"; n14="$(grep -nE '^## 14\. Responsibility Matrix' "$f" | head -1 | cut -d: -f1)"
  n15="$(grep -nE '^## 15\. Decision Memory' "$f" | head -1 | cut -d: -f1)"
  if [ "${n11:-0}" -gt 0 ] && [ "${n11:-0}" -lt "${n12:-0}" ] && [ "${n12:-0}" -lt "${n13:-0}" ] && [ "${n13:-0}" -lt "${n14:-0}" ] && [ "${n14:-0}" -lt "${n15:-0}" ]; then
    ok "sections 11-15 appear in order"; else bad "sections 11-15 appear in order"; fi
  # cross-references land on the right sections
  nrei "decision-memory refs all point to section 15" "$(printf '%s\n' "$all" | grep -oEi 'decision memory \(§ [0-9]+\)' | grep -v '§ 15')" '.'
  nrei "H1-H4 refs all point to section 14" "$(printf '%s\n' "$all" | grep -oE 'H1-H4 \(§ [0-9]+\)' | grep -v '§ 14')" '.'
  nrei "queue sweep refs all point to section 13" "$(printf '%s\n' "$all" | grep -oEi 'queue sweep \(§ [0-9]+\)' | grep -v '§ 13')" '.'
}
chk "$PRD"
red "diff guard protected paths removed" chk "$(mut r1 's/`03_Brain\/`, `01_Projects\/`, //')"
red "H2 row renamed"                     chk "$(mut r2 's/H2 irreversible external action/H2 external/')"
red "paid dependency rule dropped"       chk "$(mut r3 's/A paid dependency is H1/A paid dependency is fine/')"
red "dependency license set widened"     chk "$(mut r4 's/MIT, Apache or BSD/any license/')"
red "decision memory path changed"       chk "$(mut r5 's#04_Logs/Decisions/<project>#04_Logs/Decisions/all#')"
red "promotion consumes a ladder rung"   chk "$(mut r6 's/no queue entry and no ladder rung spent/a queue entry/')"
red "section 14 renumbered"              chk "$(mut r7 's/^## 14\. Responsibility Matrix/## 16. Responsibility Matrix/')"
red "prune may delete remote branches"   chk "$(mut r8 's/never remote, never unmerged/also remote/')"
finish
