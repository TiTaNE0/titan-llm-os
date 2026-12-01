#!/usr/bin/env bash
# DoD 2 "through resolve_attention.sh": the sweep never writes the queue itself. A stub resolve that
# flips nothing leaves the queue bytes unchanged; a failing stub yields exit 1; each call is well formed.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

echo "-- recording stub that flips nothing and exits 0"
mkvault rec; Q="$TMP/q.md"; main_fixture "$MV" "$Q"; S0="$(sha_of "$Q")"
cat > "$MV/.scripts/resolve_attention.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS_LOG"
exit 0
STUB
chmod +x "$MV/.scripts/resolve_attention.sh"
export CALLS_LOG="$TMP/calls.log"; : > "$CALLS_LOG"
out="$(sweep "$Q" 2>/dev/null)"; rc=$?
eq "exit 0" "$rc" 0
eq "queue bytes unchanged: the sweep wrote nothing itself" "$(sha_of "$Q")" "$S0"
eq "queue dir holds no stray temp files" "$(ls -A "$(dirname "$Q")" | grep -c 'q.md')" 1
eq "one resolve call per expected entry" "$(wc -l < "$CALLS_LOG" | tr -d ' ')" 9
eq "swept lines match the calls one for one" "$(printf '%s\n' "$out" | grep -c "^swept${TAB}")" 9
nA=0; nB=0; okargs=0
while IFS= read -r c; do
  case "$c" in
    *"--resolution duplicate"*"--note sweep: task archived as done"*) nA=$((nA+1)) ;;
    *"--resolution duplicate"*"--note sweep: orphaned_lock task no longer in_progress"*) nB=$((nB+1)) ;;
  esac
  case "$c" in *"--source-persona Executioner"*"--queue-file $Q"*) okargs=$((okargs+1)) ;; esac
done < "$CALLS_LOG"
eq "six archived_done notes" "$nA" 6
eq "three orphan notes" "$nB" 3
eq "every call carries Executioner and the explicit --queue-file" "$okargs" 9
has "call for the human_only entry carries task, state and run id" "$(cat "$CALLS_LOG")" "--task HO --state human_only --run-id ho1 "
has "call for a spaced, dotted name" "$(cat "$CALLS_LOG")" "--task C1.2 Alpha - beta --state retries_exhausted --run-id c1 "
eq "A1d called twice" "$(grep -c -- '--task A1d ' "$CALLS_LOG")" 2
hasnt "no call for entries that must stay open" "$(cat "$CALLS_LOG")" "--task A2 "
hasnt "no call for the live-wins entry" "$(cat "$CALLS_LOG")" "--task A3 "

echo "-- RED control: a sweep that flips lines itself IS visible to the same sha check"
sed 's|^  "\$SCRIPT_DIR/resolve_attention.sh" "\${args\[@\]}" >/dev/null </dev/null \|\| rc=\$?|  sed -i.bak "s/^- \\[ \\] \\[\\[$task\\]\\]/- [x] [[$task]]/" "$QUEUE"; rc=0|' "$MV/.scripts/sweep_attention.sh" > "$TMP/mut.sh"
if cmp -s "$TMP/mut.sh" "$MV/.scripts/sweep_attention.sh"; then fail "RED mutation did not apply"; else
  cp "$TMP/mut.sh" "$MV/.scripts/sweep_attention.sh"; : > "$CALLS_LOG"
  sweep "$Q" >/dev/null 2>&1
  if [ "$(sha_of "$Q")" != "$S0" ]; then pass "mutated sweep changes the queue sha (the check can tell the difference)"; else fail "mutated sweep left the sha unchanged: check is blind"; fi
  eq "mutated sweep made no resolve calls" "$(wc -l < "$CALLS_LOG" | tr -d ' ')" 0
fi

echo "-- failing stub (exit 1, writes nothing)"
mkvault fl; Q="$TMP/qf.md"; main_fixture "$MV" "$Q"; S0="$(sha_of "$Q")"
printf '#!/usr/bin/env bash\nexit 1\n' > "$MV/.scripts/resolve_attention.sh"; chmod +x "$MV/.scripts/resolve_attention.sh"
out="$(sweep "$Q" 2>"$TMP/ferr")"; rc=$?
eq "sweep exits 1" "$rc" 1
has "stderr has failed lines" "$(cat "$TMP/ferr")" "failed${TAB}"
has "rc is reported" "$(cat "$TMP/ferr")" "rc=1"
eq "no swept lines" "$(printf '%s\n' "$out" | grep -c "^swept${TAB}")" 0
eq "summary counts failures and keeps going" "$(printf '%s\n' "$out" | tail -1)" "sweep: resolved=0 skipped=1 failed=9"
eq "queue bytes unchanged" "$(sha_of "$Q")" "$S0"

echo "-- real resolve end to end on the same fixture shape still works with a path containing a space"
mkvault real; Q="$TMP/qr.md"; main_fixture "$MV" "$Q"
case "$MV" in *" "*) pass "vault path contains a space" ;; *) fail "vault path has no space" ;; esac
sweep "$Q" >/dev/null 2>&1; eq "real sweep exit 0" "$?" 0
eq "nine resolved lines" "$(grep -c 'resolved: duplicate' "$Q")" 9
finish
