#!/usr/bin/env bash
# loop_counter.sh
#
# Generic per-(run id, task, loop) cap counter. It moves iteration control out of the
# model's memory and onto recorded state: each call charges one unit against a budget
# kept in a state file, so a loop halts because the disk says the cap is spent, not
# because the model counted its own iterations.
#
# Rule: --max N means N grants. The N+1th call exits 3 (cap spent). --max 0 grants nothing.
# Each call persists count = stored + 1, including on exit 3, so the file records every
# charge request.
#
# Loop names (closed vocabulary; any other value is exit 2 so a typo cannot mint a budget):
#   test_verifier  caller /execute_task Step 11, --max 2 (two fix cycles); exit 3 -> E5
#   pm_decision    PRD v2.1 s4.3 per-task cap, --max 2; an exhausted cap defers the task, not the run
#   council        PRD v2.1 s4.3 per-task cap, --max 2; same deferral semantics
#   arbitration    PRD v2.1 s4.3 per-task cap, --max 1; same deferral semantics
#
# Budget keying: one budget per (run id, task, loop). Interactive callers pass a
# per-invocation id. Same-run re-entry (crash resume, builder retry, failure-panel
# RETRY_BUILD) shares the budget on purpose: the budget belongs to the dispatch.
#
# Known debt: state files accumulate in 04_Logs/Orchestrator/, one per run x task x loop,
# with no sweep (same as .panel_convened.*).
#
# Contract: Tool_Registry.md § loop_counter (registration deferred to /graduate).
# Persona Gate: any (operational guard). Telemetry: none. Calls no other atom.
#
# Exit codes:
#   0  granted (count <= max); stdout LOOP_COUNT=<count> then LOOP_MAX=<max>
#   2  invalid args, corrupt state, unwritable state dir, busy lock or write failure (E2);
#      nothing is written and no lock is left behind
#   3  cap spent (count > max); same stdout, plus one E3 line on stderr

set -euo pipefail

usage() {
  echo "Usage: $(basename "$0") --task <name> --run-id <id> --loop <test_verifier|pm_decision|council|arbitration> --max <N> [--state-file <path>]"
}

die2() { echo "E2: $1" >&2; exit 2; }

TASK=""; RUN_ID=""; LOOP=""; MAX=""; STATE_FILE=""
HAVE_TASK=0; HAVE_RID=0; HAVE_LOOP=0; HAVE_MAX=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --task|--run-id|--loop|--max|--state-file)
      [[ $# -ge 2 ]] || die2 "flag $1 requires a value"
      case "$1" in
        --task)       TASK="$2"; HAVE_TASK=1 ;;
        --run-id)     RUN_ID="$2"; HAVE_RID=1 ;;
        --loop)       LOOP="$2"; HAVE_LOOP=1 ;;
        --max)        MAX="$2"; HAVE_MAX=1 ;;
        --state-file) STATE_FILE="$2" ;;
      esac
      shift 2 ;;
    *) die2 "unknown arg: $1" ;;
  esac
done

[[ $HAVE_TASK -eq 1 && $HAVE_RID -eq 1 && $HAVE_LOOP -eq 1 && $HAVE_MAX -eq 1 ]] \
  || die2 "--task, --run-id, --loop and --max are required"
[[ -n "$TASK" && -n "$RUN_ID" ]] || die2 "--task and --run-id must be non-empty"
case "$LOOP" in
  test_verifier|pm_decision|council|arbitration) ;;
  *) die2 "unknown loop name: $LOOP" ;;
esac
[[ "$MAX" =~ ^[0-9]+$ ]] || die2 "--max must be a non-negative integer"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
SAFE_RID="${RUN_ID//[^A-Za-z0-9._-]/_}"
SAFE_TASK="${TASK//[^A-Za-z0-9._-]/_}"
STATE_FILE="${STATE_FILE:-$VAULT_DIR/04_Logs/Orchestrator/.loop_count.$SAFE_RID.$SAFE_TASK.$LOOP}"
LOCK_DIR="$STATE_FILE.lock"
STATE_DIR="$(dirname "$STATE_FILE")"

# Corrupt state must fail before anything is created or written, and is never reset to 0.
STORED=0
if [[ -f "$STATE_FILE" ]]; then
  RAW="$(cat "$STATE_FILE" 2>/dev/null)" || die2 "cannot read state file"
  [[ "$RAW" =~ ^[0-9]+$ ]] || die2 "state file is not a single integer: $STATE_FILE"
fi

mkdir -p "$STATE_DIR" 2>/dev/null || die2 "cannot create state dir"

HAVE_LOCK=0
TMPF=""
cleanup() {
  [[ -n "$TMPF" ]] && rm -f "$TMPF"
  [[ $HAVE_LOCK -eq 1 ]] && rmdir "$LOCK_DIR" 2>/dev/null
  return 0
}
trap cleanup EXIT

acquire_lock() {
  local i=0 reaped=0
  while [[ $i -lt 50 ]]; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then HAVE_LOCK=1; return 0; fi
    if [[ $reaped -eq 0 && -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +1 2>/dev/null)" ]]; then
      reaped=1
      rmdir "$LOCK_DIR" 2>/dev/null || true
      continue
    fi
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

acquire_lock || die2 "lock busy: $LOCK_DIR"

# Re-read under the lock: another caller may have charged since the pre-check.
if [[ -f "$STATE_FILE" ]]; then
  RAW="$(cat "$STATE_FILE" 2>/dev/null)" || die2 "cannot read state file"
  [[ "$RAW" =~ ^[0-9]+$ ]] || die2 "state file is not a single integer: $STATE_FILE"
  STORED=$((10#$RAW))
fi

COUNT=$((STORED + 1))
TMPF="$(mktemp "$STATE_DIR/.loop_count.tmp.XXXXXX" 2>/dev/null)" || die2 "cannot create temp file"
printf '%s\n' "$COUNT" > "$TMPF" 2>/dev/null || die2 "cannot write temp file"
mv -f "$TMPF" "$STATE_FILE" 2>/dev/null || die2 "cannot rename state file"
TMPF=""

echo "LOOP_COUNT=$COUNT"
echo "LOOP_MAX=$MAX"

if [[ $COUNT -gt $MAX ]]; then
  echo "E3: $LOOP cap spent for $TASK (run $RUN_ID): $COUNT > $MAX" >&2
  exit 3
fi
exit 0
