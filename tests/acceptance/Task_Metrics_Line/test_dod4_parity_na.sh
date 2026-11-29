#!/usr/bin/env bash
# DoD 4: identical shape and values across harnesses; n/a, never 0 or blank.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
KEYS=""
for h in oc cc ag; do
  fresh_case $h; use_$h; run_metrics >/dev/null
  eq "$h: values" "$(vals)" "$EXPECT"
  k="$(jrow '",".join(r)+"/"+",".join(r["harness"])')"; [ -z "$KEYS" ] && KEYS="$k"
  eq "$h: key parity" "$k" "$KEYS"
  eq "$h: harness name" "$(jrow 'r["harness"]["name"]')" "$(case $h in oc) echo opencode;; cc) echo claude-code;; ag) echo antigravity;; esac)"
  eq "$h: models" "$(jrow 'json.dumps(r["harness"]["models"],sort_keys=True,separators=(",",":"))')" '{"builder":"m-builder","planner":"m-planner","test-verifier":"m-tv","validator":"m-val"}'
done
fresh_case empty; run_metrics >/dev/null
eq "empty stores: all n/a" "$(vals)" '["n/a","n/a","n/a","n/a","n/a","n/a"]'
eq "empty stores: harness n/a" "$(jrow 'json.dumps(r["harness"],separators=(",",":"))')" '{"name":"n/a","models":"n/a"}'
grep -q no-subagent-runs "$CASE/tel/.write_failures.log" && pass "note no-subagent-runs" || fail "note missing"
fresh_case bad; python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("create table other(x)"); c.commit()' "$TMP/bad.db"
export TASK_METRICS_OPENCODE_DB="$TMP/bad.db"; OUT="$(run_metrics)"; eq "bad layout: exit-safe status" "${OUT%%:*}" TASK_METRICS
eq "bad layout: all n/a" "$(vals)" '["n/a","n/a","n/a","n/a","n/a","n/a"]'
grep -q 'layout:opencode' "$CASE/tel/.write_failures.log" && pass "note layout:opencode" || fail "layout note"
fresh_case agna; use_ag ag_na; run_metrics >/dev/null
eq "antigravity unknown gateway duration: full_gateway n/a, others intact" "$(jrow 'json.dumps([r["full_gateway_min"],r["gate_min"],r["build_min"]])')" '["n/a", 31.0, 30.0]'
finish
