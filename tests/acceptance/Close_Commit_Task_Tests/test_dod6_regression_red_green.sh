#!/usr/bin/env bash
# DoD 6: sandbox repo: spec lists two sources, test folder created after task start, unrelated untracked file.
# Green on the fix; red proof re-runs the scenario against the pre-fix script (git HEAD copy).
. "$(dirname "$0")/_lib.sh"
scenario R; base="$(g rev-parse HEAD)"
ct "$REPO"
want="$(printf '%s\n' src/one.sh src/two.sh tests/acceptance/Whatever_Folder/fixtures/f.json tests/acceptance/Whatever_Folder/test_a.sh | sort)"
eq "commit holds two sources + test folder" "$(committed)" "$want"
has "unrelated file still untracked" "$(untracked)" "notes.txt"
eq "single commit" "$(g rev-parse HEAD~1)" "$base"

if [ -z "${COMMIT_TASK_SRC:-}" ]; then
  git -C "$VAULT" show HEAD:.scripts/commit_task.sh > "$TMP/pre_fix.sh" 2>/dev/null
  if grep -q 'COMMIT_TESTS' "$TMP/pre_fix.sh"; then
    echo "note: HEAD copy already contains the fix; red proof skipped" >&2
  else
    out="$(COMMIT_TASK_SRC="$TMP/pre_fix.sh" bash "$HERE/test_dod6_regression_red_green.sh" 2>&1)" && rc=0 || rc=$?
    [ "$rc" -ne 0 ] && pass "red on pre-fix script" || fail "scenario passes on pre-fix script (not a regression test)"
  fi
fi
finish
