#!/usr/bin/env bash
# DoD 1 (storage) and DoD 2 (row content): one row per close, digest line, git-ignore, no content leaks.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
fresh_case a; use_cc
OUT="$(run_metrics)"; RC=$?
eq "exit 0" "$RC" 0
eq "status line" "$OUT" "TASK_METRICS: wrote $CASE/tel/tasks/2026-11.jsonl"
eq "exactly one row" "$(nrows)" 1
eq "top-level telemetry glob file untouched" "$(wc -l < "$CASE/tel/2026-11.jsonl" | tr -d ' ')" 1
eq "exactly the seven values plus identifiers, in order" "$(jrow '",".join(r)')" "task,project,closed_at,run_id,lead_time_min,build_min,gate_min,full_gateway_min,operator_wait_min,rework_rounds,harness"
eq "harness keys" "$(jrow '",".join(r["harness"])')" "name,models"
eq "task and project" "$(jrow 'r["task"]+"|"+r["project"]+"|"+r["run_id"]+"|"+r["closed_at"]')" "Task A|Proj|run-20261120T095900Z|2026-11-20T12:00:00Z"
eq "every metric is number or n/a" "$(jrow 'all(isinstance(r[k],(int,float)) or r[k]=="n/a" for k in ("lead_time_min","build_min","gate_min","full_gateway_min","operator_wait_min","rework_rounds"))')" True
DG="$CASE/digest/run-20261120T095900Z.md"
eq "one digest line for the task" "$(grep -c 'task_metrics \[\[Task A\]\]' "$DG")" 1
grep -qF "full_gateway_min=10.0" "$DG" && pass "digest has full_gateway_min=10.0" || fail "digest line values"
eq "file set" "$(cd "$CASE" && find . -type f | sort | tr '\n' ' ')" "./digest/run-20261120T095900Z.md ./tel/2026-11.jsonl ./tel/tasks/2026-11.jsonl "
EV="$(cat "$(ROWS)" "$DG" "$CASE/tel/.write_failures.log" 2>/dev/null)"
for s in SECRET-PROMPT-SENTINEL tests/test_fixture_gate.sh run_gateway; do
  printf '%s' "$EV" | grep -qF -- "$s" && fail "leak of $s" || pass "no '$s' in output"
done
eq "project dir gained no files" "$(cd "$PROJ" && find . -type f | sort | tr '\n' ' ')" "./tests/test_fixture_gate.sh "
fresh_case b; use_cc
mkdir -p "$TMP/v2/02_Tasks/Proj"; grep -v '^orchestrator_run_id' "$TASK" > "$TMP/v2/02_Tasks/Proj/Task A.md"
run_metrics "$TMP/v2/02_Tasks/Proj/Task A.md" >/dev/null
eq "no run stamp: run_id n/a" "$(jrow 'r["run_id"]')" "n/a"
eq "no run stamp: no digest created" "$(find "$CASE/digest" -type f | wc -l | tr -d ' ')" 0
grep -qxF '04_Logs/Telemetry/tasks/' "$VAULT/.gitignore" && pass ".gitignore has tasks/ line" || fail ".gitignore line"
git -C "$VAULT" check-ignore -q 04_Logs/Telemetry/tasks/2026-11.jsonl && pass "tasks file is ignored by git" || fail "tasks file not ignored"
finish
