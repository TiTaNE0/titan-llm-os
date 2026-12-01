#!/usr/bin/env bash
# DoD 3: never deletes the current branch, a worktree branch, a branch outside orch/* and task/*, or any remote
# branch; never pushes; --dry-run changes nothing.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# every branch below is fully merged into main, so only the protections can keep it
R="$TMP/r"; mkrepo "$R"
for b in orch/cur orch/wt orch/free task/free feat/x orchestra/x tasks/x release/orch/x topic; do git -C "$R" branch "$b" main; done
git -C "$R" worktree add -q "$TMP/wt1" orch/wt
git -C "$R" checkout -q orch/cur
run --repo "$R"; eq "exit 0" "$RC" 0
has "current branch kept" "$OUT" "KEPT orch/cur $(tip "$R" orch/cur) (current branch)"
has "worktree branch kept with path" "$OUT" "KEPT orch/wt $(tip "$R" orch/wt) (checked out in worktree $TMP/wt1)"
for b in feat/x orchestra/x tasks/x release/orch/x topic; do
  has "outside prefix kept: $b" "$OUT" "KEPT $b $(tip "$R" "$b") (outside orch/* and task/*)"
done
has "free orch branch pruned" "$OUT" "PRUNED orch/free "; has "free task branch pruned" "$OUT" "PRUNED task/free "
eq "surviving branches" "$(branches "$R")" "feat/x main orch/cur orch/wt orchestra/x release/orch/x tasks/x topic "
eq "worktree still has its branch" "$(git -C "$TMP/wt1" symbolic-ref HEAD)" "refs/heads/orch/wt"
eq "current branch still checked out" "$(git -C "$R" symbolic-ref HEAD)" "refs/heads/orch/cur"

# --repo pointing at a linked worktree: the main worktree's branch is protected too
R2="$TMP/r2"; mkrepo "$R2"; git -C "$R2" branch orch/inmain main; git -C "$R2" branch orch/inlinked main; git -C "$R2" branch task/free main
git -C "$R2" checkout -q orch/inmain
git -C "$R2" worktree add -q "$TMP/wt2" orch/inlinked
run --repo "$TMP/wt2"; eq "linked worktree --repo exit 0" "$RC" 0
has "linked: own branch kept as current" "$OUT" "KEPT orch/inlinked $(tip "$R2" orch/inlinked) (current branch)"
has "linked: branch in main worktree kept" "$OUT" "KEPT orch/inmain $(tip "$R2" orch/inmain) (checked out in worktree $R2)"
has "linked: free branch pruned" "$OUT" "PRUNED task/free "

# a worktree whose directory was removed still protects its branch (prunable worktree entry)
R3="$TMP/r3"; mkrepo "$R3"; git -C "$R3" branch orch/gone main
git -C "$R3" worktree add -q "$TMP/wt3" orch/gone; rm -rf "$TMP/wt3"
run --repo "$R3"; has "missing-dir worktree branch kept" "$OUT" "KEPT orch/gone $(tip "$R3" orch/gone) (checked out in worktree"
eq "branch survives" "$(git -C "$R3" rev-parse --verify -q refs/heads/orch/gone)" "$(cat "$R3/.git/refs/heads/orch/gone" 2>/dev/null || git -C "$R3" rev-parse refs/heads/orch/gone)"

# detached HEAD: no current branch, merged branches still go, the detached commit stays
R4="$TMP/r4"; mkrepo "$R4"; git -C "$R4" branch orch/d main; git -C "$R4" checkout -q --detach main
run --repo "$R4"; eq "detached exit 0" "$RC" 0; has "detached: pruned" "$OUT" "PRUNED orch/d "
eq "detached HEAD unchanged" "$(git -C "$R4" rev-parse HEAD)" "$(git -C "$R4" rev-parse main)"

# the prefix match is case-sensitive (skipped on a case-insensitive filesystem, where Orch/y is orch/y)
touch "$TMP/ci_a"
if [ ! -e "$TMP/CI_A" ]; then
  R7="$TMP/r7"; mkrepo "$R7"; git -C "$R7" branch Orch/y main; git -C "$R7" branch Task/y main
  run --repo "$R7"; has "Orch/y is outside" "$OUT" "KEPT Orch/y $(tip "$R7" Orch/y) (outside orch/* and task/*)"
  has "Task/y is outside" "$OUT" "KEPT Task/y $(tip "$R7" Task/y) (outside orch/* and task/*)"
