#!/usr/bin/env bash
# prune_task_branches.sh
#
# Deletes local orch/* and task/* branches whose work is already on the base branch: either
# the tip is an ancestor of the base, or the tip sha appears (with the branch name) as a
# Task-Commit / Task-Branch trailer pair of a commit reachable from the base whose tree equals
# the tip's tree (the squash landing written by gf_land, which `git branch --merged` cannot
# see; a copied or forged trailer pair with a different tree does not count). Every other branch is
# kept and listed with the reason. Never deletes the base, the current branch, a branch checked
# out in any worktree, a branch outside orch/* and task/*, or any remote ref. Never pushes,
# fetches or touches the worktree. Hooks are disabled for the deletion. The deletion is a
# compare-and-swap on the verified tip (update-ref --no-deref -d), so a branch that moved is never
# deleted and a symbolic ref is never followed to its target. Symbolic refs under refs/heads are
# always kept and never classified.
# Persona: any. No telemetry.
# Contract: Tool_Registry.md § prune_task_branches (registration via Graduate_Autonomy_v2_1_Kernel; Brain file not edited here)
# bash 3.2 compatible.
#
# Usage: prune_task_branches.sh --repo <path> [--dry-run] [--base <branch>]
#   --repo     any path inside a non-bare work tree (required).
#   --dry-run  classify and print exactly as a real run, with WOULD_PRUNE; deletes nothing.
#   --base     local branch to compare against. Default: staging when the repo has it, else the
#              repo's default branch (gf_base, local refs only).
#
# Output (stdout, exit 0 and 2): one line per local branch, in refname order, no header:
#   <STATUS> <branch> <full tip sha> (<reason>)
#   STATUS is PRUNED, WOULD_PRUNE or KEPT. A deleted branch is restored with
#   `git branch <branch> <sha>`. The deletion runs first and PRUNED is printed only after it
#   succeeded; a branch whose tip moved or whose deletion failed gets a single KEPT line, and a
#   symbolic ref gets `KEPT <name> <sha> (symbolic ref)`. If the
#   PRUNED line cannot be written (stdout closed), the branch is re-created at its sha (create-only,
#   it cannot overwrite an existing ref) and the run stops with E2, so no sha is ever lost.
# Exit: 0 success; 1 E1 repo path missing or not a git work tree; 2 E2 at least one branch
#   deletion failed (all lines still printed) or stdout could not be written (the run stops
#   there, the branch in hand is restored, nothing further is deleted); 3 E3 refusal (bad argument, bare repo, base not
#   found, rebase or bisect in progress). Each failure prints one E<n>: line on stderr and, for
#   1 and 3, nothing on stdout.

set -euo pipefail
export GIT_OPTIONAL_LOCKS=0
export GIT_LITERAL_PATHSPECS=1
trap '' PIPE

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

usage() {
  echo "Usage: $(basename "$0") --repo <path> [--dry-run] [--base <branch>]"
}

die() { echo "E$1: $2" >&2; exit "$1"; }

# emit <status> <name> <sha> <reason>: one output line; returns non-zero when stdout is not writable.
# The -e probe comes first because with fd 1 closed, bash 3.2 reuses fd 1 for the `2>/dev/null`
# redirect backup and the line would leak to the original stderr.
emit() {
  [[ -e /dev/stdout ]] || return 1
  printf '%s %s %s (%s)\n' "$1" "$2" "$3" "$4" 2>/dev/null
}

# stdout_dead <name>: a closed stdout stops the run so that nothing further is deleted unreported.
stdout_dead() { die 2 "stdout is not writable, stopped at $1"; }

# restore_branch <ref> <name> <sha>: the PRUNED line could not be written after the delete, so the
# branch is re-created create-only (the empty old value refuses to overwrite an existing ref).
restore_branch() {
  if git -c core.hooksPath=/dev/null update-ref "$1" "$3" "" >/dev/null 2>&1; then
    die 2 "stdout is not writable, stopped at $2 (branch restored)"
  fi
  die 2 "stdout is not writable, stopped at $2 (branch deleted and not restored, run: git branch $2 $3)"
}

