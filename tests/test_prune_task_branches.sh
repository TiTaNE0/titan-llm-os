#!/usr/bin/env bash
# test_prune_task_branches.sh
#
# Gateway test for .scripts/prune_task_branches.sh. Every repository is a mktemp repo; the
# vault repository and any real project repository are never passed to the atom.
# Green means exit 0, no FAIL: line, last line SMOKE: OK.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PRUNE="$REPO_ROOT/.scripts/prune_task_branches.sh"

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR FAKE_GIT_FAIL_DELETE FAKE_RACE_REF FAKE_RACE_SHA FAKE_RACE_AT FAKE_SYMREF_AT_DELETE FAKE_WT_ADD_BRANCH FAKE_WT_ADD_PATH
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=T GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=T GIT_COMMITTER_EMAIL=t@example.com

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
eq()   { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }
pass() { echo "ok: $1"; }

REAL_GIT="$(command -v git)"
export REAL_GIT TMP
mkdir -p "$TMP/bin"
: > "$TMP/git_calls.log"
cat > "$TMP/bin/git" <<'EOF'
#!/bin/bash
for a in "$@"; do printf '%s\n' "$a"; done >> "$TMP/git_calls.log"
has_ur=0; has_d=0
for a in "$@"; do
  [ "$a" = update-ref ] && has_ur=1
  [ "$a" = -d ] && has_d=1
done
has_ud=0; if [ "$has_ur" = 1 ] && [ "$has_d" = 1 ]; then has_ud=1; fi
if [ -n "${FAKE_GIT_FAIL_DELETE:-}" ] && [ "$has_ud" = 1 ]; then
  echo "fatal: simulated delete failure" >&2
  exit 128
fi
# FAKE_SYMREF_AT_DELETE=<ref>:<target>: at the delete call the branch is swapped for a symbolic ref.
if [ -n "${FAKE_SYMREF_AT_DELETE:-}" ] && [ "$has_ud" = 1 ]; then
  for a in "$@"; do
    if [ "$a" = "${FAKE_SYMREF_AT_DELETE%%:*}" ]; then
      echo fired >> "$TMP/symref_fired.log"
      "$REAL_GIT" symbolic-ref "${FAKE_SYMREF_AT_DELETE%%:*}" "${FAKE_SYMREF_AT_DELETE#*:}"
      break
    fi
  done
fi
# FAKE_RACE_AT=reread fires at the pre-delete tip re-read, =delete at the update-ref -d call itself.
if [ -n "${FAKE_RACE_REF:-}" ]; then
  for a in "$@"; do
    if { [ "${FAKE_RACE_AT:-reread}" = reread ] && [ "$a" = "${FAKE_RACE_REF}^{commit}" ]; } \
       || { [ "${FAKE_RACE_AT:-reread}" = delete ] && [ "$has_ud" = 1 ] && [ "$a" = "$FAKE_RACE_REF" ]; }; then
      echo fired >> "$TMP/race_fired.log"
      "$REAL_GIT" update-ref "$FAKE_RACE_REF" "$FAKE_RACE_SHA"
      break
    fi
  done
fi
# FAKE_WT_ADD_BRANCH: the second `worktree list` call (the pre-delete re-check) first checks the branch out.
if [ -n "${FAKE_WT_ADD_BRANCH:-}" ] && [ "${1:-}" = worktree ] && [ "${2:-}" = list ]; then
  echo x >> "$TMP/wt_list_calls.log"
  if [ "$(wc -l < "$TMP/wt_list_calls.log" | tr -d ' ')" = 2 ]; then
    "$REAL_GIT" worktree add -q "$FAKE_WT_ADD_PATH" "$FAKE_WT_ADD_BRANCH"
  fi
fi
exec "$REAL_GIT" "$@"
EOF
chmod +x "$TMP/bin/git"
export PATH="$TMP/bin:$PATH"
: > "$TMP/race_fired.log"
: > "$TMP/symref_fired.log"
: > "$TMP/wt_list_calls.log"

# --- repo helpers (sha results go to the global SHA so the counter survives) -----------------
SEQ=0
LAND_BASE=main
RC=0

