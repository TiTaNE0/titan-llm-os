#!/usr/bin/env bash
# DoD 3: no role / empty / non-worker roles behave as today; missing info never blocks.
. "$(dirname "$0")/_lib.sh"
for role in - "" coordinator planner pm-reviewer test-verifier validator failure-panel spec-writer; do
  mk_task; rm -f "$MARK/full"
  atom run_gateway "$role"; eq "gateway full [$role] exit 0" "$RC" 0
  [ -e "$MARK/full" ] && pass "gateway [$role] ran full" || fail "gateway [$role] did not run"
  atom populate_summary "$role" --overwrite; eq "populate_summary [$role]" "$RC" 0
  atom set_task_status "$role"; eq "set_task_status done [$role]" "$RC" 0
  atom archive_file "$role"; eq "archive_file [$role]" "$RC" 0
  [ -f "$V/99_Archive/Proj/Acc_Task.md" ] && pass "archived [$role]" || fail "not archived [$role]"
  rm -f "$V/99_Archive/Proj/Acc_Task.md"
done
mk_task
atom commit_task -; eq "commit_task no role exit 0" "$RC" 0
atom commit_task coordinator; eq "commit_task coordinator rerun exit 0" "$RC" 0
finish
