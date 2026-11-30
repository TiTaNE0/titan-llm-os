#!/usr/bin/env bash
# integrate_task.sh
#
# Local integration atom for /close_task. Since Git flow B commit_task.sh lands every
# closed task on its integration branch itself; this atom is local-only and idempotent:
# it reports `already-integrated` for a task commit_task already landed, and lands a
# leftover or legacy task branch (task/<slug> or orch/<run>/<slug>) locally as ONE
# single-parent squash commit when that branch is based on the tip of the integration
# branch and HEAD is on it. Integration branch: lib_git_flow.sh gf_resolve (epic/<slug>,
# local staging or the task's own branch, from the task's epic field and the repo only).
# Operates on the project's code repo (git toplevel of the CWD), never on the vault dir.
# Never fetches, pushes, lists remotes, touches a PR or runs gh: publication is a separate
# command. The landing is ref-only (commit-tree, compare-and-swap update-ref,
# symbolic-ref of HEAD, branch -D): no switch, the index and worktree are never touched,
# untracked files are never read. The default branch is never merged into.
#
# Contract: Tool_Registry.md § integrate_task (registration is Architect-only,
#           via /graduate — Brain file not edited here).
# Idempotent: Yes, keyed on the `Task-Commit: <full task tip sha>` trailer found in the
#             first-parent history of the integration branch, or on the task branch tip
#             being contained in it. A re-run after a landing failure finishes the landing.
# Persona Gate: Executioner (--source-persona, then persona_check.sh).
# Telemetry: MANDATORY (success + error), Composition Rule 3.
#
# Exit codes (5 is retired; this atom never exits 5):
#   0  integrated, already-integrated or skipped-no-branch
#   1  task file missing, or CWD is not a git work tree (E1)
#   2  git plumbing failure at a landing step (E2; a re-run finishes it)
#   3  precondition refusal or bad args (E3): unknown arg or missing required arg,
#      detached or unborn HEAD, merge/cherry-pick/revert/rebase in progress,
#      epic field missing or invalid, no task branch (without --allow-missing-branch)
#      or ambiguous task branch, candidate on a leftover run-branch chain,
#      integration branch checked out in another worktree, HEAD not on the candidate,
#      candidate built on another base, squash adds no change
#   4  source_persona != Executioner or persona_check failed (E4), or a worker-class --caller-role (E4)
#
# stdout contract (exit 0 only, pinned — callers parse these markers, in this order):
#   INTEGRATE_SHA=<short sha|none>
#   INTEGRATE_STATE=<integrated|already-integrated|skipped-no-branch>
#   INTEGRATE_TASK_BRANCH=<branch|none>
#   RELEASE_PR=skipped            (always; no Release PR is touched here)
#   WARN: <text>   (0..n)
# On any failure: exactly one `E<n>:` line on stderr and empty stdout.

set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --task-path <path> --source-persona <name> [--allow-missing-branch] [--caller-role <role>]

Required:
  --task-path <path>        Task .md file; its basename is the task slug
  --source-persona <name>   Caller-claimed persona (must be Executioner)

Optional:
  --allow-missing-branch    No task branch is not an error: report skipped-no-branch
  --caller-role <role>      Caller's kit role; a worker-class role is refused (E4)

Run from inside the project's code repo.

Exit codes: 0 ok; 1 task file or git work tree missing (E1); 2 git failure (E2);
            3 precondition refusal (E3); 4 persona (E4)
EOF
}

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"

TASK_PATH=""
SOURCE_PERSONA=""
ALLOW_MISSING=0
CALLER_ROLE=""
TASK_NAME=""

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/warn"

emit_err() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" integrate_task error $((end - START_TS_MS)) "$1" \
    "${SOURCE_PERSONA:-unknown}" "${TASK_NAME:-null}" 2>/dev/null || true
}

# die <exit> <E-class> <one-line message>
die() {
  local msg
  msg="$(printf '%s' "$3" | tr '\n' ' ')"
  echo "$2: $msg" >&2
  emit_err "$2"
  exit "$1"
}

first_line() { printf '%s\n' "$1" | awk 'NF { print; exit }'; }

