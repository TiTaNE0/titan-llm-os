#!/usr/bin/env bash
# migrate_run_chain.sh
#
# Names the tip of a leftover run-branch chain (local orch/<run>/<slug> branches stacked by
# the pre-Git-flow close scripts) as the epic branch of the epic those tasks belong to.
# No commit is created or rewritten: the epic branch is created at, or fast-forwarded to,
# the chain tip, HEAD moves with `git symbolic-ref` when it sits on the tip (same commit,
# worktree and index untouched), and the chain's run branches are deleted after each is
# re-checked to be contained in the epic branch. The tool does not verify which epic the
# chain's tasks belong to: the epic is the operator's explicit argument. Only orch/ run
# branches are migrated; an epic/ branch is never a source. Generic: decides only from
# repository properties and its arguments, never from a project name.
#
# Usage: migrate_run_chain.sh --repo <path> (--epic <epic name or [[link]]> | --branch epic/<slug>)
#                             [--tip <branch>] [--write] [--source-persona Executioner]
#                             [--caller-role <role>]
# Dry-run unless --write. --write requires --source-persona Executioner plus persona_check.sh.
#
# Output: `MODE: dry-run (pass --write to apply)` or `MODE: write`, then PLAN: (dry-run) or
# DONE: (write) lines, in execution order:
#   create epic/<slug> at <short> (chain tip <branch>)
#   keep epic/<slug> at <short> (already contains the chain tip)
#   fast-forward epic/<slug> <old> -> <new>
#   move HEAD <branch> -> epic/<slug> (same commit, worktree untouched)     (0..1)
#   delete <branch> <short>                                                  (one per member)
# A repo without chains prints `NOTHING: no leftover run-branch chain in <repo>`.
#
# Contract: Tool_Registry registration deferred to /graduate.
# Persona Gate: Executioner (only with --write). Telemetry: only with --write.
#
# Exit codes:
#   0  planned, done or nothing to do
#   1  repo missing or not a git work tree
#   2  git failure while writing
#   3  refusal or bad args: both or neither of --epic/--branch, --epic none, bad branch name,
#      base branch unresolved, several chain tips without --tip, --tip not a tip, epic branch
#      diverged, ref name conflict, HEAD on a non-tip member, member checked out elsewhere
#   4  persona (E4) or a worker-class --caller-role (E4)

set -euo pipefail
export GIT_LITERAL_PATHSPECS=1

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"

usage() {
  cat <<EOT
Usage: $(basename "$0") --repo <path> (--epic <epic name or [[link]]> | --branch epic/<slug>) [--tip <branch>] [--write] [--source-persona Executioner] [--caller-role <role>]
EOT
}

REPO=""; EPIC=""; BRANCH=""; TIP=""; WRITE=0; SOURCE_PERSONA=""; CALLER_ROLE=""
HAVE_EPIC=0; HAVE_BRANCH=0

emit_err() {
  [[ "$WRITE" -eq 1 ]] || return 0
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" migrate_run_chain error $((end - START_TS_MS)) "$1" \
    "${SOURCE_PERSONA:-unknown}" null 2>/dev/null || true
}