new_repo() { # new_repo <name> [initial-branch]; sets R
  R="$TMP/$1"
  git init -q "$R"
  git -C "$R" symbolic-ref HEAD "refs/heads/${2:-main}"
  git -C "$R" commit -q --allow-empty -m init
  LAND_BASE="${2:-main}"
}
tip() { git -C "$1" rev-parse "refs/heads/$2"; }
mkc_file() { # mkc_file <repo> <parent> <file> <content>: commit with a tree that differs from the parent's; sets SHA
  local blob tree
  blob="$(printf '%s\n' "$4" | git -C "$1" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\t%s\n' "$blob" "$3" | git -C "$1" mktree)"
  SEQ=$((SEQ + 1))
  SHA="$(git -C "$1" commit-tree "$tree" -p "$2" -m "f$SEQ: $4")"
}
mkc() { SEQ=$((SEQ + 1)); SHA="$(git -C "$1" commit-tree "$2^{tree}" -p "$2" -m "c$SEQ: $3")"; }
new_branch() { git -C "$1" update-ref "refs/heads/$2" "${3:-$(tip "$1" "$LAND_BASE")}"; }
add_commit() { # add_commit <repo> <branch> <msg>: new commit on the branch tip; sets SHA
  git -C "$1" rev-parse -q --verify "refs/heads/$2" >/dev/null || new_branch "$1" "$2"
  mkc "$1" "$(tip "$1" "$2")" "$3"
  git -C "$1" update-ref "refs/heads/$2" "$SHA"
}
ff_base() { git -C "$1" update-ref "refs/heads/$LAND_BASE" "$2"; }
land_raw() { # land_raw <repo> <message> <treeish>: commit on the base tip; sets SHA
  local base; base="$(tip "$1" "$LAND_BASE")"
  SEQ=$((SEQ + 1))
  SHA="$(git -C "$1" commit-tree "$3^{tree}" -p "$base" -m "land $SEQ: $2")"
  git -C "$1" update-ref "refs/heads/$LAND_BASE" "$SHA"
}
squash() { # squash <repo> <tip> <trailer-branch> [body]: the gf_land shape; sets SHA
  local body="${4:-landed work}" msg
  msg="$(printf 'Task: squash\n\n%s\n\nTask-Branch: %s\nTask-Commit: %s' "$body" "$3" "$2")"
  land_raw "$1" "$msg" "$2"
}
snap() {
  (cd "$1/.git" && find . -type f | LC_ALL=C sort | xargs cksum)
  git -C "$1" for-each-ref --format='%(refname) %(objectname)'
}

# --- run helpers ------------------------------------------------------------------------------
run_raw() { RC=0; (cd "$TMP" && /bin/bash "$PRUNE" "$@") > "$TMP/out" 2> "$TMP/err" || RC=$?; }
run_p() { local repo="$1"; shift; run_raw --repo "$repo" "$@"; }
run_closed() { RC=0; (cd "$TMP" && /bin/bash "$PRUNE" "$@" >&-) 2> "$TMP/err" || RC=$?; : > "$TMP/out"; }
run_deadpipe() { RC=0; (cd "$TMP" && /bin/bash "$PRUNE" "$@" 2> "$TMP/err" | (exec 0<&-; exit 0)) || RC=$?; : > "$TMP/out"; }
has()  { grep -Fxq -- "$1" "$TMP/out" || fail "stdout lacks '$1' (got: $(tr '\n' '|' < "$TMP/out"); stderr: $(cat "$TMP/err"))"; }
ok0()  { eq "$RC" "0" "$1: exit code ($(cat "$TMP/err"))"; eq "$(wc -c < "$TMP/err" | tr -d ' ')" "0" "$1: stderr empty"; }
one_err() { # one_err <rc> <label>
  eq "$RC" "$1" "$2: exit code"
  eq "$(wc -l < "$TMP/err" | tr -d ' ')" "1" "$2: exactly one stderr line"
  grep -q "^E$1:" "$TMP/err" || fail "$2: stderr not E$1: ($(cat "$TMP/err"))"
  if [[ "$1" != "2" ]]; then [[ ! -s "$TMP/out" ]] || fail "$2: stdout must be empty"; fi
}
gone() { ! git -C "$1" rev-parse -q --verify "refs/heads/$2" >/dev/null 2>&1 || fail "$3: refs/heads/$2 should be gone"; }
kept() { eq "$(tip "$1" "$2")" "$3" "$4: refs/heads/$2 must keep its sha"; }
contract() { # contract <expected-line-count>
  eq "$(wc -l < "$TMP/out" | tr -d ' ')" "$1" "output has one line per branch"
  eq "$(grep -Evc '^(PRUNED|WOULD_PRUNE|KEPT) [^ ]+ [0-9a-f]{40} \(.+\)$' "$TMP/out" || true)" "0" "every line matches the output contract"
}
nbranches() { git -C "$1" for-each-ref refs/heads | wc -l | tr -d ' '; }

