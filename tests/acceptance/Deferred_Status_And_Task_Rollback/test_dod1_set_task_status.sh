#!/usr/bin/env bash
# DoD 1 (status): set_task_status.sh accepts in_progress->deferred and deferred->todo, refuses every other
# transition touching deferred (E3, file untouched), and leaves all pre-existing transitions as they were.
. "$(dirname "$0")/_lib.sh"
SV="$TMP/v"; mkvault "$SV"
OLD="$TMP/old_set_task_status.sh"; red_script set_task_status "$OLD" || finish
cp "$OLD" "$SV/.scripts/old_set_task_status.sh"
T="$SV/02_Tasks/P/T.md"
mk() { printf -- '---\nproject: [[P]]\nstatus: %s\ntype: task\n---\n# T\n\nstatus: in_progress is prose in the body\n' "$1" > "$T"; }
st() { (cd "$SV" && "$SV/.scripts/$1" --task-path "$T" --from-status "$2" --to-status "$3" --source-persona Executioner >/dev/null 2>"$TMP/err"); }

# in_progress -> deferred: exit 0, exactly the status line differs
mk in_progress; cp "$T" "$TMP/before"
rc=0; st set_task_status.sh in_progress deferred || rc=$?
eq "in_progress -> deferred exits 0" "$rc" 0
eq "frontmatter status is deferred" "$(awk '/^---$/{c++;next} c==1&&/^status:/{print;exit}' "$T")" "status: deferred"
eq "exactly one line differs" "$(diff "$TMP/before" "$T" | grep -c '^[<>]')" 2
hasnt "no in_progress_at stamped on deferral" "$(cat "$T")" "in_progress_at"
has "body prose untouched" "$(cat "$T")" "status: in_progress is prose in the body"

# deferred -> todo
rc=0; st set_task_status.sh deferred todo || rc=$?
eq "deferred -> todo exits 0" "$rc" 0
eq "frontmatter status is todo" "$(awk '/^---$/{c++;next} c==1&&/^status:/{print;exit}' "$T")" "status: todo"

# every other pair touching deferred is refused with E3 and the file is byte-identical
for pair in todo:deferred deferred:done deferred:in_progress blocked:deferred deferred:deferred delegated:deferred done:deferred deferred:blocked deferred:delegated; do
  f="${pair%%:*}"; t="${pair##*:}"
  mk "$f"; cp "$T" "$TMP/before"
  rc=0; st set_task_status.sh "$f" "$t" || rc=$?
  eq "refused $f -> $t exits 3" "$rc" 3
  cmp -s "$TMP/before" "$T" && ok "refused $f -> $t leaves file byte-identical" || bad "refused $f -> $t changed the file"
done

# RED control: the pre-change script cannot do in_progress -> deferred
mk in_progress
rc=0; st old_set_task_status.sh in_progress deferred || rc=$?
eq "RED: pre-change script exits 3 on in_progress -> deferred" "$rc" 3

# Regression: all pre-existing transitions (and error paths) behave exactly like the pre-change script.
norm() { grep -v '^in_progress_at:' "$1"; }
for f in todo in_progress done blocked delegated; do
  for t in todo in_progress done blocked delegated; do
    mk "$f"; rc_new=0; st set_task_status.sh "$f" "$t" || rc_new=$?; norm "$T" > "$TMP/new.out"
    mk "$f"; rc_old=0; st old_set_task_status.sh "$f" "$t" || rc_old=$?; norm "$T" > "$TMP/old.out"
    eq "unchanged exit $f -> $t" "$rc_new" "$rc_old"
    cmp -s "$TMP/new.out" "$TMP/old.out" && ok "unchanged result $f -> $t" || bad "result differs from pre-change for $f -> $t"
  done
done
for case in "bogus todo" "todo bogus" "todo in_progress"; do
  set -- $case
  mk todo
  rc_new=0; st set_task_status.sh "$1" "$2" || rc_new=$?; mk todo; rc_old=0; st old_set_task_status.sh "$1" "$2" || rc_old=$?
  eq "unchanged exit for ($1 -> $2) from todo file" "$rc_new" "$rc_old"
done
rc=0; (cd "$SV" && "$SV/.scripts/set_task_status.sh" --task-path "$T" --from-status todo --to-status in_progress --source-persona Architect >/dev/null 2>&1) || rc=$?
eq "wrong persona still exits 4" "$rc" 4
rc=0; (cd "$SV" && "$SV/.scripts/set_task_status.sh" --task-path "$TMP/nope.md" --from-status todo --to-status in_progress --source-persona Executioner >/dev/null 2>&1) || rc=$?
eq "missing task file still exits 1" "$rc" 1
# in_progress_at stamping still happens once on todo -> in_progress
mk todo; st set_task_status.sh todo in_progress; st set_task_status.sh in_progress blocked; st set_task_status.sh blocked todo; st set_task_status.sh todo in_progress
eq "in_progress_at stamped exactly once across repeated entries" "$(grep -c '^in_progress_at:' "$T")" 1
finish
