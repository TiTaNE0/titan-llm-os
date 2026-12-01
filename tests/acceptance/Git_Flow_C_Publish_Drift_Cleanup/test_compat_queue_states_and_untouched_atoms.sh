#!/usr/bin/env bash
# Compatibility: B atoms untouched, queue_attention only gained states and additive lines since 91c5257, unknown state still refused.
. "$(dirname "$0")/_lib.sh"
cd "$VAULT"
git cat-file -e '91c5257^{commit}' || { fail "base commit 91c5257 missing"; finish; }
if git diff --quiet 91c5257 -- .scripts/commit_task.sh .scripts/integrate_task.sh .scripts/lib_git_flow.sh .scripts/lib_epic.sh .scripts/run_gateway.sh .scripts/panel_guard.sh; then pass "B atoms byte-identical to 91c5257"; else fail "B atoms changed since 91c5257"; fi
A="$(git show 91c5257:.scripts/queue_attention.sh | grep -v '^ALLOWED_STATES=')"; B="$(grep -v '^ALLOWED_STATES=' .scripts/queue_attention.sh)"
diff <(printf '%s\n' "$A") <(printf '%s\n' "$B") > "$TMP/qa.diff" || true
if grep -q '^<' "$TMP/qa.diff"; then fail "queue_attention only adds lines to 91c5257 apart from ALLOWED_STATES"; else pass "queue_attention only adds lines to 91c5257 apart from ALLOWED_STATES"; fi
has "ALLOWED_STATES adds both states" "$(grep '^ALLOWED_STATES=' .scripts/queue_attention.sh)" "retro_promote drift_conflict publish_gate"
for st in drift_conflict publish_gate; do
  rm -f "$TMP/qq.md"; (cd "$TMP" && /bin/bash "$S/queue_attention.sh" --task "[[X]]" --state $st --source orchestrator --run-id null --reason r --source-persona Executioner --queue-file "$TMP/qq.md") >/dev/null 2>&1
  eq "queue_attention accepts $st" "$?" 0
done
(cd "$TMP" && /bin/bash "$S/queue_attention.sh" --task "[[X]]" --state bogus_state --source orchestrator --run-id null --reason r --source-persona Executioner --queue-file "$TMP/qq.md") >/dev/null 2>"$TMP/e"
eq "unknown state refused with 3" "$?" 3
# worker role refused by publish
setup_epic_staging w; pe --caller-role builder; eq "worker caller refused: exit 4" "$RC" 4
run_in "$R" publish.sh --mode epic --project Proj --epic "$EPIC_S" --source-persona Architect --queue-file "$Q"; eq "wrong persona: exit 4" "$RC" 4
for f in publish drift_check epic_switch_check lib_git_flow_publish; do
  /bin/bash -n ".scripts/$f.sh" && pass "$f parses under /bin/bash" || fail "$f syntax"
  eq "$f shebang" "$(head -1 .scripts/$f.sh)" '#!/usr/bin/env bash'
done
eq "no changes under 03_Brain or 01_Projects" "$(git status --porcelain -- 03_Brain 01_Projects)" ""
finish