else echo "skip: case-insensitive filesystem"; fi

# remotes: never deleted, never pushed, never fetched
O="$TMP/origin"; mkrepo "$O"; git -C "$O" branch orch/remote_merged main; git -C "$O" branch task/remote_merged2 main
C="$TMP/clone"; git clone -q "$O" "$C" 2>/dev/null
git -C "$C" branch --track orch/tracking origin/orch/remote_merged >/dev/null 2>&1
git -C "$C" branch orch/localmerged main
RB="$(git -C "$C" for-each-ref refs/remotes | cksum)"; OB="$(git -C "$O" for-each-ref | cksum)"
: > "$GITLOG"
run --repo "$C"; eq "clone exit 0" "$RC" 0
has "local tracking branch pruned" "$OUT" "PRUNED orch/tracking "
hasnt "no remote-tracking branch is listed" "$OUT" "origin/"
eq "remote-tracking refs untouched" "$(git -C "$C" for-each-ref refs/remotes | cksum)" "$RB"
eq "origin repo untouched" "$(git -C "$O" for-each-ref | cksum)" "$OB"
eq "no push/fetch/pull/remote/ls-remote in git calls" "$(grep -Ec '(^| )(push|fetch|pull|remote|ls-remote|clone)( |$)' "$GITLOG")" 0
has "git calls were logged (wrapper is live)" "$(cat "$GITLOG")" "update-ref --no-deref -d"

# a same-named tag and a same-named directory must not confuse or get deleted
R5="$TMP/r5"; mkrepo "$R5"; git -C "$R5" branch orch/tagged main; git -C "$R5" tag orch/tagged main
mkdir -p "$R5/orch"; echo f > "$R5/orch/tagged"
run --repo "$R5"; eq "tag/dir exit 0" "$RC" 0; has "tagged branch pruned" "$OUT" "PRUNED orch/tagged "
eq "tag survives" "$(git -C "$R5" tag -l orch/tagged)" "orch/tagged"; eq "worktree file survives" "$(cat "$R5/orch/tagged")" f

# dry-run changes nothing at all (refs, HEAD, worktrees, index/status, config) and issues no write command
R6="$TMP/r6"; mkrepo "$R6"
for b in orch/a orch/b task/c; do git -C "$R6" branch "$b" main; done; git -C "$R6" branch orch/cur main
mkbranch "$R6" task/unmerged; git -C "$R6" checkout -q orch/cur; echo dirty >> "$R6/f"; git -C "$R6" config branch.orch/a.remote origin
B4="$(state "$R6")"; : > "$GITLOG"
run --repo "$R6" --dry-run; eq "dry-run exit 0" "$RC" 0
eq "dry-run: nothing changed" "$(state "$R6")" "$B4"
eq "dry-run: no PRUNED line" "$(printf '%s\n' "$OUT" | grep -c '^PRUNED')" 0
eq "dry-run: three WOULD_PRUNE" "$(printf '%s\n' "$OUT" | grep -c '^WOULD_PRUNE')" 3
eq "dry-run: no write command issued" "$(grep -Ec '(^| )(branch -[dD]|branch --delete|update-ref|push|fetch|gc|prune|worktree (add|remove|prune)|checkout|reset|commit|config [^-]|tag|symbolic-ref [^-])' "$GITLOG")" 0
eq "dry-run: dirty file kept" "$(tail -1 "$R6/f")" dirty
# a real run leaves the worktree and the index alone as well
run --repo "$R6"; eq "real run exit 0" "$RC" 0
eq "real run: dirty file kept" "$(tail -1 "$R6/f")" dirty
eq "real run: status unchanged" "$(git -C "$R6" status --porcelain)" " M f"
eq "real run: no branch config left for a pruned branch" "$(git -C "$R6" config --get branch.orch/a.remote || echo none)" none

# live repo: a dry-run is allowed and must change nothing
LB="$(git -C "$VAULT" for-each-ref --format='%(refname) %(objectname)' | cksum)"; LH="$(git -C "$VAULT" rev-parse HEAD)"
run --repo "$VAULT" --dry-run; eq "live repo dry-run exit 0" "$RC" 0
hasnt "live repo dry-run did not delete" "$OUT" "PRUNED"
eq "live refs unchanged" "$(git -C "$VAULT" for-each-ref --format='%(refname) %(objectname)' | cksum)" "$LB"
eq "live HEAD unchanged" "$(git -C "$VAULT" rev-parse HEAD)" "$LH"
finish
