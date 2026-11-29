#!/usr/bin/env bash
# DoD 3: unrelated dirty/untracked files still reported out-of-list and not committed; existing suites pass.
. "$(dirname "$0")/_lib.sh"
scenario U; echo x > "$REPO/src/scratch.txt"; echo dirty >> "$REPO/README.md"
ct "$REPO"
c="$(committed)"
hasnt "untracked unrelated not committed" "$c" "notes.txt"
hasnt "untracked src unrelated not committed" "$c" "src/scratch.txt"
hasnt "tracked-dirty unrelated not committed" "$c" "README.md"
for p in notes.txt src/scratch.txt README.md tests/acceptance/Old/test_old.sh; do has "WARN_OUT_OF_LIST $p" "$OUT" "WARN_OUT_OF_LIST: $p"; done
hasnt "test folder not reported out-of-list" "$OUT" "WARN_OUT_OF_LIST: tests/acceptance/Whatever_Folder"
hasnt "nothing swept" "$OUT" "swept into commit"
eq "unrelated untracked remain" "$(untracked | grep -c -e notes.txt -e scratch.txt)" 2

# staged unrelated path still refused (E3), unchanged
scenario St; echo s > "$REPO/staged.txt"; g add staged.txt; ct "$REPO"
eq "staged outside list: refusal exit 3" "$RC" 3
eq "refusal: empty stdout" "$OUT" ""

# existing suites
if [ -z "${ACC_NO_SUITES:-}" ]; then
  (cd "$VAULT" && bash tests/test_commit_task.sh >/dev/null 2>&1) && pass "tests/test_commit_task.sh" || fail "tests/test_commit_task.sh"
  (cd "$VAULT" && bash tests/acceptance_commit_task.sh >/dev/null 2>&1) && pass "tests/acceptance_commit_task.sh" || fail "tests/acceptance_commit_task.sh"
fi
finish
