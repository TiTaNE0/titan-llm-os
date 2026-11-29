#!/usr/bin/env bash
# DoD 2: identification is by in_progress_at + test tree; not folder name; pre-task and out-of-tree files never picked.
. "$(dirname "$0")/_lib.sh"

scenario S1; echo x > "$REPO/src/scratch.txt"; mkdir -p "$REPO/docs/tests" "$REPO/05_Content/a/tests"
echo h > "$REPO/docs/tests/helper.sh"; echo h > "$REPO/05_Content/a/tests/fx.json"; echo i > "$REPO/tests/ignored.log"
ct "$REPO"
c="$(committed)"
hasnt "pre-task file not committed" "$c" "tests/acceptance/Old/test_old.sh"
has "pre-task file still untracked" "$(untracked)" "tests/acceptance/Old/test_old.sh"
hasnt "nested non-root tests dir not picked" "$c" "docs/tests/helper.sh"
hasnt "operator-owned 05_Content tests not picked" "$c" "05_Content/a/tests/fx.json"
hasnt "non-test file not picked" "$c" "notes.txt"
hasnt "ignored file not committed" "$c" "tests/ignored.log"
hasnt "ignored file not reported" "$OUT" "ignored.log"

# stamp is written once, in frontmatter, and not changed by later transitions
mk_repo; mk_task Stamp
flip todo in_progress; a="$(grep '^in_progress_at:' "$TASKFILE")"
echo "$a" | grep -Eq '^in_progress_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' && pass "stamp format" || fail "stamp format ($a)"
sleep 1; flip in_progress blocked; flip blocked in_progress
eq "stamp unchanged" "$(grep '^in_progress_at:' "$TASKFILE")" "$a"
eq "stamp single" "$(grep -c '^in_progress_at:' "$TASKFILE")" 1
mk_task NoStamp; flip todo blocked
eq "todo->blocked adds no stamp" "$(grep -c '^in_progress_at:' "$TASKFILE")" 0

# no stamp: nothing extra
mk_repo; mk_task NoSt; mkdir -p "$REPO/tests"; echo t > "$REPO/tests/new_case.sh"; echo two > "$REPO/src/two.sh"
ct "$REPO"
eq "no stamp: test not committed" "$(committed)" "src/two.sh"
has "no stamp: reason" "$OUT" "TESTS: none added (start instant unavailable: no in_progress_at in task frontmatter)"
has "no stamp: COMMIT_TESTS=0" "$OUT" "COMMIT_TESTS=0"

# malformed
mk_repo; mk_task Bad 'in_progress_at: yesterday'; mkdir -p "$REPO/tests"; echo t > "$REPO/tests/n.sh"; echo two > "$REPO/src/two.sh"
ct "$REPO"
has "malformed reason" "$OUT" "TESTS: none added (start instant unavailable: in_progress_at malformed: yesterday)"
eq "malformed: no extra" "$(committed)" "src/two.sh"

# future stamp
mk_repo; mk_task Fut "in_progress_at: $(date -u -v+1H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '+1 hour' +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "$REPO/tests"; echo t > "$REPO/tests/n.sh"; echo two > "$REPO/src/two.sh"
ct "$REPO"
has "future: none found" "$OUT" "TESTS: none found"
eq "future: no extra" "$(committed)" "src/two.sh"
git -C "$REPO" log -1 --format=%B | grep -q '^Acceptance tests: none found' && pass "future body" || fail "future body"

# quoted stamp accepted
mk_repo; mk_task Quo; sleep 1; flip todo in_progress; sleep 1
sed -i.bak -E 's/^in_progress_at: (.*)$/in_progress_at: "\1"/' "$TASKFILE"; rm -f "$TASKFILE.bak"
mkdir -p "$REPO/tests"; echo t > "$REPO/tests/n.sh"; echo two > "$REPO/src/two.sh"
ct "$REPO"
has "quoted stamp picks file" "$(committed)" "tests/n.sh"
finish
