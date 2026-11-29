#!/usr/bin/env bash
# DoD 4: an epic name must match an existing epic task of the same project; none is always accepted.
. "$(dirname "$0")/_lib.sh"
SB="$TMP/sb"; mk_vault "$SB"
task "$SB/02_Tasks/P/E1.md" epic "epic: none"; task "$SB/02_Tasks/P/NotEpic.md" task "epic: none"
task "$SB/02_Tasks/Q/QEpic.md" epic "epic: none"
mkdir -p "$SB/99_Archive/P"; task "$SB/99_Archive/P/Old.md" epic "epic: none"
CT() { RC=0; (cd "$SB" && .scripts/create_task.sh --title "$1" --project P --priority low --source-persona Executioner --epic "$2" 2>"$TMP/e") >/dev/null || RC=$?; ERR="$(cat "$TMP/e")"; }
for v in NotEpic QEpic Old Missing "P/E1" "../Q/QEpic" "{{epic}}"; do
  CT "R $$ x" "$v"; eq "create_task refuses '$v'" "$RC" 3; has "'$v' names --epic" "$ERR" "--epic"
done
eq "no files created by refusals" "$(ls "$SB/02_Tasks/P" | sort | tr '\n' ' ')" "E1.md NotEpic.md "
CT Good1 E1; eq "create_task accepts same-project epic" "$RC" 0
CT Good2 none; eq "create_task accepts none" "$RC" 0
G() { RC=0; (cd "$SB" && .scripts/task_contract_check.sh --task-path "$SB/02_Tasks/P/$1.md") >/dev/null 2>"$TMP/e" || RC=$?; ERR="$(cat "$TMP/e")"; }
for pair in "NotEpic:NotEpic" "Cross:QEpic" "Arch:Old" "Ghost:Ghost"; do
  n="${pair%%:*}"; v="${pair##*:}"; task "$SB/02_Tasks/P/G_$n.md" task "epic: [[$v]]"; G "G_$n"
  eq "guard refuses '$v'" "$RC" 3; has "guard names epic for '$v'" "$ERR" "'epic'"; has "guard names value '$v'" "$ERR" "$v"
done
task "$SB/02_Tasks/P/G_ok.md" task "epic: [[E1|alias]]"; G G_ok; eq "guard accepts aliased same-project epic" "$RC" 0
task "$SB/02_Tasks/P/G_none.md" task "epic: none"; G G_none; eq "guard accepts none" "$RC" 0
task "$SB/02_Tasks/P/G_None.md" task "epic: None"; G G_None; eq "guard refuses capital None" "$RC" 3
live_untouched; finish