# --- T1 merged --------------------------------------------------------------------------------
new_repo t1
add_commit "$R" task/merged "work"; M1="$SHA"
add_commit "$R" orch/run-1/slug "chain work"; M2="$SHA"
ff_base "$R" "$M1"
land_raw "$R" "second" "$M1"
git -C "$R" update-ref refs/heads/orch/run-1/slug "$M2"
ff_base "$R" "$(git -C "$R" commit-tree "$M2^{tree}" -p "$SHA" -p "$M2" -m "merge chain")"
add_commit "$R" task/open "unintegrated"; OPEN="$SHA"
N="$(nbranches "$R")"
run_p "$R"
ok0 "T1"
has "PRUNED task/merged $M1 (merged into main)"
has "PRUNED orch/run-1/slug $M2 (merged into main)"
has "KEPT task/open $OPEN (not integrated into main)"
has "KEPT main $(tip "$R" main) (base branch)"
gone "$R" task/merged "T1"; gone "$R" orch/run-1/slug "T1"
kept "$R" task/open "$OPEN" "T3"
contract "$N"
restored="$(grep '^PRUNED task/merged ' "$TMP/out" | cut -d' ' -f3)"
git -C "$R" branch task/merged "$restored"
eq "$(tip "$R" task/merged)" "$M1" "T1: restored branch sits on the original sha"
pass "T1 merged, T3 unintegrated, T21 contract"

# --- T2 squash with trailer, T2b second parent, T2c verbatim bodies ---------------------------
new_repo t2
add_commit "$R" task/sq "sq work"; SQ="$SHA"
squash "$R" "$SQ" task/sq; LAND="$SHA"
run_p "$R"; ok0 "T2"
has "PRUNED task/sq $SQ (squash-integrated into main as $(git -C "$R" rev-parse --short "$LAND"))"
gone "$R" task/sq "T2"
pass "T2 squash-integrated with trailer"

new_repo t2b
add_commit "$R" task/sq2 "sq2 work"; SQ="$SHA"
BASE0="$(tip "$R" main)"
mkc "$R" "$BASE0" "side"
SIDE_PARENT="$SHA"
LAND_BASE=main
msg="$(printf 'Task: squash\n\nlanded work\n\nTask-Branch: task/sq2\nTask-Commit: %s' "$SQ")"
SEQ=$((SEQ + 1))
SIDE="$(git -C "$R" commit-tree "$SQ^{tree}" -p "$SIDE_PARENT" -m "side $SEQ: $msg")"
MERGE="$(git -C "$R" commit-tree "$SIDE^{tree}" -p "$BASE0" -p "$SIDE" -m "Merge side")"
ff_base "$R" "$MERGE"
eq "$(git -C "$R" log --first-parent --format=%H --grep="Task-Commit: $SQ" main | wc -l | tr -d ' ')" "0" "T2b fixture: first-parent walk cannot see the squash commit"
run_p "$R"; ok0 "T2b"
has "PRUNED task/sq2 $SQ (squash-integrated into main as $(git -C "$R" rev-parse --short "$SIDE"))"
pass "T2b squash commit behind the second parent"

new_repo t2c
add_commit "$R" task/divider "divider work"; DV="$SHA"
add_commit "$R" task/trailerish "trailerish work"; TR="$SHA"
add_commit "$R" task/unrelated "unrelated work"; UN="$SHA"
body_a="$(printf 'copied message\n--- notes\nmore text\n\nfurther paragraph')"
squash "$R" "$DV" task/divider "$body_a"; LAND_A="$SHA"
landed_body="$(git -C "$R" show -s --format=%B "$LAND_A")"
default_parse="$(printf '%s\n' "$landed_body" | git interpret-trailers --parse)"
if printf '%s\n' "$default_parse" | grep -Fxq "Task-Commit: $DV"; then
  fail "T2c(a) fixture: default trailer parsing must be cut off by the divider line"
fi
printf '%s\n' "$landed_body" | git interpret-trailers --parse --no-divider | grep -Fxq "Task-Commit: $DV" \
  || fail "T2c(a) fixture: --no-divider must reach the trailer block"
body_b="$(printf 'Fixes: x\nTask-Commit: %s\nTask-Branch: task/unrelated\n\nprose after the pair' "$UN")"
squash "$R" "$TR" task/trailerish "$body_b"; LAND_B="$SHA"
run_p "$R"; ok0 "T2c"
has "PRUNED task/divider $DV (squash-integrated into main as $(git -C "$R" rev-parse --short "$LAND_A"))"
has "PRUNED task/trailerish $TR (squash-integrated into main as $(git -C "$R" rev-parse --short "$LAND_B"))"
has "KEPT task/unrelated $UN (not integrated into main)"
pass "T2c divider line and trailer-like text in landed bodies"

