#!/usr/bin/env bash
# DoD 4: project repo other than the vault, run from a subdirectory, colocated tests, bash 3.2, no harness env.
. "$(dirname "$0")/_lib.sh"
mkdir -p "$TMP/shim"; ln -s /bin/bash "$TMP/shim/bash"; export PATH="$TMP/shim:$PATH"
env | grep -Ei 'CLAUDE|OPENCODE|ANTIGRAVITY|GEMINI' >/dev/null && echo "note: harness env present in parent" >&2
mk_repo; mkdir -p "$REPO/sub" "$REPO/pkg"; echo s > "$REPO/sub/s.txt"; g add -A; g commit -q -m sub
mk_task Other; sleep 1; flip todo in_progress; sleep 1
echo two > "$REPO/src/two.sh"
mkdir -p "$REPO/tests" "$REPO/docs/tests"
echo 1 > "$REPO/tests/login.test.ts"; echo 2 > "$REPO/sub/widget.test.ts"; echo 3 > "$REPO/pkg/x_test.go"; echo 4 > "$REPO/docs/tests/helper.sh"; echo 5 > "$REPO/tests/ignored.log"
echo "$BASH_VERSION" | grep -q . ; /bin/bash --version | head -1 | grep -q 'version 3' && pass "bash 3.2 shim" || echo "note: /bin/bash not 3.x" >&2
ct "$REPO/sub"
eq "exit 0 from subdir" "$RC" 0
c="$(committed)"
for p in tests/login.test.ts sub/widget.test.ts pkg/x_test.go src/two.sh; do has "committed $p" "$c" "$p"; done
hasnt "docs/tests/helper.sh not committed" "$c" "docs/tests/helper.sh"
has "docs/tests/helper.sh reported" "$OUT" "WARN_OUT_OF_LIST: docs/tests/helper.sh"
hasnt "ignored not committed" "$c" "ignored.log"
hasnt "ignored not reported" "$OUT" "ignored.log"
eq "stdout has COMMIT_TESTS=3" "$(printf '%s\n' "$OUT" | grep '^COMMIT_TESTS=')" "COMMIT_TESTS=3"
finish
