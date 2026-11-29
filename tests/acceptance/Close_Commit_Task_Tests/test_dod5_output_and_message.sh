#!/usr/bin/env bash
# DoD 5: stdout and commit body state how many tests were added, or that none were found and why.
. "$(dirname "$0")/_lib.sh"
scenario M
ct "$REPO"
eq "first stdout line is COMMIT_BRANCH" "$(printf '%s\n' "$OUT" | head -1 | cut -d= -f1)" "COMMIT_BRANCH"
eq "COMMIT_TESTS=2" "$(printf '%s\n' "$OUT" | grep '^COMMIT_TESTS=')" "COMMIT_TESTS=2"
eq "COMMIT_TESTS directly after COMMIT_STAGED" "$(printf '%s\n' "$OUT" | sed -n 4p | cut -d= -f1)" "COMMIT_TESTS"
eq "exactly one TESTS: line" "$(ocount '^TESTS:')" 1
has "TESTS: count line" "$OUT" "TESTS: 2 test file(s) added to the commit"
has "TEST_ADDED a" "$OUT" "TEST_ADDED: tests/acceptance/Whatever_Folder/fixtures/f.json"
has "TEST_ADDED b" "$OUT" "TEST_ADDED: tests/acceptance/Whatever_Folder/test_a.sh"
eq "TEST_ADDED lines = 2" "$(ocount '^TEST_ADDED:')" 2
body="$(g log -1 --format=%B)"
eq "body Acceptance tests line once" "$(printf '%s\n' "$body" | grep -c '^Acceptance tests: 2 file(s) created after in_progress_at ')" 1
eq "body has exactly one Acceptance line" "$(printf '%s\n' "$body" | grep -c '^Acceptance tests:')" 1
has "Closes line retained" "$body" "Closes [[M]] via /close_task."

# none found, stamp usable
mk_repo; mk_task NF; sleep 1; flip todo in_progress; sleep 1; echo two > "$REPO/src/two.sh"
ct "$REPO"
has "none found stdout" "$OUT" "TESTS: none found (no untracked test-tree file created at or after in_progress_at"
has "none found COMMIT_TESTS=0" "$OUT" "COMMIT_TESTS=0"
g log -1 --format=%B | grep -q '^Acceptance tests: none found (no untracked test-tree file created after in_progress_at ' && pass "none found body" || fail "none found body"

# unavailable: body states why; orchestrator variant too
mk_repo; mk_task NS; echo two > "$REPO/src/two.sh"
ct "$REPO" --run-id run-q
g log -1 --format=%B orch/run-q/NS | grep -q '^Acceptance tests: none added (start instant unavailable: no in_progress_at in task frontmatter)\.$' && pass "unavailable body" || fail "unavailable body"
g log -1 --format=%B orch/run-q/NS | grep -q '^Orchestrator run: run-q' && pass "orchestrator line kept" || fail "orchestrator line kept"

# no-op rerun
ct "$REPO" --run-id run-q
has "noop COMMIT_TESTS=0" "$OUT" "COMMIT_TESTS=0"
eq "noop one TESTS line" "$(ocount '^TESTS:')" 1
finish
