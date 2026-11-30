#!/usr/bin/env bash
# DoD 1: create_task refuses without an epic argument and writes the field; the template carries it.
. "$(dirname "$0")/_lib.sh"
SB="$TMP/sb"; mk_vault "$SB"; task "$SB/02_Tasks/P/E1.md" epic "epic: none"
CT() { (cd "$SB" && .scripts/create_task.sh --project P --priority low --source-persona Executioner "$@" 2>"$TMP/err"); }
rc=0; CT --title A1 >/dev/null || rc=$?
eq "missing --epic exits 3" "$rc" 3; has "stderr names --epic" "$(cat "$TMP/err")" "--epic"
[ ! -e "$SB/02_Tasks/P/A1.md" ] && pass "no file on refusal" || fail "file created on refusal"
rc=0; CT --title A2 --epic "" >/dev/null || rc=$?; eq "empty --epic exits 3" "$rc" 3
rc=0; CT --title A3 --epic none >/dev/null || rc=$?; eq "--epic none exits 0" "$rc" 0
eq "epic: none written" "$(grep -c '^epic: none$' "$SB/02_Tasks/P/A3.md")" 1
hasnt "no placeholder left" "$(cat "$SB/02_Tasks/P/A3.md")" "{{epic}}"
rc=0; CT --title A4 --epic "[[E1]]" >/dev/null || rc=$?; eq "--epic [[E1]] exits 0" "$rc" 0
eq "epic: [[E1]] written" "$(grep -c '^epic: \[\[E1\]\]$' "$SB/02_Tasks/P/A4.md")" 1
eq "template carries epic line after type" "$(awk 'NR>1&&/^---$/{exit} {print}' "$VAULT/00_Templates/Task_Template.md" | grep -A1 '^type:' | tail -1)" "epic: {{epic}}"
live_untouched; finish
