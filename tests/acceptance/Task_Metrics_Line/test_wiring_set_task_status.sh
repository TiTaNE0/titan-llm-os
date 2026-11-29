#!/usr/bin/env bash
# Wiring: flipping a task to done through set_task_status.sh writes the row; failures never block the flip.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
mk() { # <name>: sandbox vault with copied scripts
  W="$TMP/w_$1"; mkdir -p "$W/02_Tasks/Proj" "$W/04_Logs/Telemetry"; cp -R "$VAULT/.scripts" "$W/.scripts"
  ln -s . "$W/.vault_link"; echo '{"persona":"Executioner"}' > "$W/.session_state.json"
  WT="$W/02_Tasks/Proj/Task A.md"; cp "$TASK" "$WT"
}
flip() { (cd "$PROJ" && bash "$W/.scripts/set_task_status.sh" --task-path "$WT" --from-status in_progress --to-status done --source-persona Executioner >/dev/null 2>&1); }
mk ok; fresh_case w1; use_cc
flip; RC=$?
eq "flip exit 0" "$RC" 0
grep -q '^status: done' "$WT" && pass "status is done" || fail "status not flipped"
eq "exactly one row written by the flip" "$(nrows)" 1
mk bad; fresh_case w2; export TASK_METRICS_CLAUDE_PROJECTS="$TMP/none"; : > "$CASE/tel/tasks"
flip; RC=$?
eq "flip exit 0 despite metrics failure" "$RC" 0
grep -q '^status: done' "$WT" && pass "status still flipped" || fail "status not flipped"
mk other; fresh_case w3; use_cc
(cd "$PROJ" && bash "$W/.scripts/set_task_status.sh" --task-path "$WT" --from-status in_progress --to-status blocked --source-persona Executioner >/dev/null 2>&1)
eq "non-done flip writes no row" "$(ls "$CASE/tel/tasks" 2>/dev/null | wc -l | tr -d ' ')" 0
finish
