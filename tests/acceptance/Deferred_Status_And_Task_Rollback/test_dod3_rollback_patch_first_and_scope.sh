#!/usr/bin/env bash
# DoD 3 + 5 (happy path): task_rollback.sh saves the full diff since the baseline as a patch FIRST, then reverts
# only what the task changed; baseline-dirty and pre-existing untracked paths stay byte-identical; the saved
# patch re-applies; a second run is a no-op. Only temp vaults and temp repos.
. "$(dirname "$0")/_lib.sh"
mkshims
new_scenario hp
# remote, to prove nothing is pushed
"$REAL_GIT" init -q --bare "$S/remote.git"; gitc "$R" remote add origin "$S/remote.git"
BR="$(gitc "$R" rev-parse --abbrev-ref HEAD)"; gitc "$R" push -q origin "$BR" 2>/dev/null
REMOTE_BEFORE="$(gitc "$S/remote.git" for-each-ref | shasum)"
REFS_BEFORE="$(gitc "$R" for-each-ref | shasum)"
cp "$R/d.txt" "$S/d.keep"; cp "$R/u_pre.txt" "$S/u.keep"; cp "$S/outside.txt" "$S/outside.keep"
mkdir -p "$S/log"

LOG_DIR="$S/log" FAULT="" rbs
eq "rollback exits 0" "$RC" 0
PATCH="$(patch_of)"
case "$PATCH" in "$PM"/*.patch) ok "ROLLBACK_PATCH is under <vault>/04_Logs/Postmortems/" ;; *) bad "patch path '$PATCH' not under $PM" ;; esac
exists "patch file exists" "$PATCH"
eq "stdout line 1 is ROLLBACK_PATCH" "$(sed -n 1p "$S/rb.out" | cut -d= -f1)" ROLLBACK_PATCH
eq "stdout line 2" "$(sed -n 2p "$S/rb.out")" "ROLLBACK_REVERTED=5"
eq "stdout line 3" "$(sed -n 3p "$S/rb.out")" "ROLLBACK_REMOVED=4"
has "KEPT line for d.txt" "$OUT" "KEPT: d.txt (dirty-at-baseline)"
has "KEPT line for u_pre.txt" "$OUT" "KEPT: u_pre.txt (dirty-at-baseline)"
eq "no stderr noise" "$ERR" ""

# ---- patch is saved BEFORE any revert step touches the tree ----
ncalls="$(ls "$S/log" | wc -l | tr -d ' ')"
[ "$ncalls" -ge 1 ] && ok "revert steps were observed ($ncalls)" || bad "no revert step observed by the shims"
allpre=1
for c in "$S/log"/call*; do
  [ -s "$c/patch" ] || { allpre=0; echo "  call $(cat "$c/what") had no complete patch yet" >&2; }
done
eq "a non-empty patch already existed at every revert/removal step" "$allpre" 1
cmp -s "$S/log/call0/patch" "$PATCH" && ok "the patch seen before the first revert equals the final patch" || bad "patch changed after the first revert step"
firstwhat="$(cat "$S/log/call0/what")"; ok "first revert action was: $firstwhat"
# the saved diff has the task's content, including untracked files and the deleted file
P="$(cat "$PATCH")"
for p in a.txt bin.dat c.txt "sp ace.txt" out.txt n.txt e.txt s.txt newdir/deep/x.txt; do has "patch names $p" "$P" "$p"; done
for p in d.txt u_pre.txt ig.log; do hasnt "patch omits $p" "$(grep '^diff --git' "$PATCH")" "$p"; done
has "patch carries untracked file content" "$P" "+n"
has "patch carries deleted file content" "$P" "-c0"
has "patch carries a binary patch for bin.dat" "$P" "GIT binary patch"
sed -n 1p "$PATCH" | grep -q '^# task_rollback patch' && ok "patch starts with the header comment" || bad "patch header missing"
has "header names the task" "$P" "# task: TaskX"
has "header names the run" "$P" "# run_id: run-1"
has "header names the baseline head" "$P" "# baseline_head: $BASE_HEAD"
has "header counts 9 paths" "$P" "# paths: 9"

# ---- what was reverted / removed / kept ----
printf 'a0\nline2\n' | cmp -s - "$R/a.txt" && ok "a.txt back at HEAD" || bad "a.txt not at HEAD"
for p in a.txt bin.dat c.txt "sp ace.txt" out.txt; do
  gitc "$R" diff --quiet HEAD -- "$p" && ok "$p equals HEAD (worktree and index)" || bad "$p differs from HEAD"
done
exists "c.txt restored" "$R/c.txt"
for p in n.txt e.txt s.txt newdir/deep/x.txt; do
  absent "$p removed from disk" "$R/$p"
  eq "$p not in index" "$(gitc "$R" ls-files -- "$p" | wc -l | tr -d ' ')" 0
done
cmp -s "$S/d.keep" "$R/d.txt" && ok "d.txt (dirty before dispatch) byte-identical" || bad "d.txt changed"
cmp -s "$S/u.keep" "$R/u_pre.txt" && ok "u_pre.txt (untracked before dispatch) byte-identical" || bad "u_pre.txt changed"
cmp -s "$S/pre/ig.log" "$R/ig.log" && ok "ignored file untouched" || bad "ig.log changed"
cmp -s "$S/outside.keep" "$S/outside.txt" && ok "file outside the repo untouched" || bad "outside file changed"
eq "HEAD unchanged" "$(gitc "$R" rev-parse HEAD)" "$BASE_HEAD"
eq "refs unchanged" "$(gitc "$R" for-each-ref | shasum)" "$REFS_BEFORE"
eq "no stash entries" "$(gitc "$R" stash list | wc -l | tr -d ' ')" 0
eq "remote refs unchanged (nothing pushed)" "$(gitc "$S/remote.git" for-each-ref | shasum)" "$REMOTE_BEFORE"
exp_status="$(printf '%s\n' ' M d.txt' '?? u_pre.txt' | LC_ALL=C sort)"
eq "work tree status shows only the baseline-dirty paths" "$(gitc "$R" status --porcelain --untracked-files=all | LC_ALL=C sort)" "$exp_status"
eq "exactly one patch in the postmortem dir" "$(ls -A "$PM" | wc -l | tr -d ' ')" 1
has "telemetry row for task_rollback" "$(cat "$V/04_Logs/Telemetry/"*.jsonl 2>/dev/null)" task_rollback
has "telemetry row says success" "$(grep task_rollback "$V/04_Logs/Telemetry/"*.jsonl | tail -1)" success

# ---- DoD 5: the saved patch re-applies ----
gitc "$R" apply --check "$PATCH" 2>"$S/chk.err" && ok "git apply --check on the rolled-back repo exits 0" || bad "apply --check failed: $(cat "$S/chk.err")"
(cd "$R" && "$REAL_GIT" apply "$PATCH") 2>"$S/ap.err" && ok "git apply succeeds" || bad "git apply failed: $(cat "$S/ap.err")"
for p in a.txt bin.dat "sp ace.txt" out.txt n.txt e.txt s.txt newdir/deep/x.txt; do
  cmp -s "$S/pre/$p" "$R/$p" && ok "re-applied $p equals its pre-rollback bytes" || bad "re-applied $p differs from pre-rollback"
done
absent "re-applied patch deletes c.txt again" "$R/c.txt"
cmp -s "$S/d.keep" "$R/d.txt" && ok "d.txt still byte-identical after re-apply" || bad "d.txt changed by re-apply"
# patch applies on the baseline commit itself, in a fresh clone
CL="$S/clone"; "$REAL_GIT" clone -q "$R" "$CL" 2>/dev/null; gitc "$CL" checkout -q "$BASE_HEAD" 2>/dev/null
gitc "$CL" apply --check "$PATCH" 2>"$S/cl.err" && ok "patch applies cleanly on a fresh clone at the baseline sha" || bad "clone apply --check failed: $(cat "$S/cl.err")"
(cd "$CL" && "$REAL_GIT" apply "$PATCH") && cmp -s "$S/pre/bin.dat" "$CL/bin.dat" && ok "binary content restored in the clone" || bad "clone binary differs"

# ---- idempotence: roll back again (undo the re-apply first, then run twice) ----
(cd "$R" && "$REAL_GIT" apply -R "$PATCH") 2>/dev/null
rb
eq "after undoing the re-apply, task state is gone: second rollback exits 0" "$RC" 0
eq "second rollback prints ROLLBACK_PATCH=none" "$(sed -n 1p "$S/rb.out")" "ROLLBACK_PATCH=none"
eq "second rollback reverts 0" "$(sed -n 2p "$S/rb.out")" "ROLLBACK_REVERTED=0"
eq "second rollback removes 0" "$(sed -n 3p "$S/rb.out")" "ROLLBACK_REMOVED=0"
eq "second rollback writes no new patch" "$(ls -A "$PM" | wc -l | tr -d ' ')" 1
cmp -s "$S/d.keep" "$R/d.txt" && ok "d.txt still byte-identical after the second run" || bad "d.txt changed"
finish
