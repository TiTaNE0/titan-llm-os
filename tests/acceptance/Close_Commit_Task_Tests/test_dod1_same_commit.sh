#!/usr/bin/env bash
# DoD 1: close commits spec files + test-verifier files in ONE task commit (interactive and orchestrator).
. "$(dirname "$0")/_lib.sh"
WANT="$(printf '%s\n' src/one.sh src/two.sh tests/acceptance/Whatever_Folder/fixtures/f.json tests/acceptance/Whatever_Folder/test_a.sh | sort)"

scenario Task_I; base="$(g rev-parse HEAD)"
ct "$REPO"
eq "interactive exit 0" "$RC" 0
eq "interactive: spec files + arbitrary-named test folder in commit" "$(committed)" "$WANT"
eq "interactive: exactly one commit" "$(g rev-parse HEAD~1)" "$base"
eq "interactive: on task branch" "$(g symbolic-ref --short HEAD)" "task/Task_I"

scenario Task_O; base="$(g rev-parse HEAD)"
ct "$REPO" --run-id run-x
eq "orchestrator exit 0" "$RC" 0
eq "orchestrator: files in commit" "$(committed orch/run-x/Task_O)" "$WANT"
eq "orchestrator: one commit on branch" "$(g rev-parse orch/run-x/Task_O~1)" "$base"

# tests-only close: listed files clean
mk_repo; mk_task Task_T; sleep 1; flip todo in_progress; sleep 1
mkdir -p "$REPO/tests/acc"; echo t > "$REPO/tests/acc/t.sh"
ct "$REPO"
eq "tests-only: exit 0" "$RC" 0
eq "tests-only: commit holds only the test" "$(committed)" "tests/acc/t.sh"
sha="$(g rev-parse HEAD)"; ct "$REPO"
has "tests-only rerun no-op" "$OUT" "COMMIT_SHA=none"
eq "tests-only rerun: no new commit" "$(g rev-parse HEAD)" "$sha"
finish