REPO=""
BASE_ARG=""
HAVE_BASE=0
DRY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)    [[ $# -ge 2 && -n "$2" ]] || die 3 "--repo needs a value"; REPO="$2"; shift 2 ;;
    --base)    [[ $# -ge 2 && -n "$2" ]] || die 3 "--base needs a non-empty value"; BASE_ARG="$2"; HAVE_BASE=1; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *)         die 3 "unknown argument: $1" ;;
  esac
done
[[ -n "$REPO" ]] || die 3 "--repo is required"

if ! bare="$(git -C "$REPO" rev-parse --is-bare-repository 2>/dev/null)"; then
  die 1 "$REPO is not inside a git work tree"
fi
[[ "$bare" != "true" ]] || die 3 "$REPO is a bare repository"
top="$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null)" || die 1 "$REPO is not inside a git work tree"
cd "$(cd "$top" && pwd -P)"

# A rebase or bisect in any worktree means HEAD and branch tips are in flux.
common="$(git rev-parse --git-common-dir)"
common="$(cd "$common" && pwd -P)"
for d in "$common" "$common"/worktrees/*; do
  [[ -d "$d" ]] || continue
  for m in rebase-merge rebase-apply BISECT_START; do
    [[ ! -e "$d/$m" ]] || die 3 "$m in progress in $d"
  done
done

if [[ "$HAVE_BASE" -eq 1 ]]; then
  git show-ref --verify --quiet "refs/heads/$BASE_ARG" \
    && git rev-parse --verify -q "refs/heads/$BASE_ARG^{commit}" >/dev/null 2>&1 \
    || die 3 "base branch $BASE_ARG not found locally"
  BASE_NAME="$BASE_ARG"
  BASE_REF="refs/heads/$BASE_ARG"
else
  source "$SCRIPT_DIR/lib_epic.sh"
  source "$SCRIPT_DIR/lib_git_flow.sh"
  GF_ERR=""
  rc=0
  gf_base || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    msg="$(_gf_first_line "${GF_ERR:-base branch not resolved}")"
    die 3 "$msg"
  fi
  BASE_NAME="$GF_BASE_NAME"
  BASE_REF="$GF_BASE_REF"
fi
BASE_SHA="$(git rev-parse --verify -q "$BASE_REF^{commit}")" || die 3 "base $BASE_REF does not resolve to a commit"

CURRENT="$(git symbolic-ref -q HEAD || true)"

# load_worktrees: fills WT_LIST with one "<refname> <worktree path>" line per checked-out branch.
load_worktrees() {
  local wt_out line wt_path=""
  wt_out="$(git worktree list --porcelain)" || return 1
  WT_LIST=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*)        wt_path="${line#worktree }" ;;
      "branch refs/heads/"*) WT_LIST="$WT_LIST${line#branch } $wt_path"$'\n' ;;
    esac
  done <<EOF
$wt_out
EOF
}
WT_LIST=""
load_worktrees || die 2 "git worktree list failed"

# worktree_of <refname>: prints the path of the first worktree that has the branch checked out.
worktree_of() {
  local l
  while IFS= read -r l; do
    [[ -n "$l" ]] || continue
    if [[ "${l%% *}" == "$1" ]]; then printf '%s' "${l#* }"; return 0; fi
  done <<EOF
$WT_LIST
EOF
  return 1
}

# squash_landed <branch> <tip>: prints the short sha of a commit reachable from the base whose
# parsed trailer block names this branch and this exact tip and whose tree equals the tip's tree
# (gf_land commits the tip's tree, so a genuine landing always matches; a copied or forged
# trailer pair does not). --no-divider because the landed body can carry a "---" line copied
# from the task branch message.
squash_landed() {
  local c trailers tree
  tree="$(git rev-parse --verify -q "$2^{tree}")" || return 1
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    trailers="$(git show -s --format=%B "$c" | git interpret-trailers --parse --no-divider)" || continue
    if printf '%s\n' "$trailers" | grep -Fxq "Task-Commit: $2" \
       && printf '%s\n' "$trailers" | grep -Fxq "Task-Branch: $1"; then
      [[ "$(git rev-parse "$c^{tree}")" == "$tree" ]] || continue
      git rev-parse --short "$c"
      return 0
    fi
  done <<EOF
$(git log --format=%H --fixed-strings --grep="Task-Commit: $2" "$BASE_SHA" --)
EOF
  return 1
}

# classify <refname> <name> <sha>: sets STATUS ("KEEP" or "PRUNE") and REASON.
classify() {
  local ref="$1" name="$2" sha="$3" wt short
  STATUS=KEEP
  if [[ "$name" == "$BASE_NAME" ]]; then REASON="base branch"; return 0; fi
  case "$name" in
    orch/?*|task/?*) ;;
    *) REASON="outside orch/* and task/*"; return 0 ;;
  esac
  if [[ "$ref" == "$CURRENT" ]]; then REASON="current branch"; return 0; fi
  if wt="$(worktree_of "$ref")"; then REASON="checked out in worktree $wt"; return 0; fi
  if git merge-base --is-ancestor "$sha" "$BASE_SHA" >/dev/null 2>&1; then
    STATUS=PRUNE; REASON="merged into $BASE_NAME"; return 0
  fi
  if short="$(squash_landed "$name" "$sha")"; then
    STATUS=PRUNE; REASON="squash-integrated into $BASE_NAME as $short"; return 0
  fi
  REASON="not integrated into $BASE_NAME"
}

# delete_branch <ref> <name> <sha> <reason>: re-verifies the tip and the worktree list, deletes with
# a compare-and-swap on the verified sha, then prints exactly one line for the branch.
delete_branch() {
  local ref="$1" name="$2" sha="$3" reason="$4" now wt err
  now="$(git rev-parse --verify -q "$ref^{commit}" || true)"
  if [[ "$now" != "$sha" ]]; then
    emit KEPT "$name" "$sha" "tip moved during run" || stdout_dead "$name"; return 0
  fi
  if ! load_worktrees; then
    FAILED=$((FAILED + 1)); emit KEPT "$name" "$sha" "delete failed: git worktree list failed" || stdout_dead "$name"; return 0
  fi
  if wt="$(worktree_of "$ref")"; then
    emit KEPT "$name" "$sha" "checked out in worktree $wt" || stdout_dead "$name"; return 0
  fi
  if err="$(git -c core.hooksPath=/dev/null update-ref --no-deref -d "$ref" "$sha" 2>&1 >/dev/null)"; then
    emit PRUNED "$name" "$sha" "$reason" || restore_branch "$ref" "$name" "$sha"
    git config --remove-section "branch.$name" >/dev/null 2>&1 || true
    return 0
  fi
  now="$(git rev-parse --verify -q "$ref^{commit}" || true)"
  if [[ "$now" != "$sha" ]]; then
    emit KEPT "$name" "$sha" "tip moved during run" || stdout_dead "$name"
  else
    FAILED=$((FAILED + 1))
    emit KEPT "$name" "$sha" "delete failed: $(printf '%s\n' "$err" | sed -n 1p)" || stdout_dead "$name"
  fi
}

FAILED=0
listing="$(git for-each-ref --sort=refname --format='%(refname) %(objectname) %(symref)' refs/heads/)"
while IFS=' ' read -r ref sha symref; do
  [[ -n "$ref" ]] || continue
  name="${ref#refs/heads/}"
  if [[ -n "$symref" ]]; then
    emit KEPT "$name" "$sha" "symbolic ref" || stdout_dead "$name"
    continue
  fi
  classify "$ref" "$name" "$sha"
  if [[ "$STATUS" == "KEEP" ]]; then
    emit KEPT "$name" "$sha" "$REASON" || stdout_dead "$name"
  elif [[ "$DRY" -eq 1 ]]; then
    emit WOULD_PRUNE "$name" "$sha" "$REASON" || stdout_dead "$name"
  else
    delete_branch "$ref" "$name" "$sha" "$REASON"
  fi
done <<EOF
$listing
EOF

[[ "$FAILED" -eq 0 ]] || die 2 "$FAILED branch deletion(s) failed"
exit 0