# --- T4 reused slug, name mismatch, trailer outside block, trailer on unmerged side -----------
new_repo t4
add_commit "$R" task/reuse "first life"; T1="$SHA"
squash "$R" "$T1" task/reuse
git -C "$R" update-ref -d refs/heads/task/reuse
new_branch "$R" task/reuse
add_commit "$R" task/reuse "second life"; T2="$SHA"
add_commit "$R" task/other "other work"; OT="$SHA"
squash "$R" "$OT" task/someone-else
add_commit "$R" task/c "c work"; CT="$SHA"
land_raw "$R" "$(printf 'Task: odd\n\nTask-Branch: task/c\nTask-Commit: %s\n\nprose after the pair' "$CT")" "$CT"
add_commit "$R" task/d "d work"; DT="$SHA"
mkc "$R" "$(tip "$R" main)" "$(printf 'side\n\nTask-Branch: task/d\nTask-Commit: %s' "$DT")"
git -C "$R" update-ref refs/heads/side/unmerged "$SHA"
run_p "$R"; ok0 "T4"
has "KEPT task/reuse $T2 (not integrated into main)"
has "KEPT task/other $OT (not integrated into main)"
has "KEPT task/c $CT (not integrated into main)"
has "KEPT task/d $DT (not integrated into main)"
kept "$R" task/reuse "$T2" "T4"
pass "T4 reused slug, T4b name mismatch, T4c pair outside trailer block, T4d unmerged side"

# --- T5 current branch ------------------------------------------------------------------------
new_repo t5
new_branch "$R" task/cur; new_branch "$R" task/free
CUR="$(tip "$R" task/cur)"
add_commit "$R" main "advance"
git -C "$R" symbolic-ref HEAD refs/heads/task/cur
N="$(nbranches "$R")"
run_p "$R"; ok0 "T5"
has "KEPT task/cur $CUR (current branch)"
has "PRUNED task/free $CUR (merged into main)"
gone "$R" task/free "T5"
contract "$N"
pass "T5 current branch"

# --- T6 worktrees -----------------------------------------------------------------------------
new_repo t6
new_branch "$R" task/wt; new_branch "$R" task/wt2; new_branch "$R" task/plain
W="$(tip "$R" task/wt)"
add_commit "$R" main "advance"
git -C "$R" worktree add -q "$TMP/wt" task/wt
git -C "$R" worktree add -q "$TMP/wt2" task/wt2
rm -rf "$TMP/wt2"
run_p "$R"; ok0 "T6"
has "KEPT task/wt $W (checked out in worktree $TMP/wt)"
has "KEPT task/wt2 $W (checked out in worktree $TMP/wt2)"
has "PRUNED task/plain $W (merged into main)"
pass "T6 worktree branches, including a removed worktree directory"

# --- T7 outside prefixes, T8 base inside the prefix -------------------------------------------
new_repo t7
for b in feat/done orchestra/x tasks/x develop; do new_branch "$R" "$b"; done
W="$(tip "$R" develop)"
add_commit "$R" main "advance"
before="$(git -C "$R" for-each-ref --format='%(refname) %(objectname)')"
run_p "$R"; ok0 "T7"
for b in feat/done orchestra/x tasks/x develop; do has "KEPT $b $W (outside orch/* and task/*)"; done
eq "$(git -C "$R" for-each-ref --format='%(refname) %(objectname)')" "$before" "T7 refs unchanged"
pass "T7 branches outside orch/* and task/*"

new_repo t8
new_branch "$R" task/pre
add_commit "$R" task/integ "integrated work"; IT="$SHA"
PRE="$(tip "$R" task/pre)"
run_p "$R" --base task/integ; ok0 "T8"
has "KEPT task/integ $IT (base branch)"
has "PRUNED task/pre $PRE (merged into task/integ)"
pass "T8 base inside the prefix"

# --- T9 dry-run -------------------------------------------------------------------------------
new_repo t9
add_commit "$R" task/dm "merged work"; DM="$SHA"
add_commit "$R" task/ds "squash work"; DS="$SHA"
ff_base "$R" "$DM"
squash "$R" "$DS" task/ds; LAND="$SHA"
before="$(snap "$R")"
run_p "$R" --dry-run; ok0 "T9 dry-run"
has "WOULD_PRUNE task/dm $DM (merged into main)"
has "WOULD_PRUNE task/ds $DS (squash-integrated into main as $(git -C "$R" rev-parse --short "$LAND"))"
eq "$(snap "$R")" "$before" "T9: dry-run leaves every ref and .git file unchanged"
run_p "$R"; ok0 "T9 real run"
has "PRUNED task/dm $DM (merged into main)"
has "PRUNED task/ds $DS (squash-integrated into main as $(git -C "$R" rev-parse --short "$LAND"))"
[[ "$(snap "$R")" != "$before" ]] || fail "T9 RED control: the real run must change the repository"
pass "T9 dry-run changes nothing, real run does"

