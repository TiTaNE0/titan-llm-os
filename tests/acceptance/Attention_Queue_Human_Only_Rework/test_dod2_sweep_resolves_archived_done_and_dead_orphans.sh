#!/usr/bin/env bash
# DoD 2: the sweep resolves every open entry whose task is archived done and every open orphaned_lock
# entry whose task is no longer in_progress; it is idempotent and prints what it resolved.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
mkvault s; Q="$TMP/q.md"; main_fixture "$MV" "$Q"; cp "$Q" "$TMP/before.md"
tfp() { (cd "$MV" && find 02_Tasks 99_Archive -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
T0="$(tfp)"

out="$(sweep "$Q" 2>"$TMP/err")"; rc=$?; err="$(cat "$TMP/err")"
eq "sweep exits 0" "$rc" 0
eq "swept lines are exactly the expected set with the right rule" "$(printf '%s\n' "$out" | grep "^swept${TAB}" | cut -f2- | LC_ALL=C sort)" "$MAIN_EXPECT"
eq "summary line" "$(printf '%s\n' "$out" | tail -1)" "sweep: resolved=9 skipped=1 failed=0"
eq "stdout holds only swept lines plus the summary" "$(printf '%s\n' "$out" | grep -vc "^swept${TAB}")" 1
has "O4 (no task file) reported as skip task_not_found on stderr" "$err" "skip${TAB}O4${TAB}orphaned_lock${TAB}o4${TAB}task_not_found"

echo "-- queue effects"
eq "line count unchanged" "$(wc -l < "$Q")" "$(wc -l < "$TMP/before.md")"
resolved_lines="$(diff "$TMP/before.md" "$Q" | grep -c '^> ')"
eq "exactly nine lines changed" "$resolved_lines" 9
if diff "$TMP/before.md" "$Q" | grep '^< ' | grep -vq '^< - \[ \] \[\['; then fail "a non-entry line was rewritten"; else pass "only open entry lines were rewritten"; fi
# Every untouched line is byte-identical at the same position.
bad=0; n=0
while IFS= read -r l; do
  n=$((n+1)); new="$(sed -n "${n}p" "$Q")"
  case "$l" in
    *"[[A1]] | state: spec_gate"*"run_id: a1 "*|*"[[A1d]]"*|*"[[C1.2 Alpha - beta]]"*|*"[[HO]]"*|*"[[O1]]"*|*"[[O3]]"*|*"[[O5]]"*|*"[[O6]]"*)
      case "$new" in "- [x] "*"$(printf '%s' "${l#- \[ \] }")"*) : ;; *) bad=$((bad+1)); echo "not flipped intact: $new" >&2 ;; esac ;;
    *) [ "$new" = "$l" ] || { bad=$((bad+1)); echo "changed: [$l] -> [$new]" >&2; } ;;
  esac
done < "$TMP/before.md"
eq "untouched lines identical in place, flipped lines keep their original text" "$bad" 0
for t in "A2" "A3" "A4" "O2" "L1" "LD" "O4" "NoRun"; do
  has "$t stays open" "$(grep -F "[[$t]]" "$Q" | head -1)" "- [ ] [[$t]]"
done
eq "checked entry untouched" "$(grep -F 'run_id: chk ' "$Q")" "$(grep -F 'run_id: chk ' "$TMP/before.md")"
eq "unchecked line under ## Resolved untouched" "$(grep -F 'run_id: after ' "$Q")" "$(grep -F 'run_id: after ' "$TMP/before.md")"
eq "fake line above ## Open untouched" "$(grep -F 'run_id: hdr ' "$Q")" "$(grep -F 'run_id: hdr ' "$TMP/before.md")"
eq "malformed line untouched" "$(grep -F 'A1]] state: spec_gate malformed' "$Q")" "$(grep -F 'A1]] state: spec_gate malformed' "$TMP/before.md")"
eq "both identical duplicate lines were resolved" "$(grep -c '^- \[x\] \[\[A1d\]\]' "$Q")" 2
l="$(grep -F 'run_id: a1 ' "$Q")"
if printf '%s\n' "$l" | grep -Eq ' \| resolved: duplicate \| resolved_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z \| note: sweep: task archived as done$'; then pass "archived_done resolution fields and note"; else fail "archived_done tail: [$l]"; fi
l="$(grep -F 'run_id: o1 ' "$Q")"
if printf '%s\n' "$l" | grep -Eq ' \| resolved: duplicate \| resolved_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z \| note: sweep: orphaned_lock task no longer in_progress$'; then pass "orphan resolution fields and note"; else fail "orphan tail: [$l]"; fi
has "O3 (archived done orphan) carries the archived-done note" "$(grep -F 'run_id: o3 ' "$Q")" "note: sweep: task archived as done"
eq "task files untouched" "$(tfp)" "$T0"

echo "-- idempotent"
S1="$(sha_of "$Q")"
out="$(sweep "$Q" 2>"$TMP/err2")"; rc=$?
eq "second run exits 0" "$rc" 0
eq "second run reports nothing resolved" "$out" "sweep: resolved=0 skipped=1 failed=0"
eq "queue bytes unchanged by second run" "$(sha_of "$Q")" "$S1"
out="$(sweep "$Q" 2>&1)"; eq "third run same" "$out" "$(printf 'skip\tO4\torphaned_lock\to4\ttask_not_found\nsweep: resolved=0 skipped=1 failed=0')"

echo "-- an orphan whose task came back to in_progress after the entry was swept is not re-opened (checked stays checked)"
mk_task "$MV/02_Tasks/P/O1.md" in_progress
S1="$(sha_of "$Q")"; sweep "$Q" >/dev/null 2>&1; eq "no change" "$(sha_of "$Q")" "$S1"

echo "-- a live task that moves out of in_progress is swept on the next run (orphan rule follows current status)"
mk_task "$MV/02_Tasks/P/O2.md" blocked
out="$(sweep "$Q" 2>/dev/null)"
eq "O2 now swept" "$(printf '%s\n' "$out" | grep "^swept${TAB}" | cut -f2-)" "$(printf 'O2\torphaned_lock\to2\torphan_not_in_progress')"
eq "L1 close_gate with live in_progress still open (orphan rule is orphaned_lock only)" "$(grep -c '^- \[ \] \[\[L1\]\]' "$Q")" 1
mk_task "$MV/02_Tasks/P/L1.md" blocked
out="$(sweep "$Q" 2>/dev/null)"; eq "live non-in_progress close_gate is not swept (not archived done)" "$(printf '%s\n' "$out" | tail -1)" "sweep: resolved=0 skipped=1 failed=0"

echo "-- an archived task nested deeper and a live task with an in_progress copy elsewhere"
mkvault n; Q2="$TMP/q2.md"
mk_task "$MV/99_Archive/Tasks/2025/Deep/Q/Z9.md" done
mk_task "$MV/02_Tasks/P/Z8.md" in_progress; mk_task "$MV/99_Archive/Tasks/2026/P/Z8.md" done
cp "$VAULT/00_Templates/Needs_Attention_Template.md" "$Q2"
for t in Z9 Z8; do /bin/bash "$MV/.scripts/queue_attention.sh" --task "$t" --state close_gate --source orchestrator --run-id z --reason r --source-persona Executioner --queue-file "$Q2" >/dev/null; done
out="$(sweep "$Q2" 2>/dev/null)"
eq "deep archived done swept, live-wins duplicate kept" "$(printf '%s\n' "$out" | cut -f1-2 | tr '\n' ' ')" "swept	Z9 sweep: resolved=1 skipped=0 failed=0 "
finish
