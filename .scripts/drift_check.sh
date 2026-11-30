#!/usr/bin/env bash
# drift_check.sh
#
# Rule 6 drift check, run once per tick for the task about to be dispatched. Trial-merges
# the base branch into the task's epic branch in memory (lib_git_flow_publish.sh
# gf_trial_merge, throw-away object directory), so no file, ref, index or object of the
# project repo changes. No conflict: prints nothing. A real conflict is queued once per
# base-branch tip through queue_attention.sh (state drift_conflict) and one DRIFT line is
# printed. Work continues either way: the script always exits 0.
#
# Read-only before the trial: rev-parse, show-ref, symbolic-ref -q, merge-base, all under
# GIT_OPTIONAL_LOCKS=0. Never runs status, merge, switch, update-ref, fetch or push.
# Persona Gate: any (the queue write is gated inside queue_attention). Telemetry: none.
#
# Usage: drift_check.sh --task-path <task.md> [--run-id <id>] [--queue-file <path>]
# Run from inside the project repo.
# stdout: empty, or exactly one line
#   DRIFT: epic/<slug> conflicts with <base> <short tip> (<files>); queued drift_conflict
# stderr: at most one line `WARN: drift check skipped: <reason>`.
set -uo pipefail
export GIT_OPTIONAL_LOCKS=0

skip() { echo "WARN: drift check skipped: $(printf '%s' "$1" | tr '\n' ' ')" >&2; exit 0; }
quiet() { exit 0; }

TASK_PATH=""; RUN_ID=""; QUEUE_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --task-path)  [[ $# -ge 2 ]] || skip "missing value for $1"; TASK_PATH="$2"; shift 2 ;;
    --run-id)     [[ $# -ge 2 ]] || skip "missing value for $1"; RUN_ID="$2"; shift 2 ;;
    --queue-file) [[ $# -ge 2 ]] || skip "missing value for $1"; QUEUE_FILE="$2"; shift 2 ;;
    *)            skip "unknown arg: $1" ;;
  esac
done
[[ -n "$TASK_PATH" ]] || skip "--task-path is required"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"
source "$SCRIPT_DIR/lib_git_flow_publish.sh"

case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
[[ -f "$TASK_PATH" ]] || skip "task file not found: $TASK_PATH"
TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || skip "not inside a git work tree"
cd "$TOP" || skip "cannot enter $TOP"

git rev-parse --verify -q HEAD >/dev/null 2>&1 || quiet
git symbolic-ref -q HEAD >/dev/null 2>&1 || quiet

gf_resolve "$TASK_PATH" || skip "${GF_ERR:-cannot resolve the integration branch}"
[[ "$GF_KIND" == "epic" ]] || quiet
EPIC_REF="refs/heads/$GF_INTEG"
git show-ref --verify --quiet "$EPIC_REF" || quiet

BT="$(git rev-parse "$GF_BASE_REF^{commit}" 2>/dev/null)" || quiet
git merge-base --is-ancestor "$BT" "$EPIC_REF" 2>/dev/null && quiet

gf_trial_merge "$EPIC_REF" "$GF_BASE_REF" || skip "$GF_ERR"
[[ "$GF_TRIAL" == "conflict" ]] || quiet

QUEUE="${QUEUE_FILE:-$VAULT_DIR/Needs_Attention.md}"
if [[ -f "$QUEUE" ]] && awk -v a="[[$GF_EPIC]]" -v b="| state: drift_conflict |" -v c="base-tip: $BT" '
     index($0, a) && index($0, b) && index($0, c) { found = 1; exit }
     END { exit found ? 0 : 1 }' "$QUEUE"; then
  quiet
fi

REASON="$GF_INTEG conflicts with $GF_BASE_NAME at base-tip: $BT ($GF_TRIAL_FILES); resolve at publication"
QA_ARGS=(--task "[[$GF_EPIC]]" --state drift_conflict --source orchestrator
         --run-id "${RUN_ID:-null}" --reason "$REASON" --source-persona Executioner)
if [[ -n "$QUEUE_FILE" ]]; then QA_ARGS+=(--queue-file "$QUEUE_FILE"); fi
if ! QA_ERR="$("$SCRIPT_DIR/queue_attention.sh" "${QA_ARGS[@]}" 2>&1 >/dev/null)"; then
  skip "queue write failed: $(printf '%s\n' "$QA_ERR" | awk 'NF { l = $0 } END { print l }')"
fi
echo "DRIFT: $GF_INTEG conflicts with $GF_BASE_NAME ${BT:0:7} ($GF_TRIAL_FILES); queued drift_conflict"
exit 0
