#!/usr/bin/env bash
# DoD 2: sections 4.4 and 4.5 send rubric fail, open reviewer flag, FIX, BLOCK and FAIL to the ladder; the
# reviewer can never pass a rubric-failed spec; PM Decider limits and cited basis.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
chk() {
  local f="$1" s4 s5 pm
  s4="$(sec "$f" '^### 4\.4')"; s5="$(sec "$f" '^### 4\.5')"
  nonempty "4.4" "$s4"; nonempty "4.5" "$s5"
  re  "4.4 keeps Layer 1 rubric" "$s4" 'Layer 1.*rules-based rubric'
  re  "4.4 keeps Layer 2 reviewer" "$s4" 'Layer 2.*reviewer'
  re  "4.4 keeps the closed APPROVE | FLAG verdict set" "$s4" 'APPROVE \| FLAG\(reason\)'
  re  "4.4 reviewer can flag a rubric-passed spec but never rescue a rubric-failed one" "$s4" 'it can \*\*never rescue\*\* one the rubric failed'
  rei "4.4 sends rubric fail to the ladder" "$s4" 'rubric fail.*goes to the resolution ladder \(§ 4\.3\)'
  rei "4.4 sends an open reviewer flag to the ladder" "$s4" 'open reviewer flag.*goes to the resolution ladder'
  rei "4.4 reviewer still never passes a rubric-failed spec" "$s4" 'reviewer still never passes a rubric-failed spec'
  pm="$(printf '%s\n' "$s4" | grep -Ei 'PM Decider' | tr '\n' ' ')"
  rei "4.4 PM Decider may not edit the gateway command" "$pm" 'may not edit the gateway command'
  rei "4.4 PM Decider may not weaken tests" "$pm" 'or weaken tests'
  rei "4.4 every decision cites PRD, passport or DoD basis" "$pm" 'every decision cites its PRD, passport or DoD basis'
  rei "4.4 PM Decider may PROCEED over an open flag" "$pm" 'resolve an open reviewer flag.*PROCEED'
  rei "4.4 PM Decider never resolves a rubric fail with PROCEED" "$pm" 'never a rubric fail'
  rei "4.4 lists the verdicts allowed on a rubric fail" "$pm" 'only RESPEC, SIMPLIFY, CUT, SPLIT, DEFER or HUMAN'
  nrei "4.4 no queue-entry-and-skip" "$s4" 'Needs_Attention\]\] entry|queue entry|and skip'
  nrei "4.4 no LLM judge deferred to v2.1" "$s4" 'deferred to v2\.1|LLM judge'
  nrei "file has no 'deferred to v2.1'" "$(cat "$f")" 'deferred to v2\.1'
  rei "4.5 keeps keeper rule SHIP and PASS" "$s5" 'validator \*\*SHIP\*\*.*Verification Gateway \*\*PASS\*\*'
  rei "4.5 FIX, BLOCK, FAIL go to the ladder" "$s5" 'FIX.*BLOCK.*FAIL.*goes to the resolution ladder \(§ 4\.3\)'
  nrei "4.5 no queue entry and skip" "$s5" 'queue entry|skip'
  rei "4.5 keeps 'not tests pass then merge'" "$s5" 'not.*tests pass.*merge'
  rei "4.3 PROCEED never over a rubric fail" "$(sec "$f" '^### 4\.3')" 'PROCEED.*never over a rubric fail'
}
chk "$PRD"
red "ladder routing removed from 4.4"   chk "$(mut r1 's/goes to the resolution ladder/is escalated/')"
red "never rescue sentence dropped"     chk "$(mut r2 's/it can \*\*never rescue\*\* one the rubric failed/it can rescue one the rubric failed/')"
red "gateway edit limit dropped"        chk "$(mut r3 's/may not edit the gateway command or weaken tests/may edit the gateway command/')"
red "basis citation dropped"            chk "$(mut r4 's/every decision cites its PRD, passport or DoD basis/decisions need no basis/')"
red "close gate queue-and-skip returns" chk "$(mut r5 's/goes to the resolution ladder \(§ 4\.3\)\. This/becomes a queue entry + skip. This/')"
red "reviewer allowed to pass rubric failure" chk "$(mut r6 's/The reviewer still never passes a rubric-failed spec\./The reviewer may pass a rubric-failed spec./')"
finish
