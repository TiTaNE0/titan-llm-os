#!/usr/bin/env bash
# DoD 3: no model call / network, stores unchanged, best-effort failure never blocks.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
for s in 'curl' 'wget' 'http://' 'https://' 'claude -p' 'opencode run' 'gemini '; do
  grep -qF -- "$s" "$SCRIPT" && fail "script contains '$s'" || pass "script free of '$s'"
done
grep -q mkdtemp "$SCRIPT" && grep -q copy2 "$SCRIPT" && pass "opencode read via temp copy" || fail "temp copy missing"
snap() { (cd "$STORES" && find . | sort && find . -type f | sort | while IFS= read -r f; do cksum "$f"; done); }
B="$(snap)"
fresh_case a; use_oc; run_metrics >/dev/null; eq "oc fixture read" "$(vals)" "$EXPECT"
fresh_case b; use_cc; run_metrics >/dev/null
fresh_case c; use_ag; run_metrics >/dev/null
eq "stores byte-identical, no files added" "$(snap)" "$B"
eq "no leftover sqlite copy in TMPDIR" "$(ls "$TMP"/tmp* 2>/dev/null | wc -l | tr -d ' ')" 0
fresh_case d; use_cc; : > "$CASE/tel/tasks"
OUT="$(run_metrics)"; RC=$?
eq "write failure: exit 0" "$RC" 0
case "$OUT" in TASK_METRICS:*) pass "write failure: status line printed";; *) fail "status line: $OUT";; esac
eq "write failure: one task_metrics note" "$(grep -c 'task_metrics:' "$CASE/tel/.write_failures.log")" 1
fresh_case e; export TASK_METRICS_CLAUDE_PROJECTS="$TMP/none/missing"
run_metrics /nonexistent/task.md >/dev/null; eq "missing task file: exit 0" "$?" 0
finish