# --- T10 remote, default via origin/HEAD, no push ---------------------------------------------
ORIG="$TMP/origin.git"
git init -q --bare "$ORIG"
git -C "$ORIG" symbolic-ref HEAD refs/heads/trunk
new_repo seed trunk
git -C "$R" push -q "$ORIG" trunk
git clone -q "$ORIG" "$TMP/clone"
R="$TMP/clone"; LAND_BASE=trunk
new_branch "$R" task/merged
M="$(tip "$R" task/merged)"
git -C "$R" push -q origin task/merged
add_commit "$R" trunk "advance"
origin_before="$(git -C "$ORIG" for-each-ref)"
: > "$TMP/git_calls.log"
run_p "$R"; ok0 "T10"
has "PRUNED task/merged $M (merged into trunk)"
gone "$R" task/merged "T10"
git -C "$R" rev-parse -q --verify refs/remotes/origin/task/merged >/dev/null || fail "T10: remote-tracking ref must survive"
eq "$(git -C "$ORIG" for-each-ref)" "$origin_before" "T10: origin untouched"
for w in push fetch pull ls-remote remote; do
  ! grep -Fxq "$w" "$TMP/git_calls.log" || fail "T10: git was called with '$w'"
done
pass "T10 remote refs and origin untouched, no push or fetch"
LAND_BASE=main

# --- T11 staging default ----------------------------------------------------------------------
new_repo t11
add_commit "$R" task/st "staging work"; ST="$SHA"
git -C "$R" update-ref refs/heads/staging "$ST"
cp -R "$R" "$TMP/t11b"
run_p "$R"; ok0 "T11"
has "PRUNED task/st $ST (merged into staging)"
run_p "$TMP/t11b" --base main; ok0 "T11 --base main"
has "KEPT task/st $ST (not integrated into main)"
pass "T11 staging is the default base, --base overrides"

# --- T12 / T13 refusals -----------------------------------------------------------------------
new_repo t12
add_commit "$R" task/x "work"
before="$(snap "$R")"
run_p "$R" --base nope; one_err 3 "T12 missing --base"
eq "$(snap "$R")" "$before" "T12 snapshot unchanged"
run_p "$R" --base ""; one_err 3 "T12 empty --base"
run_p "$R" --base; one_err 3 "T12 --base without value"
run_p "$R" --base origin/main; one_err 3 "T12 remote-style --base"
git init -q "$TMP/t12dev"
git -C "$TMP/t12dev" symbolic-ref HEAD refs/heads/dev
git -C "$TMP/t12dev" commit -q --allow-empty -m init
run_p "$TMP/t12dev"; one_err 3 "T12 no resolvable default base"
pass "T12 missing base"

run_raw --repo "$R" --bogus; one_err 3 "T13 unknown arg"
run_raw; one_err 3 "T13 missing --repo"
run_raw --repo; one_err 3 "T13 --repo without value"
mkdir "$TMP/not-a-repo"
run_p "$TMP/not-a-repo"; one_err 1 "T13 not a repo"
run_p "$TMP/does-not-exist"; one_err 1 "T13 missing path"
git init -q --bare "$TMP/bare.git"
run_p "$TMP/bare.git"; one_err 3 "T13 bare repo"
run_raw --help
eq "$RC" "0" "T13 --help exit"; grep -q '^Usage:' "$TMP/out" || fail "T13 --help prints usage on stdout"
pass "T13 argument and repo refusals"

# --- T14 odd names, tag, directory ------------------------------------------------------------
new_repo t14
mkdir -p "$R/task/README"; echo notes > "$R/task/README/notes.txt"
git -C "$R" add task/README/notes.txt
git -C "$R" commit -q -m "tracked dir"
for b in 'task/odd.name_with+chars@x' orch/run-2/deep/nested/slug task/tagged task/README; do new_branch "$R" "$b"; done
W="$(tip "$R" task/tagged)"
mkc "$R" "$W" "unintegrated tagged"
git -C "$R" tag -a -m "t" task/tagged "$SHA"
tag_before="$(git -C "$R" rev-parse refs/tags/task/tagged)"
run_p "$R"; ok0 "T14"
has "PRUNED task/odd.name_with+chars@x $W (merged into main)"
has "PRUNED orch/run-2/deep/nested/slug $W (merged into main)"
has "PRUNED task/tagged $W (merged into main)"
has "PRUNED task/README $W (merged into main)"
eq "$(git -C "$R" rev-parse refs/tags/task/tagged)" "$tag_before" "T14 tag object unchanged"
eq "$(cat "$R/task/README/notes.txt")" "notes" "T14 tracked file intact"
eq "$(git -C "$R" status --porcelain)" "" "T14 worktree clean"
pass "T14 odd names, same-named tag, same-named directory"

# --- T15 packed refs --------------------------------------------------------------------------
new_repo t15
new_branch "$R" task/pm; PM="$(tip "$R" task/pm)"
add_commit "$R" task/po "open work"; PO="$SHA"
git -C "$R" pack-refs --all
run_p "$R"; ok0 "T15"
has "PRUNED task/pm $PM (merged into main)"
has "KEPT task/po $PO (not integrated into main)"
gone "$R" task/pm "T15"
kept "$R" task/po "$PO" "T15"
pass "T15 packed refs"

