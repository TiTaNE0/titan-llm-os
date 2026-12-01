#!/usr/bin/env bash
# DoD 1: human_only is accepted only with --trigger H1..H4, the trigger is recorded on the line,
# refusals leave the queue untouched, and all existing states behave exactly as before.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
mkvault new; V="$MV"; Q="$TMP/q1.md"
mkvault old; OV="$MV"; ref_script "$OV" queue_attention.sh; OQ="$TMP/oq.md"
STATES="spec_gate close_gate retries_exhausted no_progress orphaned_lock panel_escalate retro_promote drift_conflict publish_gate"

# qa <script-vault> <queue> <task> <state> <run> [trigger]
qa() {
  local sv="$1" q="$2" t="$3" s="$4" r="$5"
  if [ "${6+x}" = x ]; then
    /bin/bash "$sv/.scripts/queue_attention.sh" --task "$t" --state "$s" --source orchestrator --run-id "$r" --reason "why" --source-persona Executioner --queue-file "$q" --trigger "$6"
  else
    /bin/bash "$sv/.scripts/queue_attention.sh" --task "$t" --state "$s" --source orchestrator --run-id "$r" --reason "why" --source-persona Executioner --queue-file "$q"
  fi
}

echo "-- accepted: human_only with each trigger, recorded on the line"
for h in H1 H2 H3 H4; do
  out="$(qa "$V" "$TMP/qa.md" "Task $h" human_only "r-$h" "$h" 2>&1)"; rc=$?
  eq "human_only --trigger $h exits 0" "$rc" 0
  line="$(grep -F "[[Task $h]]" "$TMP/qa.md")"
  if printf '%s\n' "$line" | grep -Eq "^- \[ \] \[\[Task $h\]\] \| state: human_only \| trigger: $h \| source: orchestrator \| run_id: r-$h \| queued: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| reason: why$"; then pass "$h line shape (trigger right after state)"; else fail "$h line shape: [$line]"; fi
  eq "$h stdout echoes the written entry" "$out" "queued: $line"
done
eq "four distinct open lines" "$(grep -c '^- \[ \] \[\[Task H' "$TMP/qa.md")" 4

echo "-- refusals leave the queue bytes unchanged"
qa "$V" "$TMP/qr.md" Seed spec_gate seed >/dev/null; S0="$(sha_of "$TMP/qr.md")"
refuse() { # label state trigger-or-@none
  local out rc
  if [ "$3" = "@none" ]; then out="$(qa "$V" "$TMP/qr.md" RT "$2" rr 2>&1)"; rc=$?; else out="$(qa "$V" "$TMP/qr.md" RT "$2" rr "$3" 2>&1)"; rc=$?; fi
  eq "$1 exits 3" "$rc" 3
  has "$1 stderr carries E3" "$out" "E3:"
  eq "$1 queue unchanged" "$(sha_of "$TMP/qr.md")" "$S0"
}
refuse "human_only without --trigger" human_only @none
refuse "human_only trigger H5" human_only H5
refuse "human_only trigger h1 (case)" human_only h1
refuse "human_only trigger empty" human_only ""
refuse "human_only trigger H10" human_only H10
refuse "human_only trigger ' H1'" human_only " H1"
refuse "human_only trigger 'H1 '" human_only "H1 "
refuse "human_only trigger H1,H2" human_only "H1,H2"
refuse "human_only trigger injecting a state" human_only "H1 | state: close_gate"
refuse "human_only trigger injecting a link" human_only "H1 [[X]]"
for s in $STATES; do refuse "$s with --trigger H1" "$s" H1; done
refuse "invalid state still E3" bogus_state @none
out="$(qa "$V" "$TMP/qr.md" RT human_only rr 2>&1)"; has "missing trigger message names --trigger" "$out" "--trigger"
out="$(qa "$V" "$TMP/qr.md" RT spec_gate rr H1 2>&1)"; has "other-state message says only valid with human_only" "$out" "human_only"

echo "-- old and new are identical for all nine existing states (timestamps normalised)"
for s in $STATES; do
  nout="$(qa "$V" "$TMP/n.md" "Legacy Task" "$s" "run-$s" 2>&1)"; nrc=$?
  oout="$(qa "$OV" "$OQ" "Legacy Task" "$s" "run-$s" 2>&1)"; orc=$?
  eq "$s rc matches pre-change" "$nrc" "$orc"
  eq "$s stdout matches pre-change" "$(printf '%s' "$nout" | norm_ts)" "$(printf '%s' "$oout" | norm_ts)"
  hasnt "$s line has no trigger field" "$(grep -F "run_id: run-$s " "$TMP/n.md")" "trigger:"
done
eq "whole queue after nine states: lines under ## Open byte-equal to pre-change" \
  "$(awk '/^## Open/{f=1;next} f' "$TMP/n.md" | norm_ts)" "$(awk '/^## Open/{f=1;next} f' "$OQ" | norm_ts)"