project_name() {
  local project
  project="$(awk '
    /^---$/ { c++; if (c == 2) exit }
    c == 1 && /^project:/ { sub(/^project:[[:space:]]*/, ""); print; exit }
  ' "$TASK_PATH" | tr -d '[]\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [[ -n "$project" ]] || project="$(basename "$(dirname "$TASK_PATH")")"
  printf '%s' "$project"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --task-path)
      [[ $# -ge 2 ]] || die 3 E3 "--task-path requires a value"
      TASK_PATH="$2"; shift 2 ;;
    --source-persona)
      [[ $# -ge 2 ]] || die 3 E3 "--source-persona requires a value"
      SOURCE_PERSONA="$2"; shift 2 ;;
    --allow-missing-branch) ALLOW_MISSING=1; shift ;;
    --caller-role)
      [[ $# -ge 2 ]] || die 3 E3 "--caller-role requires a value"
      CALLER_ROLE="$2"; shift 2 ;;
    -h|--help)              usage; exit 0 ;;
    *)                      die 3 E3 "unknown arg: $1" ;;
  esac
done

if [[ -n "$TASK_PATH" ]]; then
  TASK_NAME="$(basename "$TASK_PATH")"
  TASK_NAME="${TASK_NAME%.md}"
fi

# Worker-class callers must not run coordinator-only atoms.
CALLER_ROLE_LC="$(printf '%s' "$CALLER_ROLE" | tr '[:upper:]' '[:lower:]')"
case "$CALLER_ROLE_LC" in
  builder|backend-builder|frontend-builder|researcher|story-writer)
    die 4 E4 "integrate_task is coordinator-only; caller role '$CALLER_ROLE' is worker-class. Use the coordinator session." ;;
esac

if [[ -z "$TASK_PATH" || -z "$SOURCE_PERSONA" ]]; then
  die 3 E3 "missing required arg (--task-path and --source-persona are required)"
fi

# ============================================================================
# ENFORCEMENT BLOCK (persona-origin guard, Composition Rule 5)
# ============================================================================

if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
  die 4 E4 "source_persona must be 'Executioner'; got '$SOURCE_PERSONA'"
fi
PC_RC=0
PC_OUT="$("$SCRIPT_DIR/persona_check.sh" Executioner 2>&1)" || PC_RC=$?
if [[ "$PC_RC" -ne 0 ]]; then
  PC_MSG="$(first_line "$PC_OUT")"
  die 4 E4 "integrate_task requires Executioner persona: ${PC_MSG#E4: }"
fi

# ============================================================================

case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
[[ -f "$TASK_PATH" ]] || die 1 E1 "task file not found: $TASK_PATH"

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die 1 E1 "not inside a git work tree"
TOP="$(cd "$TOP" && pwd -P)"
cd "$TOP"

git rev-parse --verify -q HEAD >/dev/null 2>&1 || die 3 E3 "HEAD is unborn (no commits yet)"
git symbolic-ref -q --short HEAD >/dev/null 2>&1 || die 3 E3 "HEAD is detached"

for ref in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
  if git rev-parse -q --verify "$ref" >/dev/null 2>&1; then
    die 3 E3 "$ref present: another git operation is in progress"
  fi
done
for gp in rebase-merge rebase-apply sequencer; do
  if [[ -e "$(git rev-parse --git-path "$gp")" ]]; then
    die 3 E3 "$gp present: another git operation is in progress"
  fi
done

# finish <state> <full-sha|none> <branch|none> : print markers, telemetry, exit 0.
RELEASE_PR="skipped"
finish() {
  local short="none" end
  if [[ "$2" != "none" ]]; then
    short="$(git rev-parse --short "$2")"
  fi
  printf 'INTEGRATE_SHA=%s\n' "$short"
  printf 'INTEGRATE_STATE=%s\n' "$1"
  printf 'INTEGRATE_TASK_BRANCH=%s\n' "$3"
  printf 'RELEASE_PR=%s\n' "$RELEASE_PR"
  cat "$WORK/warn"
  end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" integrate_task success $((end - START_TS_MS)) null \
    "$SOURCE_PERSONA" "$TASK_NAME" 2>/dev/null || true
  exit 0
}

warn() { printf 'WARN: %s\n' "$1" >> "$WORK/warn"; }

