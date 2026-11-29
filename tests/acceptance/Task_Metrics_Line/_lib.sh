#!/usr/bin/env bash
# Shared setup for Task_Metrics_Line acceptance tests. Everything runs in a mktemp tree with
# HOME redirected; the live vault telemetry and every harness store are never touched.
set -uo pipefail
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT="$VAULT/.scripts/task_metrics_line.sh"
unset TITAN_SESSION_ID TELEMETRY_DIR
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export TZ=UTC HOME="$TMP/home" TASK_METRICS_NOW=2026-11-20T12:00:00Z ACC_SKIP_GATEWAY=1
mkdir -p "$HOME" "$TMP/none" "$TMP/empty_cc" "$TMP/empty_ag"
FAILED=0
pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1" >&2; FAILED=1; }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1 (got '$2', want '$3')"; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

PROJ="$TMP/proj"; STORES="$TMP/stores"
mkdir -p "$PROJ/tests" "$STORES"
printf '#!/usr/bin/env bash\n# FG_SKIP_SUITES=1 skips the suite loops.\nexit 0\n' > "$PROJ/tests/test_fixture_gate.sh"
python3 -I "$HERE/gen_fixtures.py" "$STORES" "$PROJ" || { echo "fixture generation failed" >&2; exit 1; }

mkdir -p "$TMP/v/02_Tasks/Proj"
TASK="$TMP/v/02_Tasks/Proj/Task A.md"
cat > "$TASK" <<'T'
---
project: [[Proj]]
status: in_progress
priority: medium
created: 2026-11-20
type: task
orchestrator_run_id: run-20261120T095900Z
---

# Task: Task A

## Verification Gateway

**Test Command:** `bash tests/test_fixture_gate.sh`
T
SEED='{"ts":"2026-11-20T10:05:00Z","macro":"invoke_planner","status":"success","duration_ms":300000,"error_class":null,"persona":"Executioner","task":"Task A"}'
fresh_case() {
  CASE="$TMP/case_$1"; mkdir -p "$CASE/tel" "$CASE/digest"
  printf '%s\n' "$SEED" > "$CASE/tel/2026-11.jsonl"
  export TELEMETRY_DIR="$CASE/tel" TASK_METRICS_DIGEST_DIR="$CASE/digest"
  export TASK_METRICS_OPENCODE_DB="$TMP/none/opencode.db" TASK_METRICS_CLAUDE_PROJECTS="$TMP/empty_cc" TASK_METRICS_ANTIGRAVITY_BRAIN="$TMP/empty_ag"
}
use_oc() { export TASK_METRICS_OPENCODE_DB="$STORES/oc/opencode.db"; }
use_cc() { export TASK_METRICS_CLAUDE_PROJECTS="$STORES/cc"; }
use_ag() { export TASK_METRICS_ANTIGRAVITY_BRAIN="$STORES/${1:-ag}"; }
run_metrics() { (cd "$PROJ" && bash "$SCRIPT" --task-path "${1:-$TASK}" --project-dir "$PROJ" 2>/dev/null); }
ROWS() { echo "$CASE/tel/tasks/2026-11.jsonl"; }
# jrow <field-expr>: python expression over last row r
jrow() { python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1]) if l.strip()][-1]; print(eval(sys.argv[2]))' "$(ROWS)" "$1"; }
vals() { jrow 'json.dumps([r[k] for k in ("lead_time_min","build_min","gate_min","full_gateway_min","operator_wait_min","rework_rounds")],separators=(",",":"))'; }
nrows() { cat "$(ROWS)" 2>/dev/null | grep -c . ; }
EXPECT='[119.8,30.0,31.0,10.0,5.0,2]'