# --- T16 detached HEAD ------------------------------------------------------------------------
new_repo t16
new_branch "$R" task/det; DET="$(tip "$R" task/det)"
add_commit "$R" main "advance"
git -C "$R" checkout -q --detach task/det
run_p "$R"; ok0 "T16"
has "PRUNED task/det $DET (merged into main)"
eq "$(git -C "$R" rev-parse HEAD)" "$DET" "T16 HEAD unchanged"
pass "T16 detached HEAD"

# --- T17 rebase or bisect in progress ---------------------------------------------------------
new_repo t17
new_branch "$R" task/m
add_commit "$R" main "advance"
mkdir -p "$R/.git/rebase-merge"; : > "$R/.git/rebase-merge/head-name"
before="$(snap "$R")"
run_p "$R"; one_err 3 "T17 rebase in main worktree"
eq "$(snap "$R")" "$before" "T17 snapshot unchanged"
rm -rf "$R/.git/rebase-merge"
git -C "$R" worktree add -q "$TMP/t17wt" -b wtbranch
wid="$(ls "$R/.git/worktrees")"
mkdir -p "$R/.git/worktrees/$wid/rebase-merge"
before="$(snap "$R")"
run_p "$R"; one_err 3 "T17 rebase in linked worktree"
eq "$(snap "$R")" "$before" "T17 linked snapshot unchanged"
rm -rf "$R/.git/worktrees/$wid/rebase-merge"
: > "$R/.git/BISECT_START"
run_p "$R"; one_err 3 "T17 bisect"
pass "T17 rebase and bisect refusals"

# --- T18 hooks disabled -----------------------------------------------------------------------
new_repo t18
new_branch "$R" task/h
add_commit "$R" main "advance"
printf '#!/bin/sh\ntouch "%s/hook_ran"\n' "$TMP" > "$R/.git/hooks/reference-transaction"
chmod +x "$R/.git/hooks/reference-transaction"
rm -f "$TMP/hook_ran"
run_p "$R"; ok0 "T18"
gone "$R" task/h "T18"
[[ ! -e "$TMP/hook_ran" ]] || fail "T18: reference-transaction hook ran during the prune"
git -C "$R" update-ref refs/heads/zzz "$(tip "$R" main)"
[[ -e "$TMP/hook_ran" ]] || fail "T18 RED control: the hook must fire for a direct update-ref"
pass "T18 hooks disabled"

# --- T19 tip race -----------------------------------------------------------------------------
new_repo t19
new_branch "$R" task/race; OLD="$(tip "$R" task/race)"
add_commit "$R" main "advance"
mkc "$R" "$OLD" "new unmerged tip"; NEW="$SHA"
export FAKE_RACE_REF=refs/heads/task/race FAKE_RACE_SHA="$NEW" FAKE_RACE_AT=reread
: > "$TMP/race_fired.log"
run_p "$R" --dry-run; ok0 "T19 dry-run"
has "WOULD_PRUNE task/race $OLD (merged into main)"
eq "$(wc -l < "$TMP/race_fired.log" | tr -d ' ')" "0" "T19 RED: classification never issues the hooked call"
eq "$(tip "$R" task/race)" "$OLD" "T19 dry-run leaves the ref"
run_p "$R"; ok0 "T19 re-read"
has "KEPT task/race $OLD (tip moved during run)"
eq "$(tip "$R" task/race)" "$NEW" "T19 ref keeps the moved tip"
eq "$(wc -l < "$TMP/race_fired.log" | tr -d ' ')" "1" "T19 hook fired exactly once"
eq "$(grep -c '^PRUNED task/race ' "$TMP/out" || true)" "0" "T19 re-read: no PRUNED line for a branch that moved before the delete"
eq "$(grep -c '^[A-Z_]* task/race ' "$TMP/out" || true)" "1" "T19 re-read: exactly one line for the branch"
unset FAKE_RACE_REF FAKE_RACE_SHA FAKE_RACE_AT
pass "T19 tip moved before the delete"

