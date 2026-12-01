#!/usr/bin/env bash
# DoD 6: no file under 03_Brain is touched by this task (registration belongs to Graduate_Autonomy_v2_1_Kernel).
. "$(dirname "$0")/_lib.sh"
G() { "$REAL_GIT" -C "$VAULT" --no-optional-locks "$@"; }
before="$(G status --porcelain --untracked-files=all -- 03_Brain)"
eq "git diff against HEAD is empty for 03_Brain" "$(G diff HEAD --name-status -- 03_Brain)" ""
eq "no staged change under 03_Brain" "$(G diff --cached --name-status -- 03_Brain)" ""
eq "no untracked file under 03_Brain" "$(G ls-files --others --exclude-standard -- 03_Brain)" ""
eq "git status is empty for 03_Brain" "$before" ""
# the task's declared Files touched list, none under 03_Brain, and every file the task changed is outside it
FILES=".scripts/dispatch_baseline.sh .scripts/task_rollback.sh tests/test_task_rollback.sh .scripts/set_task_status.sh .scripts/update_kanban.sh .scripts/write_task_section.sh .scripts/lib_section.sh 00_Templates/Task_Template.md .gitignore tests/test_spec_gate_hardening.sh"
for f in $FILES; do case "$f" in 03_Brain/*) bad "Files touched lists $f under 03_Brain" ;; *) ok "not under 03_Brain: $f" ;; esac; done
grep -q '03_Brain' "$VAULT/.scripts/task_rollback.sh" "$VAULT/.scripts/dispatch_baseline.sh" && bad "an atom references 03_Brain" || ok "neither atom references 03_Brain"
finish