# land_or_die <candidate> — gf_land with today's body; refusals E3, landing failures E2.
land_or_die() {
  local rc=0
  {
    printf 'task(%s): %s\n\n' "$(project_name)" "$TASK_NAME"
    printf 'Closes [[%s]]\n' "$TASK_NAME"
  } > "$WORK/body"
  gf_land "$1" "$GF_INTEG" "$GF_START_REF" "$WORK/body" || rc=$?
  case "$rc" in
    0) ;;
    3) die 3 E3 "$GF_ERR" ;;
    *) die 2 E2 "$GF_ERR" ;;
  esac
}

# nothing_pushed — the one WARN line of every integrated / already-integrated report.
nothing_pushed() { warn "nothing pushed (local integration only; publication is a separate command)"; }

# ---------------------------------------------------------------------------
# 4. Integration branch and candidate lookup
# ---------------------------------------------------------------------------
gf_resolve "$TASK_PATH" || die 3 E3 "$GF_ERR"
SLUG="$GF_SLUG"

MATCHES=""
while IFS= read -r ref; do
  [[ -n "$ref" ]] || continue
  if [[ "$ref" == "refs/heads/task/$SLUG" ]]; then
    [[ "$GF_KIND" == "own" ]] || MATCHES="${MATCHES}${ref}"$'\n'
  elif [[ "$ref" == refs/heads/orch/*/"$SLUG" ]]; then
    mid="${ref#refs/heads/orch/}"
    run="${mid%/"$SLUG"}"
    if [[ -n "$run" && "$run" != */* ]]; then
      MATCHES="${MATCHES}${ref}"$'\n'
    fi
  fi
done < <(git for-each-ref --format='%(refname)' "refs/heads/task/$SLUG" "refs/heads/orch/*/$SLUG")

NMATCH=0
if [[ -n "$MATCHES" ]]; then
  NMATCH="$(printf '%s' "$MATCHES" | grep -c '')"
fi
if [[ "$NMATCH" -gt 1 ]]; then
  names="$(printf '%s' "$MATCHES" | sed 's#^refs/heads/##' | paste -sd, - | sed 's/,/, /g')"
  die 3 E3 "ambiguous task branch for $SLUG: $names"
fi

if [[ "$NMATCH" -eq 0 ]]; then
  if [[ "$GF_KIND" == "own" ]] && git show-ref --verify --quiet "refs/heads/$GF_TASK_BRANCH"; then
    nothing_pushed
    finish already-integrated "$(git rev-parse "refs/heads/$GF_TASK_BRANCH")" "$GF_TASK_BRANCH"
  fi
  if [[ "$GF_INTEG_EXISTS" -eq 1 ]]; then
    gf_landed_by_branch "refs/heads/$GF_INTEG" "$SLUG" > "$WORK/hit"
    HIT="$(cat "$WORK/hit")"
    if [[ -n "$HIT" ]]; then
      nothing_pushed
      finish already-integrated "$HIT" "$GF_LANDED_BRANCH"
    fi
  fi
  if [[ "$ALLOW_MISSING" -eq 1 ]]; then
    warn "no task branch for $SLUG; nothing to integrate"
    finish skipped-no-branch none none
  fi
  die 3 E3 "no task branch for $SLUG (task/$SLUG or orch/*/$SLUG) and no landed commit on $GF_INTEG"
fi

TB_REF="$(printf '%s' "$MATCHES" | head -n 1)"
TB="${TB_REF#refs/heads/}"

# A legacy run branch stacked on another leftover run branch is a chain: it is migrated, not landed.
if [[ "$TB" == orch/* ]]; then
  integ_sha="$GF_CUT"
  tb_sha="$(git rev-parse "$TB_REF")"
  while IFS= read -r oref; do
    [[ -n "$oref" && "$oref" != "$TB_REF" ]] || continue
    oname="${oref#refs/heads/}"
    case "${oname#orch/}" in */*/*|"") continue ;; */*) ;; *) continue ;; esac
    osha="$(git rev-parse "$oref")"
    if git merge-base --is-ancestor "$osha" "$tb_sha" && ! git merge-base --is-ancestor "$osha" "$integ_sha"; then
      die 3 E3 "$TB sits on a leftover run-branch chain ($oname); run migrate_run_chain.sh"
    fi
  done < <(git for-each-ref --format='%(refname)' refs/heads/orch/)
fi

land_or_die "$TB"
nothing_pushed
finish "$GF_LAND_STATE" "$GF_LAND_SHA" "$TB"
