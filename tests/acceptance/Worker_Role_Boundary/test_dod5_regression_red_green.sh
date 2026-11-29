#!/usr/bin/env bash
# DoD 5: the 2026-11-29 replay (worker asks for full gateway + close) fails on pre-fix scripts, passes on fixed ones.
. "$(dirname "$0")/_lib.sh"
base=""
for c in $(git -C "$VAULT" log --reverse --format=%H -S'caller-role' -- .scripts/commit_task.sh); do base="$c~1"; break; done
if [ -z "$base" ]; then
  echo "SKIP: fix not yet committed; red proof uses live scripts reversed check" >&2
  # Pre-fix proxy: HEAD scripts (committed state) must lack the flag if the fix is uncommitted.
  base="HEAD"
fi
PRE="$TMP/prefix"; mkdir -p "$PRE"
for f in run_gateway commit_task integrate_task populate_summary set_task_status archive_file; do
  git -C "$VAULT" show "$base:.scripts/$f.sh" > "$PRE/$f.sh" 2>/dev/null || { fail "cannot read $f at $base"; finish; }
done
grep -l caller-role "$PRE"/*.sh >/dev/null 2>&1 && { fail "pre-fix base already has caller-role"; finish; }
# Build a sandbox from pre-fix copy: live scripts dir overlaid with pre-fix atoms.
cp -R "$VAULT/.scripts" "$TMP/overlay"; cp "$PRE"/*.sh "$TMP/overlay/"
SRC="$TMP/overlay" bash -c '
  export SCRIPTS_SRC="$SRC"; . "'"$(dirname "$0")"'/_lib.sh"
  n=0
  for a in $ATOMS; do atom "$a" builder; [ "$RC" -eq 4 ] || n=$((n+1)); done
  echo "UNREFUSED=$n"; [ "$n" -ge 5 ]' > "$TMP/red.out" 2>&1
red="$(grep -o 'UNREFUSED=[0-9]*' "$TMP/red.out" | head -1)"
case "$red" in UNREFUSED=[0-9]*) n="${red#UNREFUSED=}"; [ "$n" -ge 5 ] && pass "pre-fix: $n of 6 atoms let a builder through" || fail "pre-fix refused too many ($n): $(cat "$TMP/red.out")" ;; *) fail "red run produced no result: $(cat "$TMP/red.out")" ;; esac
n=0; for a in $ATOMS; do atom "$a" builder; [ "$RC" -eq 4 ] || n=$((n+1)); done
eq "fixed scripts: 0 atoms let a builder through" "$n" 0
finish
