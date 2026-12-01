#!/usr/bin/env bash
# DoD 3: tasks without the field fetch exactly as before. The new fetch and the pre-change fetch
# (git show of the pinned ref) are walked over the same fixtures and must agree at every step;
# no-dependency spellings of the field are equivalent to the field being absent.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

newsb new; newsb old red
mk() { # name status prio type [extra]
  local n="$1" st="$2" pr="$3" ty="$4"
  for SB in "$TMP/new" "$TMP/old"; do
    { printf -- '---\nstatus: %s\n' "$st"; [ -n "$pr" ] && printf 'priority: %s\n' "$pr"; printf 'type: %s\n---\n# %s\n' "$ty" "$n"; } > "$SB/02_Tasks/P/$n.md"
  done
}
bd() { for SB in "$TMP/new" "$TMP/old"; do board "$@"; done; }
cmp_step() { # label
  fetch "$TMP/new"; local o1="$OUT" r1="$RC"; fetch "$TMP/old"; local o2="$OUT" r2="$RC"
  eq "$1: stdout identical to pre-change" "$o1" "$o2"; eq "$1: rc identical to pre-change" "$r1" "$r2"
}
mk A todo medium task; mk B todo high task; mk C todo high task; mk D blocked high task; mk E deferred high task
mk F done high task; mk G todo critical epic; mk H todo low task; mk I todo "" task; mk J todo medium bug
bd G D E F A B C H I J
cmp_step "initial"
mk B in_progress high task; cmp_step "B started"
mk C blocked high task; cmp_step "C blocked"
mk A done medium task; mk H done low task; cmp_step "A,H done"
mk J done medium bug; mk I done "" task; cmp_step "only deferred/blocked/epic left"
mk C todo high task; mk E todo high task; cmp_step "C and E back to todo"
eq "sanity: final step returns the top-most high task" "$(fetch "$TMP/new"; echo "$OUT")" "E"

# missing board and unknown arg: exit 2 unchanged, nothing on stdout
for S in new old; do
  RC=0; "$TMP/$S/.scripts/fetch_next_task.sh" --project P --board "$TMP/$S/nope.md" >"$TMP/o" 2>/dev/null || RC=$?
  eq "missing board rc ($S)" "$RC" 2
  RC=0; "$TMP/$S/.scripts/fetch_next_task.sh" --project P --bogus >"$TMP/o" 2>/dev/null || RC=$?
  eq "unknown arg rc ($S)" "$RC" 2
  RC=0; "$TMP/$S/.scripts/fetch_next_task.sh" >"$TMP/o" 2>/dev/null || RC=$?
  eq "missing --project rc ($S)" "$RC" 2
done
RC=0; "$TMP/new/.scripts/fetch_next_task.sh" --help >"$TMP/h_new" 2>&1 || RC=$?; eq "--help rc" "$RC" 0
"$TMP/old/.scripts/fetch_next_task.sh" --help >"$TMP/h_old" 2>&1
cmp -s "$TMP/h_new" "$TMP/h_old" && ok "--help text unchanged" || bad "--help text changed"

# no-dependency spellings behave as if the field were absent
newsb nd
for fm in '' 'depends_on:' 'depends_on: []' 'depends_on: none' 'depends_on: [ ]' 'depends_on:   # nothing'; do
  dependent ${fm:+"$fm"}; returned "no-deps spelling '${fm:-<absent>}'"
done
# exact template line, trailing comment included
tl="$(grep '^depends_on:' "$VAULT/00_Templates/Task_Template.md" | head -1)"
[ -n "$tl" ] && ok "template line present" || bad "template line missing"
dependent "$tl"; returned "exact template line"
# the empty-field forms followed by another key do not swallow it
dependent 'depends_on:' 'files: [[Ghost]]'; returned "empty block does not read the next key as an item"
# a key that merely starts with depends_on is not the field
dependent 'depends_on_x: [Ghost]'; returned "depends_on_x is not depends_on"
dependent 'xdepends_on: [Ghost]'; returned "xdepends_on is not depends_on"
dependent '  depends_on: [Ghost]'; returned "indented depends_on is not a top-level field"

# existing vault forms (live tasks carry depends_on: [[X]] / blocks) with deps done are returned
newsb vf; dep 02_Tasks/P/Phase_C_Behavioral_Entropy.md done; dep 02_Tasks/P/DesignSystem_V26_Token_Foundation.md done
dependent 'depends_on: [[Phase_C_Behavioral_Entropy]]'; returned "live vault form: lone wiki-link"
dependent 'depends_on:' '  - [[DesignSystem_V26_Token_Foundation]]'; returned "live vault form: indented block"
finish
