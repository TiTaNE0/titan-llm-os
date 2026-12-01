#!/usr/bin/env bash
# Shared helpers for Prune_Task_Branches_Atom acceptance tests. Every deleting run happens in a mktemp
# repo; the live vault repo is only ever read (git diff, branch list) and a --dry-run may be pointed at it.
set -uo pipefail
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=acc GIT_AUTHOR_EMAIL=acc@example.invalid GIT_COMMITTER_NAME=acc GIT_COMMITTER_EMAIL=acc@example.invalid
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
ATOM="$VAULT/.scripts/prune_task_branches.sh"
LIBGF="$VAULT/.scripts"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
FAILED=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; FAILED=1; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
has()   { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1 (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1 (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }
rematch() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then ok "$1"; else bad "$1 (no match /$3/ in: $2)"; fi; }

[ -f "$ATOM" ] || { echo "FAIL: $ATOM missing" >&2; exit 1; }
[ -x "$ATOM" ] || { echo "FAIL: $ATOM not executable" >&2; exit 1; }

# git wrapper on PATH logging every invocation (for the never-pushes / never-fetches checks)
GITLOG="$TMP/git.log"; : > "$GITLOG"
REALGIT="$(command -v git)"
mkdir -p "$TMP/bin"
cat > "$TMP/bin/git" <<WRAP
#!/bin/bash
printf '%s\n' "\$*" >> "$GITLOG"
if [ -n "\${RACE_REF:-}" ]; then
  # RACE_AT=reread (default) fires at the pre-delete tip re-read, RACE_AT=delete at the update-ref --no-deref -d call
  ur=0; dd=0; ud=0
  for a in "\$@"; do
    [ "\$a" = update-ref ] && ur=1
    [ "\$a" = -d ] && dd=1
  done
  [ "\$ur" = 1 ] && [ "\$dd" = 1 ] && ud=1
  for a in "\$@"; do
    if { [ "\${RACE_AT:-reread}" = reread ] && [ "\$a" = "\${RACE_REF}^{commit}" ]; } \\
       || { [ "\${RACE_AT:-reread}" = delete ] && [ "\$ud" = 1 ] && [ "\$a" = "\$RACE_REF" ]; }; then
      if [ ! -e "$TMP/race_done" ]; then
        : > "$TMP/race_done"; "$REALGIT" update-ref "\$RACE_REF" "\$RACE_SHA"
      fi
    fi
  done
fi
exec "$REALGIT" "\$@"
WRAP
chmod +x "$TMP/bin/git"

# mkrepo <dir>: repo on main with one commit
mkrepo() {
  mkdir -p "$1"; git -C "$1" init -q -b main
  echo base > "$1/f"; git -C "$1" add f; git -C "$1" commit -q -m "init"
}
# commit_on <repo> <file> <msg>: new commit on the checked-out branch
commit_on() { echo "$3 $RANDOM$RANDOM" > "$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -q -m "$3"; }
tip() { git -C "$1" rev-parse "refs/heads/$2"; }
# mkbranch <repo> <name> <msg>: branch off main with one commit, HEAD stays on main
mkbranch() {
  git -C "$1" checkout -q -b "$2" main; commit_on "$1" "$(echo "$2" | tr '/' '_').txt" "${3:-work}"; git -C "$1" checkout -q main
}
# land <repo> <branch> <integ> [body]: real gf_land squash (the producer of the trailer shape); then the
# deleted task branch is recreated at its old tip to model a leftover.
land() {
  local repo="$1" b="$2" integ="$3" body="${4:-landed work}" t
  t="$(tip "$repo" "$b")"
  printf '%s\n' "$body" > "$TMP/landbody"
  ( cd "$repo" && git checkout -q "$b" && source "$LIBGF/lib_epic.sh" && source "$LIBGF/lib_git_flow.sh" \
      && gf_land "$b" "$integ" "$integ" "$TMP/landbody" ) >/dev/null 2>"$TMP/land.err" \
    || { echo "land helper failed: $(cat "$TMP/land.err")" >&2; return 1; }
  git -C "$repo" branch "$b" "$t"
}
# run <args...>: sets OUT ERR RC (stdout, stderr, exit). PATH has the logging git wrapper.
run() {
  PATH="$TMP/bin:$PATH" "$ATOM" "$@" >"$TMP/out" 2>"$TMP/err"; RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
}
# state <repo>: everything a run could change
state() {
  { git -C "$1" for-each-ref --format='%(refname) %(objectname)'; git -C "$1" worktree list --porcelain
    git -C "$1" symbolic-ref -q HEAD || echo detached; git -C "$1" status --porcelain; git -C "$1" config --list --local | cksum
    ls "$1/.git" | cksum; } 2>&1
}
branches() { git -C "$1" for-each-ref --format='%(refname:short)' refs/heads/ | tr '\n' ' '; }
# line <branch>: the output line for the branch (second field match)
line() { printf '%s\n' "$OUT" | awk -v b="$1" '$2==b'; }
