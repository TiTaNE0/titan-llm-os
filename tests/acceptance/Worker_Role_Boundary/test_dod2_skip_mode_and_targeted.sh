#!/usr/bin/env bash
# DoD 2: gateway skip mode and non-done status flips keep working for a worker.
. "$(dirname "$0")/_lib.sh"
FG_SKIP_SUITES=1 atom run_gateway builder
eq "worker + header-named skip env: exit 0" "$RC" 0
case "$OUT" in *GATEWAY_EXIT=0*) pass "GATEWAY_EXIT=0" ;; *) fail "no GATEWAY_EXIT=0: $OUT" ;; esac
[ -e "$MARK/skip" ] && [ ! -e "$MARK/full" ] && pass "ran in skip mode" || fail "skip/full markers wrong"
rm -f "$MARK"/skip
FG_SKIP_SUITES=0 atom run_gateway builder; eq "skip env =0 still refused" "$RC" 4
atom run_gateway builder; eq "unset still refused" "$RC" 4
ACC_SKIP_GATEWAY=1 atom run_gateway builder; eq "unnamed skip env (ACC_SKIP_GATEWAY) refused" "$RC" 4
(cd "$P" && FG_SKIP_SUITES=1 bash tests/fixture_gate.sh); eq "worker runs gateway command directly" "$?" 0
mk_task todo
atom set_task_status builder --from-status todo --to-status in_progress
eq "worker todo->in_progress exit 0" "$RC" 0
grep -q '^status: in_progress' "$TASK" && pass "status flipped" || fail "status not flipped"
finish