die() {
  local msg
  msg="$(printf '%s' "$3" | tr '\n' ' ')"
  echo "$2: $msg" >&2
  emit_err "$2"
  exit "$1"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)           [[ $# -ge 2 ]] || die 3 E3 "--repo requires a value"; REPO="$2"; shift 2 ;;
    --epic)           [[ $# -ge 2 ]] || die 3 E3 "--epic requires a value"; EPIC="$2"; HAVE_EPIC=1; shift 2 ;;
    --branch)         [[ $# -ge 2 ]] || die 3 E3 "--branch requires a value"; BRANCH="$2"; HAVE_BRANCH=1; shift 2 ;;
    --tip)            [[ $# -ge 2 ]] || die 3 E3 "--tip requires a value"; TIP="$2"; shift 2 ;;
    --write)          WRITE=1; shift ;;
    --source-persona) [[ $# -ge 2 ]] || die 3 E3 "--source-persona requires a value"; SOURCE_PERSONA="$2"; shift 2 ;;
    --caller-role)    [[ $# -ge 2 ]] || die 3 E3 "--caller-role requires a value"; CALLER_ROLE="$2"; shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    *)                die 3 E3 "unknown arg: $1" ;;
  esac
done

# Worker-class callers must not run coordinator-only atoms.
CALLER_ROLE_LC="$(printf '%s' "$CALLER_ROLE" | tr '[:upper:]' '[:lower:]')"
case "$CALLER_ROLE_LC" in
  builder|backend-builder|frontend-builder|researcher|story-writer)
    die 4 E4 "migrate_run_chain is coordinator-only; caller role '$CALLER_ROLE' is worker-class. Use the coordinator session." ;;
esac

[[ -n "$REPO" ]] || die 3 E3 "missing required arg (--repo)"
if [[ "$HAVE_EPIC" -eq 1 && "$HAVE_BRANCH" -eq 1 ]] || [[ "$HAVE_EPIC" -eq 0 && "$HAVE_BRANCH" -eq 0 ]]; then
  die 3 E3 "exactly one of --epic and --branch is required"
fi

if [[ "$WRITE" -eq 1 ]]; then
  [[ "$SOURCE_PERSONA" == "Executioner" ]] || die 4 E4 "--write requires --source-persona Executioner; got '${SOURCE_PERSONA}'"
  "$SCRIPT_DIR/persona_check.sh" "Executioner" || die 4 E4 "migrate_run_chain requires Executioner persona; persona_check failed (see above)"
fi

# Epic branch name from the explicit argument (same rule commit_task resolves with).
if [[ "$HAVE_EPIC" -eq 1 ]]; then
  EN="$(epic_norm "$EPIC")"
  if [[ "$EN" == "none" ]]; then die 3 E3 "--epic none names no epic"; fi
  if [[ -z "$EN" || "$EN" == "{{epic}}" || "$EN" == */* ]]; then die 3 E3 "invalid epic name: $EPIC"; fi
  ES="$(epic_slug "$EN")" || die 3 E3 "epic '$EN' yields an empty branch slug"
  EB="epic/$ES"
else
  case "$BRANCH" in
    epic/*) ;;
    *) die 3 E3 "--branch must be epic/<one component>: $BRANCH" ;;
  esac
  [[ "${BRANCH#epic/}" != */* && -n "${BRANCH#epic/}" ]] || die 3 E3 "--branch must be epic/<one component>: $BRANCH"
  git check-ref-format --branch "$BRANCH" >/dev/null 2>&1 || die 3 E3 "invalid branch name: $BRANCH"
  EB="$BRANCH"
fi

[[ -d "$REPO" ]] || { echo "E1: repo not found: $REPO" >&2; exit 1; }
TOP="$(cd "$REPO" && git rev-parse --show-toplevel 2>/dev/null)" || { echo "E1: not a git work tree: $REPO" >&2; exit 1; }
TOP="$(cd "$TOP" && pwd -P)"
cd "$TOP"

gf_base || die 3 E3 "$GF_ERR"

if [[ "$WRITE" -eq 1 ]]; then echo "MODE: write"; else echo "MODE: dry-run (pass --write to apply)"; fi

LINES="$(gf_chains "$TOP")"
if [[ -z "$LINES" ]]; then
  echo "NOTHING: no leftover run-branch chain in $TOP"
  exit 0
fi

NTIPS="$(printf '%s\n' "$LINES" | wc -l | tr -d ' ')"
TIP_NAME=""; TIP_SHA=""
if [[ -z "$TIP" ]]; then
  if [[ "$NTIPS" -gt 1 ]]; then
    tips="$(printf '%s\n' "$LINES" | cut -d'|' -f1 | paste -sd, - | sed 's/,/, /g')"
    die 3 E3 "several chain tips, pass --tip <branch>: $tips"
  fi
  IFS='|' read -r TIP_NAME TIP_SHA _ _ <<< "$LINES"
else
  while IFS='|' read -r n s _ _; do
    if [[ "$n" == "$TIP" ]]; then TIP_NAME="$n"; TIP_SHA="$s"; fi
  done <<< "$LINES"
  [[ -n "$TIP_NAME" ]] || die 3 E3 "--tip $TIP does not name a chain tip"
fi

MEMBERS="$(gf_chain_members "$TOP" "$TIP_NAME")"

# check_ref_conflict <name>
if ! git show-ref --verify --quiet "refs/heads/$EB"; then
  p="$EB"
  while [[ "$p" == */* ]]; do
    p="${p%/*}"
    git show-ref --verify --quiet "refs/heads/$p" && die 3 E3 "branch '$p' exists and blocks '$EB' (ref name conflict)"
  done
  under="$(git for-each-ref --count=1 --format='%(refname)' "refs/heads/$EB/")"
  [[ -z "$under" ]] || die 3 E3 "branch '${under#refs/heads/}' exists and blocks '$EB' (ref name conflict)"
fi

# Epic branch action.
OLD=""; ACTION=""
if git show-ref --verify --quiet "refs/heads/$EB"; then
  OLD="$(git rev-parse "refs/heads/$EB")"
  if git merge-base --is-ancestor "$TIP_SHA" "$OLD"; then
    ACTION="keep"
  elif git merge-base --is-ancestor "$OLD" "$TIP_SHA"; then
    ACTION="ff"
  else
    die 3 E3 "$EB has diverged from chain tip $TIP_NAME ($(git rev-parse --short "$OLD") vs $(git rev-parse --short "$TIP_SHA")); reconcile it first"
  fi
else
  ACTION="create"
fi
FINAL="$TIP_SHA"
[[ "$ACTION" != "keep" ]] || FINAL="$OLD"

# HEAD and worktree checks.
CUR="$(git symbolic-ref -q --short HEAD 2>/dev/null || true)"
MOVE=0
if [[ -n "$CUR" ]] && printf '%s\n' "$MEMBERS" | grep -Fxq -- "$CUR"; then
  if [[ "$CUR" != "$TIP_NAME" ]]; then
    die 3 E3 "HEAD is on $CUR, not on the chain tip; switch to $TIP_NAME first"
  fi
  if [[ "$FINAL" != "$TIP_SHA" ]]; then
    die 3 E3 "HEAD is on $TIP_NAME but $EB is ahead of it; switch to $EB first"
  fi
  MOVE=1
fi
while IFS= read -r m; do
  [[ -n "$m" ]] || continue
  if [[ "$m" != "$CUR" ]] && gf_worktree_conflict "$m"; then die 3 E3 "$GF_ERR"; fi
done <<< "$MEMBERS"
if gf_worktree_conflict "$EB"; then die 3 E3 "$GF_ERR"; fi

if [[ "$WRITE" -eq 1 ]]; then TAG="DONE"; else TAG="PLAN"; fi
say() { printf '%s: %s\n' "$TAG" "$1"; }
SHORT_TIP="$(git rev-parse --short "$TIP_SHA")"

gitw() { # gitw <description> <git args...>; E2 on failure
  local desc="$1" out; shift
  out="$("$@" 2>&1)" || die 2 E2 "$desc failed: $(printf '%s\n' "$out" | awk 'NF { print; exit }')"
}

case "$ACTION" in
  create)
    [[ "$WRITE" -eq 0 ]] || gitw "update-ref $EB" git update-ref "refs/heads/$EB" "$TIP_SHA" ""
    say "create $EB at $SHORT_TIP (chain tip $TIP_NAME)" ;;
  keep)
    say "keep $EB at $(git rev-parse --short "$OLD") (already contains the chain tip)" ;;
  ff)
    [[ "$WRITE" -eq 0 ]] || gitw "update-ref $EB" git update-ref "refs/heads/$EB" "$TIP_SHA" "$OLD"
    say "fast-forward $EB $(git rev-parse --short "$OLD") -> $SHORT_TIP" ;;
esac

if [[ "$MOVE" -eq 1 ]]; then
  [[ "$WRITE" -eq 0 ]] || gitw "symbolic-ref HEAD" git symbolic-ref HEAD "refs/heads/$EB"
  say "move HEAD $TIP_NAME -> $EB (same commit, worktree untouched)"
fi

while IFS= read -r m; do
  [[ -n "$m" ]] || continue
  msha="$(git rev-parse --short "refs/heads/$m")"
  if [[ "$WRITE" -eq 1 ]]; then
    git merge-base --is-ancestor "refs/heads/$m" "refs/heads/$EB" \
      || die 2 E2 "$m is not contained in $EB; not deleted"
    gitw "branch -D $m" git branch -D "$m"
  fi
  say "delete $m $msha"
done <<< "$MEMBERS"

if [[ "$WRITE" -eq 1 ]]; then
  end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" migrate_run_chain success $((end - START_TS_MS)) null \
    "$SOURCE_PERSONA" null 2>/dev/null || true
fi
exit 0
