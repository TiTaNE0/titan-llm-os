#!/usr/bin/env bash
# DoD 5: council text: agy print mode from Claude Code, swarm route to Claude from Antigravity, claude -p
# forbidden, 3200 character brief limit, anti-recursion.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
chk() {
  local f="$1" s t3 all cp nums
  all="$(cat "$f")"; s="$(sec "$f" '^### 4\.3')"
  t3="$(printf '%s\n' "$s" | grep -E 'T3.*council' | head -1)"
  nonempty "T3 council paragraph" "$t3"
  rei "T3 names the council atom" "$t3" 'Council_Call_Atom'
  rei "T3 is cross-engine, one peer from a different engine" "$t3" 'cross-engine.*different engine'
  rei "from Claude Code the call goes through agy print mode" "$t3" 'from Claude Code.*agy print mode'
  rei "from Antigravity it goes through the existing swarm route to Claude" "$t3" 'from Antigravity.*existing swarm route to Claude'
  rei "claude -p stays forbidden" "$t3" '`claude -p` stays forbidden'
  rei "brief limit is at most 3200 characters" "$t3" 'at most 3200 characters'
  rei "an over-long brief is refused, never truncated" "$t3" 'refused, never truncated'
  rei "anti-recursion: peer runs read-only in plan mode" "$t3" 'Anti-recursion:.*read-only in plan mode'
  rei "anti-recursion: slash commands disabled" "$t3" 'slash commands disabled'
  rei "anti-recursion: peer gets no ladder or council instructions" "$t3" 'no ladder or council instructions'
  rei "anti-recursion: call from inside a peer session is refused" "$t3" 'call made from inside a peer session is refused'
  rei "anti-recursion: a peer never convenes another council" "$t3" 'never convenes another council'
  rei "two rounds at most before T4" "$t3" 'two rounds at most.*T4'
  # whole-file consistency
  cp="$(printf '%s\n' "$all" | grep -F 'claude -p' | grep -vi 'forbidden')"
  nrei "every mention of claude -p says forbidden" "$cp" '.'
  nums="$(printf '%s\n' "$all" | grep -oE '[0-9]+ characters' | sort -u | tr '\n' ' ')"
  if [ "$nums" = "3200 characters " ]; then ok "the only character limit in the PRD is 3200"; else bad "the only character limit in the PRD is 3200 (got [$nums])"; fi
  nrei "agy is never described as forbidden or as a fallback for claude -p" "$all" 'claude -p.*(allowed|fallback|permitted)'
}
chk "$PRD"
red "claude -p allowed"              chk "$(mut r1 's/`claude -p` stays forbidden/`claude -p` is allowed/')"
red "brief limit 4000"               chk "$(mut r2 's/3200 characters/4000 characters/')"
red "truncation instead of refusal"  chk "$(mut r3 's/refused, never truncated/truncated/')"
red "agy route removed"              chk "$(mut r4 's/agy print mode/headless mode/')"
red "swarm route removed"            chk "$(mut r5 's/existing swarm route to Claude/new route/')"
red "anti-recursion removed"         chk "$(mut r6 's/Anti-recursion:/Notes:/')"
red "peer may convene council"       chk "$(mut r7 's/so a peer never convenes another council/so a peer may convene another council/')"
red "plan-mode restriction removed"  chk "$(mut r8 's/read-only in plan mode/in edit mode/')"
finish
