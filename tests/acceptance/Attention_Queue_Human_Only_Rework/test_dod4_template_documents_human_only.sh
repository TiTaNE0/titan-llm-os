#!/usr/bin/env bash
# DoD 4: Needs_Attention_Template.md documents human_only and the four triggers, and still seeds queues.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
T="$VAULT/00_Templates/Needs_Attention_Template.md"
body="$(cat "$T")"
has "documents human_only" "$body" "human_only"
has "exact human_only example line" "$body" '- [ ] [[<task>]] | state: human_only | trigger: <H1|H2|H3|H4> | source: <source> | run_id: <run_id> | queued: <ISO8601> | reason: <reason>'
has "H1 spend" "$body" "H1 spend"
has "H2 irreversible external action" "$body" "H2 irreversible external action"
has "H3 business pivot" "$body" "H3 business pivot"
has "H4 owner hands or credentials" "$body" "H4 owner hands or credentials"
has "sweep documented" "$body" "sweep_attention.sh"
has "state enum lists all nine legacy states then human_only" "$body" "spec_gate | close_gate | retries_exhausted | no_progress | orphaned_lock | panel_escalate | retro_promote | drift_conflict | publish_gate | human_only"
has "Human-Only wins rule stated" "$body" "Human-Only wins"
eq "last non-empty line is ## Open" "$(grep -v '^[[:space:]]*$' "$T" | tail -1)" "## Open"
stray="$(awk '/^```/{f=!f; next} !f && /^- \[ \] \[\[/{print}' "$T")"
eq "no unfenced unchecked entry line above ## Open" "$stray" ""
eq "template has exactly one ## Open heading" "$(grep -c '^## Open' "$T")" 1
git -C "$VAULT" show "$RED_REF:00_Templates/Needs_Attention_Template.md" > "$TMP/old_t.md" 2>/dev/null || fail "ref template unavailable"
hasnt "RED control: the pre-change template lacks human_only" "$(cat "$TMP/old_t.md")" "human_only"
# Only additions relative to the pre-change template, apart from the state enum line.
rm_lines="$(diff "$TMP/old_t.md" "$T" | grep -c '^< ')"
eq "template edit removed only the one state-enum line" "$rm_lines" 1
has "that line is the state enum" "$(diff "$TMP/old_t.md" "$T" | grep '^< ')" "- **state**"

echo "-- seeding from the template"
mkvault t; Q="$TMP/seed.md"
/bin/bash "$MV/.scripts/queue_attention.sh" --task "Seeded" --state human_only --source orchestrator --run-id r --reason why --source-persona Executioner --queue-file "$Q" --trigger H4 >/dev/null; eq "queue_attention seeds a fresh queue" "$?" 0
eq "seeded header equals template header" "$(sed -n '1,/^## Open/p' "$Q")" "$(sed -n '1,/^## Open/p' "$T")"
eq "exactly one unchecked line after ## Open" "$(awk '/^## Open/{f=1;next} f' "$Q" | grep -c '^- \[ \]')" 1
eq "no unchecked line before ## Open (schema examples are fenced)" "$(awk '/^## Open/{exit} /^- \[ \] \[\[/{c++} END{print c+0}' "$Q" | tr -d ' ')" "$(awk '/^## Open/{exit} /^- \[ \] \[\[/{c++} END{print c+0}' "$T")"
mkvault t2; Q2="$TMP/seed2.md"
/bin/bash "$MV/.scripts/queue_attention.sh" --task "Seeded" --state spec_gate --source orchestrator --run-id r --reason why --source-persona Executioner --queue-file "$Q2" >/dev/null
out="$(/bin/bash "$MV/.scripts/sweep_attention.sh" --source-persona Executioner --queue-file "$Q2" 2>&1)"
eq "sweep on the freshly seeded queue (no task files) resolves nothing" "$(printf '%s\n' "$out" | tail -1)" "sweep: resolved=0 skipped=0 failed=0"
hasnt "sweep did not read the template schema examples as entries" "$out" "<task>"
finish
