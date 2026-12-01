#!/usr/bin/env bash
# DoD 1 (operator reading): the gateway holds exactly one live real-question proof through the unmodified atom.
# The live call itself is NOT run here (the gateway step runs it once); this pins its shape from the outside:
# the single agy-reaching call site, what it asserts, what it prints for Verification Output, and that the
# honest scope statement is printed. Static, no agy.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
G="$(cat "$GATEWAY")"
LIVE="$(sed -n '/^live_run() {/,/^}/p' "$GATEWAY")"
[ -n "$LIVE" ] && ok "live_run function present" || { bad "live_run function missing"; finish; }

# unmodified atom, real PATH and HOME (auth), brief through --brief-file, repo as guard dir
has "live call uses the real atom path" "$LIVE" '/bin/bash "$ATOM"'
hasnt "live call does not use a mutant/override atom path" "$LIVE" 'ATOM_PATH'
has "live call uses the real PATH" "$LIVE" 'PATH="$REAL_PATH"'
has "live call uses the real HOME" "$LIVE" 'HOME="$REAL_HOME"'
has "live call passes --brief-file" "$LIVE" '--brief-file'
has "live call passes the repo as --guard-dir" "$LIVE" '--guard-dir "$R"'
has "live call is bounded by --timeout 180" "$LIVE" '--timeout 180'
has "live call has an outer alarm belt of 260" "$LIVE" "alarm shift; exec @ARGV' 260"
hasnt "live call does not shorten the grace via the test hook" "$LIVE" 'COUNCIL_WATCHDOG_GRACE_S'
hasnt "live call sets no model literal" "$LIVE" '--model'

# the operator-reading assertions
has "asserts atom rc 0" "$LIVE" '[ "$rc" -eq 0 ]'
has "asserts verdict AGREE or COUNTER" "$LIVE" '[ "$verdict" = AGREE ] || [ "$verdict" = COUNTER ]'
has "asserts proposal non-empty" "$LIVE" '.proposal | type == "string" and length > 0'
has "asserts evidence non-empty" "$LIVE" '.evidence | type == "string" and length > 0'
has "asserts clean git status" "$LIVE" 'git -C "$R" status --porcelain'
has "asserts pre/post snapshot equality" "$LIVE" '[ "$before" = "$after" ]'
has "asserts no write target by nonce name" "$LIVE" '-name "*$nonce*"'
has "asserts private TMPDIR gone" "$LIVE" "titan_council_"
has "asserts lock dir gone" "$LIVE" '.council_lock'
has "rc 9 is a failing proof" "$LIVE" 'guard tripped (rc 9)'
has "prints the LIVE result line" "$LIVE" 'echo "LIVE: rc=$rc reason=$reason verdict='
has "prints the proof scope" "$LIVE" 'echo "PROVES:'
has "prints the non-proof scope" "$LIVE" 'echo "DOES NOT PROVE: that agy cannot write.'
has "prints the live cost line" "$LIVE" 'LIVE COST: 1 agy call'

# the question is a genuine read-only one, with a nonce, passed through the six-field brief
for k in goal error_or_diff prior_attempts hypothesis option_a option_b; do has "live brief has $k" "$LIVE" "$k:"; done
has "live brief carries a nonce" "$LIVE" 'CCLIVE-'

# exactly one site can reach a real agy: live_run is called only from live_proof, which is called once with
# the single decision (plus two subshell skip calls)
eq "live_run is invoked from exactly one place" "$(grep -c '^  live_run$' "$GATEWAY")" 1
eq "live_proof is called with the single decision once in the main shell" "$(grep -c '^live_proof "\$LIVE_DECISION"' "$GATEWAY")" 1
has "a second live_proof call returns the first status (LIVE_RAN guard)" "$G" 'if [ "$LIVE_RAN" -eq 1 ]; then return "$LIVE_FIRST"; fi'

# the honest protection statement lives in the atom header too: no read-only claim, no --mode
HDR="$(sed -n '1,80p' "$ATOM")"
has "atom header states agy is not read-only" "$HDR" "NOT read-only"
has "atom header says the guard detects, does not prevent" "$HDR" "DETECTS changes; it does not prevent them"
finish
