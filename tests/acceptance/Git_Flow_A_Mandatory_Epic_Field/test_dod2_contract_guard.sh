#!/usr/bin/env bash
# DoD 2: task_contract_check refuses a task whose epic field is missing or empty, naming the field.
. "$(dirname "$0")/_lib.sh"
SB="$TMP/sb"; mk_vault "$SB"; task "$SB/02_Tasks/P/E1.md" epic "epic: none"
G() { RC=0; (cd "$SB" && .scripts/task_contract_check.sh --task-path "$SB/02_Tasks/P/$1.md") >"$TMP/o" 2>"$TMP/e" || RC=$?; ERR="$(cat "$TMP/e")"; }
task "$SB/02_Tasks/P/Missing.md" task ""; G Missing
eq "missing epic exits 3" "$RC" 3; has "missing names field" "$ERR" "'epic' is missing"
task "$SB/02_Tasks/P/Empty.md" task "epic:"; G Empty
eq "empty epic exits 3" "$RC" 3; has "empty names field" "$ERR" "'epic' is empty"
task "$SB/02_Tasks/P/Quoted.md" task 'epic: ""'; G Quoted
eq "quoted-empty exits 3" "$RC" 3; has "quoted-empty names field" "$ERR" "'epic' is empty"
task "$SB/02_Tasks/P/Ph.md" task "epic: {{epic}}"; G Ph
eq "placeholder exits 3" "$RC" 3; has "placeholder named" "$ERR" "placeholder"
printf 'no frontmatter\n' > "$SB/02_Tasks/P/NoFm.md"; G NoFm
eq "no frontmatter exits 3" "$RC" 3; has "no-frontmatter counts as missing" "$ERR" "'epic'"
task "$SB/02_Tasks/P/None.md" task "epic: none"; G None
eq "epic none accepted" "$RC" 0; has "OK printed" "$(cat "$TMP/o")" "CONTRACT: OK"
task "$SB/02_Tasks/P/Ok.md" task "epic: [[E1]]"; G Ok; eq "valid epic accepted" "$RC" 0
live_untouched; finish
