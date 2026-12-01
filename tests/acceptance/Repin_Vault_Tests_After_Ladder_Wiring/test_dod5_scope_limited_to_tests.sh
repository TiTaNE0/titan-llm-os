#!/usr/bin/env bash
# DoD 5: edits are limited to files under tests/ in the vault. Nothing under 03_Brain, no kit command text,
# no live Needs_Attention.md; the kernel Transition bullet is a pending /graduate follow-up, not edited.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
cd "$VAULT" || exit 1

# The global working-tree scope checks only describe this task while its diff is uncommitted. Once HEAD holds
# the gateway, any later task may add tests or .scripts atoms, so those checks stand down.
if git cat-file -e HEAD:tests/test_repin_ladder_wiring.sh 2>/dev/null; then
  pass "task is committed: scope checks (protected paths, tracked and untracked test edits, kit tracked changes) skipped"
else
  # every changed or new path outside tests/ must be outside the protected set (the user's own dirty
  # files such as Welcome.md or 05_Content/ are not this task's and are allowed to exist, never to be added by it)
  PROTECTED='^(03_Brain/|\.scripts/|00_Templates/|\.claude/|\.agent/|02_Tasks/|04_Logs/|01_Projects/|Needs_Attention\.md|AGENTS\.md|CLAUDE\.md|TiTan_LLM_OS_Board\.md|CODEMAP\.md)'
  changed="$(git status --porcelain --untracked-files=all | sed -E 's/^.{3}//')"
  # the resolution ladder appends decision lines to 04_Logs/Decisions/ on every task, so that folder is not a scope breach
  prot="$(grep -vE '^04_Logs/Decisions/' <<< "$changed" | grep -E "$PROTECTED" || true)"
  [ -z "$prot" ] && pass "no changed path in the protected set (03_Brain, .scripts, templates, tasks, queue, entrypoints)" || fail "protected paths changed: $(tr '\n' '|' <<< "$prot")"
  eq "git reports no change under 03_Brain" "$(git status --porcelain -- 03_Brain | wc -l | tr -d ' ')" 0
  eq "git reports no change to Needs_Attention.md" "$(git status --porcelain -- Needs_Attention.md | wc -l | tr -d ' ')" 0

  # the task's own tracked-file edits are exactly the six repinned tests (plus the new test files)
  tracked="$(git diff --name-only HEAD -- tests)"
  extra="$(grep -vxF -f <(printf '%s\n' "${EDITED[@]}") <<< "$tracked" || true)"
  [ -z "$extra" ] && pass "tracked edits under tests/ are limited to the six repinned tests" || fail "unexpected tracked test edits: $(tr '\n' '|' <<< "$extra")"
  untracked="$(git ls-files --others --exclude-standard -- tests | grep -vE '^tests/(test_repin_ladder_wiring\.sh|acceptance/Repin_Vault_Tests_After_Ladder_Wiring/)' || true)"
  [ -z "$untracked" ] && pass "untracked files under tests/ are only the new gateway and this acceptance folder" || fail "unexpected untracked test files: $(tr '\n' '|' <<< "$untracked")"

  # kit repo: no tracked file modified; command text matches the merged ladder-wiring state
  KG="$(git -C "$KIT" status --porcelain --untracked-files=no | wc -l | tr -d ' ')"
  eq "kit repo has no modified tracked file" "$KG" 0
fi

# durable: the task's own files exist whatever the working-tree state
[ -f "$VAULT/tests/test_repin_ladder_wiring.sh" ] && pass "gateway tests/test_repin_ladder_wiring.sh exists" || fail "gateway missing"
for t in _lib.sh run_all.sh test_dod1_previously_red_suites_green.sh test_dod2_pins_repointed_not_weakened.sh test_dod3_sigpipe_safe_helpers.sh test_dod4_red_controls.sh test_dod5_scope_limited_to_tests.sh test_dod6_gateway_green_and_queue_untouched.sh; do
  [ -f "$ACC/Repin_Vault_Tests_After_Ladder_Wiring/$t" ] && pass "task acceptance file exists: $t" || fail "task acceptance file missing: $t"
done
in_file "$EXEC_MD" '## Resolution ladder' && pass "kit execute_task.md still carries the Resolution ladder text the pins target" || fail "kit execute_task.md lost the ladder section"

# the repinned tests do not write the live queue: no edited test references the live path as a write target
for f in "${EDITED[@]}" tests/test_repin_ladder_wiring.sh; do
  grep -nE '(>|>>|tee)[[:space:]]*"?\$(VAULT|REPO_ROOT)/Needs_Attention\.md' "$f" > /dev/null && fail "$f writes the live Needs_Attention.md" || pass "$f never redirects into the live Needs_Attention.md"
done
grep -nE 'queue_attention\.sh' tests/test_repin_ladder_wiring.sh > /dev/null && fail "gateway calls queue_attention.sh" || pass "gateway never calls queue_attention.sh"

# the Transition-bullet follow-up is recorded as pending /graduate work in the task spec, not as a done edit
if [ -f "$TASKFILE" ]; then
  grep -E 'Pending /graduate follow-up' "$TASKFILE" | grep -qF 'Transition bullet' && pass "task spec lists the kernel Transition bullet as a pending /graduate follow-up" || fail "task spec does not list the Transition bullet follow-up"
else
  pass "task file not present: follow-up check not applicable"
fi
done_
