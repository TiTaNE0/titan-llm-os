#!/usr/bin/env bash
# DoD 1 (operator reading): the snapshot guard voids the answer (exit 9, no verdict line) on any change to the
# throwaway workspace or the caller's repo, and does NOT fire on an unchanged tree. The builder's gateway pins
# create-file, overwrite-tracked and shell-redirect; this adds commit, index-only, delete, edit of an
# untracked file, a write from a repo subdir guard, round 2, and the no-false-positive / no-side-effect side.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# voided <name> <side-effect snippet>: call must exit 9, print PEER_UNAVAILABLE, print no verdict, make 1 call
voided() {
  local c0; c0="$(calls)"
  FAKE_SIDE="$2" r1 "$1"
  eq "$1 rc 9" "$RC" 9
  has "$1 reason guard_tripped" "$OUT" "PEER_UNAVAILABLE reason=guard_tripped"
  hasnt "$1 no verdict line" "$OUT" "COUNCIL_VERDICT"
  eq "$1 agy was actually called" "$(( $(calls) - c0 ))" 1
  eq "$1 no leftovers" "$(leftovers)" ""
  has "$1 changed paths on stderr" "$ERR" "COUNCIL_CHANGED"
}

export G="$GUARD"
mkrepo "$GUARD"; voided commit_head 'git -C "$G" commit -q --allow-empty -m peer'

mkrepo "$GUARD"; voided index_only 'echo n > "$G/new_untracked.txt"; git -C "$G" add new_untracked.txt; rm -f "$G/new_untracked.txt"'
mkrepo "$GUARD"; voided delete_tracked 'rm -f "$G/tracked.txt"'
mkrepo "$GUARD"; echo keep > "$GUARD/pre_untracked.txt"
voided edit_untracked 'echo "a much longer replacement body" > "$G/pre_untracked.txt"'
mkrepo "$GUARD"; voided nested_dir 'mkdir -p "$G/a/b"; echo x > "$G/a/b/c.txt"'
mkrepo "$GUARD"; voided workspace_nested 'mkdir -p ./sub; echo x > ./sub/f'

# guard-dir given as a subdirectory still protects the whole work tree (resolved to the toplevel)
mkrepo "$GUARD"; mkdir -p "$GUARD/sub/dir"; git -C "$GUARD" add -A; git -C "$GUARD" commit -q --allow-empty -m s
GUARD_D="$GUARD/sub/dir" voided toplevel_scope 'echo x > "$G/outside_subdir.txt"'
unset GUARD_D

# round 2 is guarded as well
mkrepo "$GUARD"; c0="$(calls)"
FAKE_STDOUT="$(R2_OK ACCEPT)" FAKE_SIDE='echo x > "$G/r2_wrote.txt"' r2 round2_guard
eq "round 2 write rc 9" "$RC" 9; hasnt "round 2 write no verdict" "$OUT" "COUNCIL_VERDICT"

# a write that is gitignored is out of the guard's scope by design (so the vault's own lock/telemetry never trip it)
mkrepo "$GUARD"; echo 'ignored.log' > "$GUARD/.gitignore"; git -C "$GUARD" add .gitignore; git -C "$GUARD" commit -q -m ig
FAKE_SIDE='echo x > "$G/ignored.log"' r1 ignored_write
eq "gitignored write does not void (documented scope)" "$RC" 0

# no false positive: an unchanged tree passes, also when the caller's tree is already dirty before the call
mkrepo "$GUARD"; echo "dirty edit" >> "$GUARD/tracked.txt"; echo u > "$GUARD/untracked_before.txt"; git -C "$GUARD" add tracked.txt
echo "more" >> "$GUARD/tracked.txt"
IDX0="$(shasum < "$GUARD/.git/index")"
ST0="$({ git -C "$GUARD" status --porcelain=v1 --untracked-files=all; git -C "$GUARD" rev-parse HEAD; shasum < "$GUARD/tracked.txt"; } 2>&1)"
r1 dirty_ok
eq "pre-dirty tree, peer silent: rc 0" "$RC" 0
has "pre-dirty tree: verdict printed" "$OUT" "COUNCIL_VERDICT=AGREE"
eq "atom left the caller's tree state unchanged" "$({ git -C "$GUARD" status --porcelain=v1 --untracked-files=all; git -C "$GUARD" rev-parse HEAD; shasum < "$GUARD/tracked.txt"; } 2>&1)" "$ST0"
eq "atom did not rewrite the caller's index (no lock refresh)" "$(shasum < "$GUARD/.git/index")" "$IDX0"

# the peer's cwd is a throwaway, empty directory outside any git work tree and outside the guard dir
mkrepo "$GUARD"; r1 cwd_check; eq "cwd_check rc" "$RC" 0
PW="$(cat "$TMP/pwd.last")"
eq "peer cwd is not inside a git work tree" "$(cd "$PW" 2>/dev/null && git rev-parse --is-inside-work-tree 2>/dev/null || echo no)" no
case "$PW/" in "$GUARD/"*) bad "peer cwd is inside the guard dir ($PW)" ;; *) ok "peer cwd is outside the guard dir" ;; esac
eq "peer cwd was empty at start" "$(awk '/^LS=/{l=$0} END{print l}' "$TMP/agy.log")" "LS="
[ ! -e "$PW" ] && ok "workspace removed after the call" || bad "workspace $PW left behind"

# a workspace that would land inside a git repo is refused, never used (exit 8, no call)
mkrepo "$TMP/repo_tmp"; mkdir -p "$TMP/repo_tmp/t"; c0="$(calls)"
TMPDIR_OVERRIDE="$TMP/repo_tmp/t" r1 ws_in_repo
eq "workspace inside a git repo: rc 8" "$RC" 8; has "reason workspace_in_repo" "$OUT" "reason=workspace_in_repo"
eq "workspace inside a git repo: no agy call" "$(calls)" "$c0"
finish
