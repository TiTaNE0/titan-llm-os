#!/usr/bin/env bash
# DoD 6: the atom never invokes claude -p; emits telemetry per call (round, verdict, duration); does not count the
# per-task cap (the caller does). The gateway pins the macro rows, a static claude grep and two sequential calls.
# This adds: a claude on PATH that fails loudly across every outcome class, the row fields seen for round 2 and
# for persona/task, duration reflects the real call time, exactly one row per call (none for usage/recursion),
# the atom keeps no counter state anywhere, and many sequential councils on one task all run.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# a claude on PATH that records and fails: no outcome class may touch it
cat > "$TMP/bin/claude" <<'FAKE'
#!/bin/bash
echo "$*" >> "${FAKE_DIR:?}/claude.log"; exit 99
FAKE
chmod +x "$TMP/bin/claude"
EXPECT=0; N0="$(telrows)"
count() { EXPECT=$((EXPECT + 1)); }

FAKE_STDOUT="$(R1_OK AGREE)"   r1 Cl1 --source-persona Executioner; count
FAKE_STDOUT="$(R1_OK COUNTER)" r1 Cl1 --source-persona Executioner; count
FAKE_STDOUT="$(R2_OK ACCEPT)"  r2 Cl1 --source-persona Executioner; count
FAKE_STDOUT="$(R2_OK REJECT)"  r2 Cl1 --source-persona Executioner; count
FAKE_RC=1 FAKE_STDOUT="" r1 Cl2; count
FAKE_RC=3 FAKE_STDOUT="" r1 Cl3; count
FAKE_SIDE='echo x > ./w' r1 Cl4; count
CC_PATH="$TMP/bin:/usr/bin:/bin" BRIEF_F="$TMP/none.json" r1 Cl5; count
CC_PATH="/usr/bin:/bin" r1 Cl6; count
eq "claude was never invoked in any outcome class" "$([ -e "$TMP/claude.log" ] && cat "$TMP/claude.log" || echo none)" none
eq "exactly one telemetry row per counted call" "$(( $(telrows) - N0 ))" "$EXPECT"

# rows: macro encodes round and verdict; status/error class follow the outcome; persona and task are carried
rows() { cat "$TMP/tel"/*.jsonl; }
macros="$(rows | jq -r .macro | tr '\n' ' ')"
for m in council_call_r1_agree council_call_r1_counter council_call_r2_accept council_call_r2_reject council_call_r1_unavailable council_call_r1_void council_call_r1_refused; do
  has "row macro $m present" "$macros" "$m"
done
eq "round-2 accept row: status" "$(rows | jq -r 'select(.macro=="council_call_r2_accept") | .status')" success
eq "round-2 accept row: error_class null" "$(rows | jq -r 'select(.macro=="council_call_r2_accept") | .error_class')" null
eq "round-2 accept row: persona from --source-persona" "$(rows | jq -r 'select(.macro=="council_call_r2_accept") | .persona')" Executioner
eq "row for a call without --source-persona uses unknown" "$(rows | jq -r 'select(.macro=="council_call_r1_void") | .persona')" unknown
eq "task recorded without wrapper" "$(rows | jq -r 'select(.macro=="council_call_r1_counter") | .task')" Cl1
eq "every row has a numeric duration" "$(rows | jq -s 'all(.[]; .duration_ms | type == "number")')" true
eq "the void row is an error E1" "$(rows | jq -r 'select(.macro=="council_call_r1_void") | .error_class')" E1
eq "no row has the success status for a failed call" "$(rows | jq -r 'select(.macro|test("unavailable|void|refused|busy")) | .status' | sort -u)" error

# duration is the peer call time (ms), not zero, and zero when no call was made
FAKE_SIDE='sleep 2' r1 Dur; DUR="$(last_row | jq -r .duration_ms)"
[ "$DUR" -ge 1500 ] && [ "$DUR" -le 15000 ] && ok "duration_ms ${DUR} reflects a 2s peer call" || bad "duration_ms $DUR does not reflect a 2s call"
CC_PATH="/usr/bin:/bin" r1 Dur0; eq "no call made: duration_ms 0" "$(last_row | jq -r .duration_ms)" 0

# no row for usage errors or recursion refusals
N0="$(telrows)"
r1 NoRow --timeout 0; TITAN_COUNCIL_DEPTH=1 r1 NoRow; run --task NoRow --round 9
eq "usage error and recursion write no telemetry" "$(telrows)" "$N0"

# the atom is a call, not a counter: it never touches the cap's state and keeps none of its own
rm -rf "$TMP/state"; mkdir -p "$TMP/state"
CAP0="$(calls)"
for n in 1 2 3 4 5; do FAKE_STDOUT="$(R1_OK COUNTER)" r1 CapT; eq "sequential council $n on one task runs" "$RC" 0; done
eq "state dir holds no counter files after five councils" "$(ls -A "$TMP/state" | wc -l | tr -d ' ')" 0
eq "no .loop_count state anywhere under the temp tree" "$(find "$TMP" -name '.loop_count*' | wc -l | tr -d ' ')" 0
eq "five councils reached the peer five times" "$(( $(calls) - CAP0 ))" 5
# static: no claude call, no loop_counter call, no cap arithmetic in the atom
CODE="$(grep -v '^[[:space:]]*#' "$ATOM")"
eq "no non-comment mention of claude" "$(printf '%s\n' "$CODE" | grep -ci claude)" 0
eq "no non-comment mention of loop_counter or a council cap" "$(printf '%s\n' "$CODE" | grep -ciE 'loop_counter|--max|--loop|council_count')" 0
has "atom header leaves the cap to the caller" "$(sed -n '1,80p' "$ATOM")" "Resolution_Ladder_Wiring"
# the repo-state side: the vault's own state dir is not touched when COUNCIL_STATE_DIR points elsewhere
eq "vault state dir has no council lock" "$(ls -A "$VAULT/04_Logs/Orchestrator" 2>/dev/null | grep -c '^\.council_lock\.')" 0
finish
