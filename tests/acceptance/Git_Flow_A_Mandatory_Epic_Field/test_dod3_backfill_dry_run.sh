#!/usr/bin/env bash
# DoD 3: backfill prints a proposal for every open task across projects and changes nothing without --confirm.
. "$(dirname "$0")/_lib.sh"
SB="$TMP/sb"; mk_vault "$SB"
task "$SB/02_Tasks/P/E1.md" epic ""
task "$SB/02_Tasks/P/Child.md" task "" "Part of [[E1]]; do it"
task "$SB/02_Tasks/P/Loose.md" task ""
task "$SB/02_Tasks/Q/Other.md" task "epic:" "Part of [[E1]]"
task "$SB/02_Tasks/Q/Done.md" task "epic: none"
task "$SB/02_Tasks/P/The \"Quoted\" Name.md" task ""
printf '# index\n' > "$SB/02_Tasks/Q/INDEX.md"
B() { (cd "$SB" && bash .scripts/backfill_epic_field.sh "$@") ; }
before="$(tree_sum "$SB")"
rc=0; out="$(B 2>"$TMP/e")" || rc=$?
eq "dry run exits 0" "$rc" 0
eq "tree unchanged by dry run" "$(tree_sum "$SB")" "$before"
for f in P/E1.md P/Child.md P/Loose.md Q/Other.md Q/Done.md 'P/The "Quoted" Name.md' Q/INDEX.md; do has "row for $f" "$out" "$f | "; done
has "child proposes its epic" "$(printf '%s\n' "$out" | grep 'P/Child.md')" "epic: [[E1]]"
has "cross-project ref gets none" "$(printf '%s\n' "$out" | grep 'Q/Other.md')" "epic: none"
has "non-task skipped" "$(printf '%s\n' "$out" | grep 'Q/INDEX.md')" "skip"
has "existing value kept" "$(printf '%s\n' "$out" | grep 'Q/Done.md')" "keep"
has "summary row" "$out" "TOTAL 7 files"
has "dry-run notice" "$out" "DRY RUN: no file changed"
rc=0; B --confirm >/dev/null 2>&1 || rc=$?; eq "--confirm without persona exits 3" "$rc" 3
eq "tree unchanged after refused confirm" "$(tree_sum "$SB")" "$before"
rc=0; B --confirm --source-persona Builder >/dev/null 2>&1 || rc=$?; eq "wrong persona exits 4" "$rc" 4
eq "tree unchanged after wrong persona" "$(tree_sum "$SB")" "$before"
rc=0; B --bogus >/dev/null 2>&1 || rc=$?; eq "unknown arg exits 3" "$rc" 3
# confirm in the sandbox only
rc=0; B --confirm --source-persona Executioner >/dev/null 2>&1 || rc=$?; eq "sandbox confirm exits 0" "$rc" 0
eq "child backfilled" "$(grep -c '^epic: \[\[E1\]\]$' "$SB/02_Tasks/P/Child.md")" 1
eq "loose backfilled none" "$(grep -c '^epic: none$' "$SB/02_Tasks/P/Loose.md")" 1
eq "non-task untouched" "$(cat "$SB/02_Tasks/Q/INDEX.md")" "# index"
after="$(tree_sum "$SB")"; B --confirm --source-persona Executioner >/dev/null 2>&1
eq "second confirm is a no-op" "$(tree_sum "$SB")" "$after"
for f in Child Loose; do
  (cd "$SB" && .scripts/task_contract_check.sh --task-path "$SB/02_Tasks/P/$f.md") >/dev/null 2>&1 && pass "$f passes guard after backfill" || fail "$f fails guard after backfill"
done
# live vault: dry run only
LB="$(live_sum)"; rc=0; (cd "$VAULT" && bash .scripts/backfill_epic_field.sh) >"$TMP/live" 2>&1 || rc=$?
eq "live dry run exits 0" "$rc" 0; has "live dry run says no change" "$(cat "$TMP/live")" "DRY RUN: no file changed"
eq "live tree unchanged by dry run" "$(live_sum)" "$LB"
live_untouched; finish
