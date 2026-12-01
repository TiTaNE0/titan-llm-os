#!/usr/bin/env bash
# DoD 3: the list of resolved entries (task, state, run id) and the remaining open count are reported
# by the gateway output, which is what lands in the task's Verification Output.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
sandbox "$TMP/sb"
gw; sweep; gw
eq "gateway exits 0 after the sweep" "$GRC" 0
SW="$(printf '%s\n' "$GOUT" | grep "^SWEPT${TAB}" | LC_ALL=C sort)"
WANT="$(printf 'SWEPT\t%s\t%s\t%s\n' "Re Alpha" orphaned_lock run-R1 "C1.2 Beta - gamma" close_gate run-B \
  "C1.2 Beta - gamma" spec_gate run-B "Done One" no_progress run-D1 "Done One" no_progress run-D1 | LC_ALL=C sort)"
eq "SWEPT lines list exactly the resolved entries as task/state/run id" "$SW" "$WANT"
eq "OPEN_REMAINING reported" "$(kv OPEN_REMAINING)" 5
eq "SWEPT_COUNT reported" "$(kv SWEPT_COUNT)" 5
eq "STALE_OPEN reported" "$(kv STALE_OPEN)" 0
eq "OPEN lines match OPEN_REMAINING" "$(printf '%s\n' "$GOUT" | grep -c "^OPEN${TAB}")" 5
has "OPEN line shows task, state and run id of a remaining entry" "$GOUT" "OPEN${TAB}LIVE${TAB}Live Delegated${TAB}orphaned_lock${TAB}run-L3"
eq "TASKS_COUNT reported" "$(kv TASKS_COUNT)" 8
eq "TASKS_STATUS_FP is a 40-hex sha" "$(kv TASKS_STATUS_FP | grep -cE '^[0-9a-f]{40}$')" 1
eq "pre-existing checked entry without the sweep note is not listed as SWEPT" "$(printf '%s\n' "$GOUT" | grep -c "^SWEPT${TAB}Done Pre")" 0
finish
