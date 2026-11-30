#!/usr/bin/env bash
# DoD 1 (fetch): fetch_next_task.sh never returns a task whose status is deferred.
. "$(dirname "$0")/_lib.sh"
FV="$TMP/v"; mkvault "$FV"; TD="$FV/02_Tasks/P"
task() { printf -- '---\nproject: [[P]]\nstatus: %s\npriority: %s\ntype: task\n---\n# %s\n' "$2" "$3" "$1" > "$TD/$1.md"; }
fetch() { (cd "$FV" && "$FV/.scripts/fetch_next_task.sh" --project P --board "$FV/B.md" --tasks-dir "$TD" 2>/dev/null); }
task Hot deferred critical; task Cold todo low

printf '## Todo\n\n- [ ] [[Hot]]\n- [ ] [[Cold]]\n\n## Deferred\n\n' > "$FV/B.md"
rc=0; out="$(fetch)" || rc=$?
eq "high-priority deferred above low-priority todo: returns the todo" "$out" Cold
eq "exit 0" "$rc" 0

printf '## Todo\n\n- [ ] [[Hot]]\n\n## Deferred\n\n' > "$FV/B.md"
rc=0; out="$(fetch)" || rc=$?
eq "only deferred tasks in Todo: exit 1" "$rc" 1
eq "only deferred tasks in Todo: empty stdout" "$out" ""

printf '## Todo\n\n- [ ] [[Cold]]\n\n## Deferred\n\n- [ ] [[Hot]]\n' > "$FV/B.md"
task Cold done low
rc=0; out="$(fetch)" || rc=$?
eq "deferred task in a Deferred column is never returned (exit 1)" "$rc" 1
eq "deferred task in a Deferred column: empty stdout" "$out" ""
task Cold todo low
rc=0; out="$(fetch)" || rc=$?
eq "Deferred column ignored, the todo task is returned" "$out" Cold

# Control: the same deferred task flipped to todo is selected (fixture would pick it)
printf '## Todo\n\n- [ ] [[Hot]]\n- [ ] [[Cold]]\n' > "$FV/B.md"
task Hot todo critical
eq "control: Hot as todo is returned first" "$(fetch)" Hot
# End to end: the status flip made by set_task_status makes fetch skip it
task Hot in_progress critical
(cd "$FV" && "$FV/.scripts/set_task_status.sh" --task-path "$TD/Hot.md" --from-status in_progress --to-status deferred --source-persona Executioner >/dev/null 2>&1)
eq "after set_task_status in_progress->deferred fetch skips it" "$(fetch)" Cold
(cd "$FV" && "$FV/.scripts/set_task_status.sh" --task-path "$TD/Hot.md" --from-status deferred --to-status todo --source-persona Executioner >/dev/null 2>&1)
eq "after deferred->todo it is eligible again" "$(fetch)" Hot
finish
