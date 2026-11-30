#!/usr/bin/env bash
# DoD 1: every open entry whose task is archived done is resolved through resolve_attention.sh
# (resolution duplicate, closed note), no hand edit. Runs the coordinator procedure end to end on a sandbox
# that includes a re-escalated triple (checked line above an unchecked identical one).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
sandbox "$TMP/sb"
gw
eq "red proof: gateway exits 1 while stale entries exist" "$GRC" 1
eq "red proof: STALE_OPEN counts every archived-done open entry" "$(kv STALE_OPEN)" 5
eq "red proof: one STALE line per entry" "$(printf '%s\n' "$GOUT" | grep -c "^STALE${TAB}")" 5
has "STALE line names the re-escalated task with state and run id" "$GOUT" "STALE${TAB}Re Alpha${TAB}orphaned_lock${TAB}run-R1"
has "STALE line round-trips a name with spaces, dot and dash" "$GOUT" "STALE${TAB}C1.2 Beta - gamma${TAB}close_gate${TAB}run-B"
hasnt "cancelled-archived task is not STALE" "$GOUT" "STALE${TAB}Cancelled One"
hasnt "live task is not STALE" "$GOUT" "STALE${TAB}Live"
hasnt "pre-checked entry is not STALE" "$GOUT" "STALE${TAB}Done Pre"
sweep
eq "sweep made one call per STALE line" "$SWEEP_CALLS" 5
eq "every sweep call exit 0 and printed resolved:" "$SWEEP_BAD" 0
gw
eq "green proof: gateway exits 0" "$GRC" 0
eq "STALE_OPEN is 0 after sweep" "$(kv STALE_OPEN)" 0
eq "SWEPT_COUNT equals number of resolved entries" "$(kv SWEPT_COUNT)" 5
has "gateway ends with SWEEP: OK" "$(printf '%s\n' "$GOUT" | tail -1)" "SWEEP: OK"
Q="$SB/Needs_Attention.md"
eq "no unchecked entry of an archived-done task remains" "$(grep -cE '^- \[ \] \[\[(Re Alpha|C1\.2 Beta - gamma|Done One)\]\]' "$Q")" 0
n=0; bad=0
while IFS= read -r l; do
  n=$((n + 1))
  [[ "$l" =~ \|\ resolved:\ duplicate\ \|\ resolved_at:\ [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\ \|\ note:\ task\ closed\ -\ archived\ as\ done\ \(Attention_Queue_Stale_Entry_Sweep\)$ ]] || bad=$((bad + 1))
done < <(grep -F "| note: $SWEEP_NOTE" "$Q")
eq "exactly 5 lines carry the sweep note" "$n" 5
eq "each swept line has the exact script-written suffix (resolution duplicate, ISO Z, closed note)" "$bad" 0
eq "the re-escalated triple has both lines checked" "$(grep -c '^- \[x\] \[\[Re Alpha\]\]' "$Q")" 2
finish
