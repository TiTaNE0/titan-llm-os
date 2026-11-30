#!/usr/bin/env bash
# DoD 2: entries whose task is still in 02_Tasks (blocked, delegated, todo) stay unchecked and unchanged;
# so does an entry whose archived task is not done, and a live entry whose reason mimics a stale triple.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
sandbox "$TMP/sb"
cp "$SB/Needs_Attention.md" "$TMP/before.md"
gw; sweep
eq "sweep calls all clean" "$SWEEP_BAD" 0
cp "$SB/Needs_Attention.md" "$TMP/after.md"
eq "line count unchanged by the sweep" "$(wc -l < "$TMP/after.md" | tr -d ' ')" "$(wc -l < "$TMP/before.md" | tr -d ' ')"
for t in "Live Blocked" "Live Delegated" "Live Todo" "Cancelled One"; do
  b="$(grep -F "[[$t]]" "$TMP/before.md" | grep '^- \[ \]')"; a="$(grep -F "[[$t]]" "$TMP/after.md" | grep '^- \[ \]')"
  [ -n "$b" ] && eq "entries of [[$t]] are byte-identical and unchecked" "$a" "$b" || fail "fixture lost [[$t]]"
done
eq "no live-task line carries a resolved field" "$(grep -F -e '[[Live ' "$TMP/after.md" | grep -c '| resolved: ')" 0
eq "pre-checked entry unchanged" "$(grep '^- \[x\] \[\[Done Pre\]\]' "$TMP/after.md")" "$(grep '^- \[x\] \[\[Done Pre\]\]' "$TMP/before.md")"
eq "pre-existing fixed_code resolution of Re Alpha unchanged" "$(grep '^- \[x\] \[\[Re Alpha\]\]' "$TMP/after.md" | head -1)" "$(grep '^- \[x\] \[\[Re Alpha\]\]' "$TMP/before.md")"
OPEN="$(printf '%s\n' "$GOUT" | grep '^OPEN')"
gw
OPEN="$(printf '%s\n' "$GOUT" | grep '^OPEN')"
eq "OPEN_REMAINING counts only the entries that must stay open" "$(kv OPEN_REMAINING)" 5
eq "OPEN lines classify live entries LIVE" "$(printf '%s\n' "$OPEN" | grep -c "^OPEN${TAB}LIVE${TAB}")" 4
eq "OPEN line classifies the cancelled-archive entry ARCHIVED_OTHER" "$(printf '%s\n' "$OPEN" | grep -c "^OPEN${TAB}ARCHIVED_OTHER${TAB}Cancelled One")" 1
# order of the remaining lines preserved
eq "relative order of unchanged lines preserved" \
  "$(grep -vF -e 'Done One' -e 'C1.2 Beta' "$TMP/after.md" | grep -v 'Re Alpha' | cut -c1-60 | tr '\n' '|')" \
  "$(grep -vF -e 'Done One' -e 'C1.2 Beta' "$TMP/before.md" | grep -v 'Re Alpha' | cut -c1-60 | tr '\n' '|')"
finish