nout="$(qa "$V" "$TMP/n.md" "Legacy Task" spec_gate run-spec_gate 2>&1)"; nrc=$?
oout="$(qa "$OV" "$OQ" "Legacy Task" spec_gate run-spec_gate 2>&1)"; orc=$?
eq "dedup no-op rc matches pre-change" "$nrc" "$orc"
eq "dedup no-op stdout matches pre-change" "$nout" "$oout"
has "dedup no-op prints no-op:" "$nout" "no-op:"
nout="$(/bin/bash "$V/.scripts/queue_attention.sh" --task X --state spec_gate --source orchestrator --run-id r --reason a --source-persona Architect --queue-file "$TMP/n.md" 2>&1)"; nrc=$?
oout="$(/bin/bash "$OV/.scripts/queue_attention.sh" --task X --state spec_gate --source orchestrator --run-id r --reason a --source-persona Architect --queue-file "$OQ" 2>&1)"; orc=$?
eq "wrong persona rc matches pre-change (4)" "$nrc:$nout" "$orc:$oout"
/bin/bash "$V/.scripts/queue_attention.sh" --task X --state spec_gate --queue-file "$TMP/n.md" >/dev/null 2>&1; eq "missing args still exit 3" "$?" 3
/bin/bash "$V/.scripts/queue_attention.sh" --bogus >/dev/null 2>&1; eq "unknown arg still exits 3" "$?" 3

echo "-- dedup key is task+state+run_id; the trigger does not widen it"
qa "$V" "$TMP/d.md" DT human_only d1 H1 >/dev/null
out="$(qa "$V" "$TMP/d.md" DT human_only d1 H2 2>&1)"; has "same triple, other trigger: no-op" "$out" "no-op:"
eq "exactly one open DT line" "$(grep -c '^- \[ \] \[\[DT\]\]' "$TMP/d.md")" 1
has "first trigger kept" "$(grep -F '[[DT]]' "$TMP/d.md")" "trigger: H1 "
qa "$V" "$TMP/d.md" DT human_only d2 H2 >/dev/null; eq "other run_id queues again" "$(grep -c '^- \[ \] \[\[DT\]\]' "$TMP/d.md")" 2
qa "$V" "$TMP/d.md" DT spec_gate d1 >/dev/null; eq "other state with same run_id queues again" "$(grep -c '^- \[ \] \[\[DT\]\]' "$TMP/d.md")" 3

echo "-- history stays readable: a queue of old-shape lines, one per state, resolves and survives an append"
H="$TMP/h.md"; { sed -n '1,/^## Open/p' "$VAULT/00_Templates/Needs_Attention_Template.md"; } > "$H"
for s in $STATES; do printf -- '- [ ] [[Hist %s]] | state: %s | source: orchestrator | run_id: hr | queued: 2026-01-01T00:00:00Z | reason: old\n' "$s" "$s" >> "$H"; done
printf -- '- [x] [[Hist done]] | state: spec_gate | source: orchestrator | run_id: hr | queued: 2026-01-01T00:00:00Z | reason: old | resolved: fixed_code | resolved_at: 2026-01-02T00:00:00Z\n' >> "$H"
cp "$H" "$TMP/h.before"
qa "$V" "$H" "Hist new" human_only hr H4 >/dev/null; eq "append rc 0 on old-shape queue" "$?" 0
eq "old lines are a byte-identical prefix after an append" "$(head -n "$(wc -l < "$TMP/h.before")" "$H" | shasum | cut -c1-40)" "$(shasum < "$TMP/h.before" | cut -c1-40)"
for s in $STATES; do
  /bin/bash "$V/.scripts/resolve_attention.sh" --task "Hist $s" --state "$s" --run-id hr --resolution fixed_code --source-persona Executioner --queue-file "$H" >/dev/null 2>&1; rc=$?
  eq "resolve_attention parses old $s entry" "$rc" 0
  has "old $s entry flipped" "$(grep -F "[[Hist $s]]" "$H")" "- [x] [[Hist $s]]"
done

echo "-- resolve and route read a human_only entry"
R="$TMP/r.md"; qa "$V" "$R" "Ho Task" human_only rr1 H1 >/dev/null
/bin/bash "$V/.scripts/resolve_attention.sh" --task "Ho Task" --state human_only --run-id rr1 --resolution fixed_code --source-persona Executioner --queue-file "$R" >/dev/null 2>&1; eq "resolve rc 0" "$?" 0
l="$(grep -F '[[Ho Task]]' "$R")"
has "flipped" "$l" "- [x] [[Ho Task]] | state: human_only | trigger: H1 |"
has "resolved fields appended" "$l" "| resolved: fixed_code | resolved_at: "
mkdir -p "$V/02_Tasks/P"; printf -- '---\nstatus: in_progress\norchestrator_run_id: run-HOLD\n---\n# h\n' > "$V/02_Tasks/P/Holder.md"
qa "$V" "$TMP/rt.md" Holder human_only run-HOLD H2 >/dev/null
out="$(/bin/bash "$V/.scripts/stale_lock_scan.sh" --project P --live-run-id run-LIVE --route --queue-file "$TMP/rt.md" 2>&1)"
eq "route reports the human_only escalation" "$out" "escalated${TAB}Holder${TAB}human_only"

echo "-- RED controls: the pre-change atom refuses the new state and flag"
qa "$OV" "$TMP/red.md" RT human_only rr H1 >/dev/null 2>&1; eq "pre-change atom refuses human_only" "$?" 3
qa "$OV" "$TMP/red.md" RT spec_gate rr H1 >/dev/null 2>&1; eq "pre-change atom refuses --trigger" "$?" 3
help="$(/bin/bash "$V/.scripts/queue_attention.sh" --help 2>&1)"
has "usage documents --trigger" "$help" "--trigger"
has "usage names H1 spend" "$help" "H1 spend"
finish
