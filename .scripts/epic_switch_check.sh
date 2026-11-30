#!/usr/bin/env bash
# epic_switch_check.sh
#
# Rule 9 check before a task starts: refuses a task of a published epic, and refuses a
# switch to another integration branch unless the tree is clean (no staged or unstaged
# tracked change, no untracked file outside the ignore rules). Only checks: the caller
# does the switch. Read-only. Persona Gate: any. Telemetry: none.
#
# Usage: epic_switch_check.sh --task-path <task.md>   (run from inside the project repo)
# Exit 0 prints SWITCH_TARGET=<branch> and SWITCH=<none|needed>; exit 3 prints one stderr
# line with the remedy; exit 1 when the task file or the git work tree is missing.
set -uo pipefail
export GIT_OPTIONAL_LOCKS=0

die() { echo "$2: $(printf '%s' "$3" | tr '\n' ' ')" >&2; exit "$1"; }

TASK_PATH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --task-path) [[ $# -ge 2 ]] || die 3 E3 "missing value for $1"; TASK_PATH="$2"; shift 2 ;;
    *)           die 3 E3 "unknown arg: $1" ;;
  esac
done
[[ -n "$TASK_PATH" ]] || die 3 E3 "--task-path is required"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"
source "$SCRIPT_DIR/lib_git_flow_publish.sh"

case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
[[ -f "$TASK_PATH" ]] || die 1 E1 "task file not found: $TASK_PATH"
TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die 1 E1 "not inside a git work tree"
cd "$TOP" || die 1 E1 "cannot enter $TOP"

gf_resolve "$TASK_PATH" || die 3 E3 "$GF_ERR"
if [[ "$GF_KIND" == "epic" && -n "$(gf_published_sha "${GF_INTEG#epic/}")" ]]; then
  die 3 E3 "epic $GF_EPIC was published; a published epic is never reopened (rule 9): give the task a new epic or epic: none"
fi

CUR="$(git symbolic-ref -q --short HEAD 2>/dev/null || true)"
if [[ -n "$CUR" && ( "$CUR" == "$GF_SWITCH_TARGET" || "$CUR" == "$GF_INTEG" ) ]]; then
  printf 'SWITCH_TARGET=%s\nSWITCH=none\n' "$GF_SWITCH_TARGET"
  exit 0
fi
if ! gf_clean_tree; then
  die 3 E3 "$GF_ERR; switching to $GF_SWITCH_TARGET for $(basename "$TASK_PATH" .md) requires a clean index and no untracked files outside the ignore rules (rule 9)"
fi
printf 'SWITCH_TARGET=%s\nSWITCH=needed\n' "$GF_SWITCH_TARGET"
exit 0
