#!/usr/bin/env bash
# DoD 2: dispatch_baseline.sh records, per run and task, the HEAD sha and every path already dirty or untracked.
. "$(dirname "$0")/_lib.sh"
V="$TMP/vault"; mkvault "$V"; R="$TMP/repo"; mkrepo "$R"
printf '*.log\n' > "$R/.gitignore"; printf 'a\n' > "$R/a.txt"; printf 'b\n' > "$R/b.txt"; printf 'r\n' > "$R/old name.txt"
commit_all "$R" base
HEAD="$(gitc "$R" rev-parse HEAD)"; TOP="$(cd "$R" && pwd -P)"
db() { RC=0; (cd "${CWD:-$R}" && "$V/.scripts/dispatch_baseline.sh" "$@") >"$TMP/o" 2>"$TMP/e" || RC=$?; OUT="$(cat "$TMP/o")"; ERR="$(cat "$TMP/e")"; }
BDIR="$V/04_Logs/Orchestrator/Baselines"
F="$BDIR/run-1/TaskA.baseline"

# clean repo first
db --run-id run-1 --task TaskA
eq "clean repo: exit 0" "$RC" 0
has "stdout names the file" "$OUT" "BASELINE=$F"
has "stdout has the head" "$OUT" "BASELINE_HEAD=$HEAD"
has "stdout has the dirty count 0" "$OUT" "BASELINE_DIRTY=0"
hasnt "first write has no NOTE" "$OUT" "existing baseline kept"
eq "clean repo: dirty_count 0" "$(sed -n 's/^dirty_count: //p' "$F")" 0
eq "clean repo: no dirty lines" "$(grep -c '^dirty: ' "$F")" 0

# dirty state: tracked edit, staged new file, untracked in nested new dir, rename, ignored file
printf 'edit\n' >> "$R/a.txt"
printf 's\n' > "$R/staged.txt"; gitc "$R" add staged.txt
mkdir -p "$R/n1/n2"; printf 'u\n' > "$R/n1/n2/u.txt"
gitc "$R" mv "old name.txt" "new name.txt"
printf 'ig\n' > "$R/x.log"
db --run-id run-1 --task "[[TaskB]]"
F2="$BDIR/run-1/TaskB.baseline"
eq "dirty repo: exit 0 ([[ ]] wrapper stripped)" "$RC" 0
eq "line 1 is the format header" "$(sed -n 1p "$F2")" "# dispatch_baseline v1"
eq "head equals git rev-parse HEAD" "$(sed -n 's/^head: //p' "$F2")" "$HEAD"
eq "repo is the canonical toplevel" "$(sed -n 's/^repo: //p' "$F2")" "$TOP"
eq "run_id recorded" "$(sed -n 's/^run_id: //p' "$F2")" run-1
eq "task recorded without brackets" "$(sed -n 's/^task: //p' "$F2")" TaskB
exp="$(printf '%s\n' a.txt staged.txt n1/n2/u.txt 'new name.txt' 'old name.txt' | LC_ALL=C sort)"
eq "dirty lines are exactly the expected set (rename origin and destination, no ignored file)" "$(sed -n 's/^dirty: //p' "$F2")" "$exp"
eq "dirty_count matches" "$(sed -n 's/^dirty_count: //p' "$F2")" 5
hasnt "ignored file not listed as dirty" "$(sed -n 's/^dirty: //p' "$F2")" "x.log"
eq "ignored file recorded in the ignored section" "$(sed -n 's/^ignored: //p' "$F2")" "x.log"
eq "ignored_count matches" "$(sed -n 's/^ignored_count: //p' "$F2")" 1
grep -Eq '^created_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$' "$F2" && ok "created_at is a UTC ISO stamp" || bad "created_at malformed"
eq "stdout dirty count" "$(printf '%s\n' "$OUT" | sed -n 's/^BASELINE_DIRTY=//p')" 5

# run from a subdirectory: same repo-relative paths
CWD="$R/n1/n2" db --run-id run-sub --task TaskB
eq "subdirectory run exits 0" "$RC" 0
eq "subdirectory run: same repo-relative dirty paths" "$(sed -n 's/^dirty: //p' "$BDIR/run-sub/TaskB.baseline")" "$exp"
eq "subdirectory run: same repo" "$(sed -n 's/^repo: //p' "$BDIR/run-sub/TaskB.baseline")" "$TOP"

# per run and task: separate files
db --run-id run-1 --task TaskC; db --run-id run-2 --task TaskB
for f in run-1/TaskA run-1/TaskB run-1/TaskC run-2/TaskB; do exists "separate baseline $f" "$BDIR/$f.baseline"; done
eq "run-2 file carries its own run id" "$(sed -n 's/^run_id: //p' "$BDIR/run-2/TaskB.baseline")" run-2

# write-once
cp "$F2" "$TMP/keep"
printf 'more\n' >> "$R/b.txt"; printf 'zzz\n' > "$R/late.txt"
db --run-id run-1 --task TaskB
eq "second call exits 0" "$RC" 0
has "second call prints NOTE" "$OUT" "NOTE: existing baseline kept"
has "second call echoes stored head" "$OUT" "BASELINE_HEAD=$HEAD"
has "second call echoes stored dirty count" "$OUT" "BASELINE_DIRTY=5"
cmp -s "$F2" "$TMP/keep" && ok "existing baseline byte-identical after second call" || bad "baseline rewritten"
ls -A "$BDIR/run-1" | grep -q '^\.' && bad "temp files left in baseline dir" || ok "no temp files left"

# refusals create no file
count() { find "$1" -type f 2>/dev/null | wc -l | tr -d ' '; }
n0="$(count "$BDIR")"
mkdir -p "$TMP/nogit"; CWD="$TMP/nogit" db --run-id run-9 --task T9
eq "outside a work tree exits 1" "$RC" 1
mkrepo "$TMP/unborn"; CWD="$TMP/unborn" db --run-id run-9 --task T9
eq "unborn HEAD exits 3" "$RC" 3
db --run-id run-9
eq "missing --task exits 3" "$RC" 3
db --task T9
eq "missing --run-id exits 3" "$RC" 3
db --run-id run-9 --task ..
eq "unsafe id '..' exits 3" "$RC" 3
nl="$TMP/nlrepo"; mkrepo "$nl"; printf 'x\n' > "$nl/f"; commit_all "$nl" c; printf 'u\n' > "$nl/$(printf 'bad\nname.txt')"
CWD="$nl" db --run-id run-9 --task T9
eq "untracked file with a newline in its name exits 3" "$RC" 3
cr="$TMP/crrepo"; mkrepo "$cr"; printf 'x\n' > "$cr/f"; commit_all "$cr" c; printf 'u\n' > "$cr/$(printf 'bad\rname.txt')"
CWD="$cr" db --run-id run-9 --task T9
eq "untracked file with a carriage return in its name exits 3" "$RC" 3
eq "no baseline file created by any refusal" "$(count "$BDIR")" "$n0"
ls "$BDIR" | grep -qx run-9 && bad "run-9 dir created by refusal" || ok "no run-9 directory"
# the script writes nothing into the repo
eq "repo work tree untouched by baseline (no new files)" "$(gitc "$R" status --porcelain --untracked-files=all | grep -c baseline)" 0
finish