# the tip moves after the re-read, at the delete call itself: the compare-and-swap must refuse
new_repo t19b
new_branch "$R" task/race; OLD="$(tip "$R" task/race)"
add_commit "$R" main "advance"
mkc "$R" "$OLD" "new unmerged tip"; NEW="$SHA"
export FAKE_RACE_REF=refs/heads/task/race FAKE_RACE_SHA="$NEW" FAKE_RACE_AT=delete
: > "$TMP/race_fired.log"
run_p "$R" --dry-run; ok0 "T19b dry-run"
eq "$(wc -l < "$TMP/race_fired.log" | tr -d ' ')" "0" "T19b RED: a dry-run never issues the delete call"
run_p "$R"; ok0 "T19b"
eq "$(wc -l < "$TMP/race_fired.log" | tr -d ' ')" "1" "T19b hook fired exactly once, at the delete call"
has "KEPT task/race $OLD (tip moved during run)"
eq "$(grep '^[A-Z_]* task/race ' "$TMP/out")" "KEPT task/race $OLD (tip moved during run)" "T19b the only line for the branch is KEPT"
eq "$(tip "$R" task/race)" "$NEW" "T19b ref still present on the new tip"
git -C "$R" cat-file -e "$NEW^{commit}" || fail "T19b: the new commit must be intact"
! git -C "$R" merge-base --is-ancestor "$NEW" main || fail "T19b fixture: the new commit must not be on main"
unset FAKE_RACE_REF FAKE_RACE_SHA FAKE_RACE_AT
pass "T19b tip moved at the delete call is kept by the compare-and-swap"

# the branch is checked out in a new worktree between classification and delete
new_repo t19c
new_branch "$R" task/late; LATE="$(tip "$R" task/late)"
add_commit "$R" main "advance"
export FAKE_WT_ADD_BRANCH=task/late FAKE_WT_ADD_PATH="$TMP/t19c-wt"
: > "$TMP/wt_list_calls.log"
run_p "$R"; ok0 "T19c"
has "KEPT task/late $LATE (checked out in worktree $TMP/t19c-wt)"
eq "$(tip "$R" task/late)" "$LATE" "T19c branch checked out meanwhile is kept"
eq "$(wc -l < "$TMP/wt_list_calls.log" | tr -d ' ')" "2" "T19c worktree list ran at start and again before the delete"
unset FAKE_WT_ADD_BRANCH FAKE_WT_ADD_PATH
pass "T19c worktree re-check just before the delete"

# --- T20 delete failure -----------------------------------------------------------------------
new_repo t20
new_branch "$R" task/f1; new_branch "$R" task/f2
F="$(tip "$R" task/f1)"
add_commit "$R" main "advance"
export FAKE_GIT_FAIL_DELETE=1
run_p "$R"
unset FAKE_GIT_FAIL_DELETE
one_err 2 "T20"
has "KEPT task/f1 $F (delete failed: fatal: simulated delete failure)"
has "KEPT task/f2 $F (delete failed: fatal: simulated delete failure)"
eq "$(grep -c '^PRUNED' "$TMP/out" || true)" "0" "T20 no PRUNED line for a branch that was not deleted"
eq "$(grep -c ' task/f[12] ' "$TMP/out")" "2" "T20 exactly one line per failed branch"
eq "$(tip "$R" task/f1)" "$F" "T20 f1 present"; eq "$(tip "$R" task/f2)" "$F" "T20 f2 present"
pass "T20 delete failure exits 2"

# --- T22 closed stdout: the deleted branch is restored, nothing later is deleted ------------------
new_repo t22 trunk
new_branch "$R" orch/a; new_branch "$R" task/b
A22="$(tip "$R" orch/a)"; B22="$(tip "$R" task/b)"
add_commit "$R" trunk "advance"
cp -R "$R" "$TMP/t22ctl"
run_closed --repo "$R" --base trunk
eq "$RC" "2" "T22 closed stdout: exit code ($(cat "$TMP/err"))"
eq "$(wc -l < "$TMP/err" | tr -d ' ')" "1" "T22 closed stdout: exactly one stderr line ($(cat "$TMP/err"))"
grep -q '^E2: .*orch/a' "$TMP/err" || fail "T22 closed stdout: E2 line must name the branch ($(cat "$TMP/err"))"
eq "$(tip "$R" orch/a)" "$A22" "T22 closed stdout: the deleted branch is restored on its sha"
eq "$(tip "$R" task/b)" "$B22" "T22 closed stdout: no later branch is deleted"
eq "$(nbranches "$R")" "3" "T22 closed stdout: every branch still present"
run_deadpipe --repo "$R" --base trunk
eq "$RC" "2" "T22 dead pipe: exit code ($(cat "$TMP/err"))"
grep -q '^E2: .*orch/a' "$TMP/err" || fail "T22 dead pipe: E2 line must name the branch ($(cat "$TMP/err"))"
eq "$(tip "$R" orch/a)" "$A22" "T22 dead pipe: the deleted branch is restored on its sha"
eq "$(tip "$R" task/b)" "$B22" "T22 dead pipe: no later branch is deleted"
eq "$(nbranches "$R")" "3" "T22 dead pipe: every branch still present"
run_closed --repo "$R" --base trunk --dry-run
eq "$RC" "2" "T22 closed stdout, dry-run: exit code ($(cat "$TMP/err"))"
grep -q '^E2:' "$TMP/err" || fail "T22 closed stdout, dry-run: stderr must carry an E2 line ($(cat "$TMP/err"))"
run_p "$TMP/t22ctl" --base trunk; ok0 "T22 RED control: the same repo is pruned when stdout is open"
has "PRUNED orch/a $A22 (merged into trunk)"
gone "$TMP/t22ctl" orch/a "T22 control"
pass "T22 closed stdout restores the branch and stops before any further delete"

