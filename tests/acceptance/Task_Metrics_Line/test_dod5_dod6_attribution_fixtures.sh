#!/usr/bin/env bash
# DoD 5 (window + directory + role attribution, no titles) and DoD 6 (rework, non-coordinator gateway).
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
grep -qE 'title|description' "$SCRIPT" && fail "script reads title/description" || pass "script never reads title/description"
for h in oc cc ag; do
  fresh_case $h; use_$h; run_metrics >/dev/null
  eq "$h: decoys (other dir, before window, non-kit role) excluded" "$(vals)" "$EXPECT"
  eq "$h: rework = second builder run + planner resume" "$(jrow 'r["rework_rounds"]')" 2
  eq "$h: non-coordinator full gateway counted, skip-mode call not" "$(jrow 'json.dumps([r["full_gateway_min"],r["build_min"]])')" "[10.0, 30.0]"
done
for h in oc cc ag; do
  fresh_case lb_$h; use_$h
  mkdir -p "$CASE/tel/tasks"; printf '%s\n' '{"task":"Prev","project":"Proj","closed_at":"2026-11-20T10:12:00Z","run_id":"n/a","lead_time_min":1,"build_min":1,"gate_min":1,"full_gateway_min":1,"operator_wait_min":1,"rework_rounds":0,"harness":{"name":"n/a","models":"n/a"}}' > "$(ROWS)"
  run_metrics >/dev/null
  eq "$h: prior close bounds the window" "$(vals)" '[105.0,30.0,20.0,10.0,5.0,1]'
  eq "$h: two rows in file" "$(nrows)" 2
done
fresh_case dup; use_cc; run_metrics >/dev/null; OUT="$(run_metrics)"
eq "duplicate close: still one row" "$(nrows)" 1
grep -q duplicate-row "$CASE/tel/.write_failures.log" && pass "duplicate-row note" || fail "duplicate note"
finish