# --- T24 symbolic refs are kept and never followed ---------------------------------------------
new_repo t24
new_branch "$R" task/real
git -C "$R" symbolic-ref refs/heads/task/alias refs/heads/main
MAIN24="$(tip "$R" main)"
N="$(nbranches "$R")"
run_p "$R" --dry-run; ok0 "T24 dry-run"
has "KEPT task/alias $MAIN24 (symbolic ref)"
eq "$(grep -c ' task/alias ' "$TMP/out")" "1" "T24 dry-run: one line for the symbolic ref"
run_p "$R"; ok0 "T24 symref to the base"
has "KEPT task/alias $MAIN24 (symbolic ref)"
has "KEPT main $MAIN24 (base branch)"
has "PRUNED task/real $MAIN24 (merged into main)"
eq "$(git -C "$R" symbolic-ref refs/heads/task/alias)" "refs/heads/main" "T24 the alias is still a symbolic ref to the base"
eq "$(tip "$R" main)" "$MAIN24" "T24 the base survives"
gone "$R" task/real "T24"
contract "$N"

new_repo t24b
new_branch "$R" task/cur
add_commit "$R" main "advance"
git -C "$R" symbolic-ref HEAD refs/heads/task/cur
git -C "$R" symbolic-ref refs/heads/task/alias refs/heads/task/cur
CUR24="$(tip "$R" task/cur)"
run_p "$R"; ok0 "T24b symref to the checked-out branch"
has "KEPT task/alias $CUR24 (symbolic ref)"
has "KEPT task/cur $CUR24 (current branch)"
eq "$(tip "$R" task/cur)" "$CUR24" "T24b the checked-out branch survives"
eq "$(git -C "$R" symbolic-ref refs/heads/task/alias)" "refs/heads/task/cur" "T24b the alias is untouched"

# the branch is swapped for a symbolic ref to the base between the listing and the delete call:
# only --no-deref keeps the delete from following it onto the base branch
new_repo t24c
new_branch "$R" task/swap
MAIN24C="$(tip "$R" main)"
export FAKE_SYMREF_AT_DELETE=refs/heads/task/swap:refs/heads/main
: > "$TMP/symref_fired.log"
run_p "$R"
unset FAKE_SYMREF_AT_DELETE
eq "$(wc -l < "$TMP/symref_fired.log" | tr -d ' ')" "1" "T24c the swap fired once, at the delete call"
eq "$(tip "$R" main)" "$MAIN24C" "T24c the base survives a delete that meets a symbolic ref"
pass "T24 symbolic refs: kept, never classified, never followed by the delete"

# --- T23 forged or copied trailer pair: the landing tree must equal the tip tree ---------------
new_repo t23
new_branch "$R" task/forged; mkc_file "$R" "$(tip "$R" task/forged)" a.txt "forged work"; FG="$SHA"
git -C "$R" update-ref refs/heads/task/forged "$FG"
new_branch "$R" task/genuine; mkc_file "$R" "$(tip "$R" task/genuine)" b.txt "genuine work"; GN="$SHA"
git -C "$R" update-ref refs/heads/task/genuine "$GN"
new_branch "$R" task/copied; mkc_file "$R" "$(tip "$R" task/copied)" c.txt "copied work"; CP="$SHA"
git -C "$R" update-ref refs/heads/task/copied "$CP"
[[ "$(git -C "$R" rev-parse "$FG^{tree}")" != "$(git -C "$R" rev-parse "main^{tree}")" ]] || fail "T23 fixture: the forged tip tree must differ from the base tree"
land_raw "$R" "$(printf 'Task: forged\n\nnothing landed\n\nTask-Branch: task/forged\nTask-Commit: %s' "$FG")" main
squash "$R" "$GN" task/genuine; GL="$SHA"
land_raw "$R" "$(printf 'Task: other\n\nTask-Branch: task/copied\nTask-Commit: %s' "$CP")" "$GN"
run_p "$R"; ok0 "T23"
has "KEPT task/forged $FG (not integrated into main)"
has "KEPT task/copied $CP (not integrated into main)"
has "PRUNED task/genuine $GN (squash-integrated into main as $(git -C "$R" rev-parse --short "$GL"))"
kept "$R" task/forged "$FG" "T23"; kept "$R" task/copied "$CP" "T23"
gone "$R" task/genuine "T23"
pass "T23 trailer pair with a different landing tree is kept, genuine landing is pruned"

echo "SMOKE: OK"
