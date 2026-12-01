#!/usr/bin/env bash
# DoD 7 (operator reading): unit tests use a fake agy on an isolated PATH; the real-agy proof may SKIP only when
# agy is absent from PATH or COUNCIL_SKIP_LIVE=1 (named in the gateway header); ANY skip ends the gateway with
# exit 2, so a skip never passes. The nested gateway is not run (ACC_SKIP_GATEWAY rule): the pure decision
# function and live_proof are extracted from the gateway and exercised with a trap stub standing in for the
# live call.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
HEADER="$(sed -n '1,20p' "$GATEWAY")"
has "gateway header names the skip mode" "$HEADER" "COUNCIL_SKIP_LIVE=1"
has "gateway header says a skip fails the gateway" "$HEADER" "ends the run with exit 2"
eq "gateway reads COUNCIL_SKIP_LIVE in exactly one non-comment line" "$(grep -v '^[[:space:]]*#' "$GATEWAY" | grep -c 'COUNCIL_SKIP_LIVE')" 1
has "the one read is the single decision" "$(grep -v '^[[:space:]]*#' "$GATEWAY" | grep 'COUNCIL_SKIP_LIVE:-0')" 'LIVE_DECISION="$(live_decide'
has "decision is readonly" "$(cat "$GATEWAY")" "readonly LIVE_DECISION"

# unit cases run on an isolated PATH with the fake agy first
has "unit wrapper isolates PATH with the fake agy first" "$(cat "$GATEWAY")" 'PATH="${CC_PATH:-$TMP/bin:/usr/bin:/bin}"'
has "unit wrapper runs under /bin/bash" "$(cat "$GATEWAY")" '/bin/bash "${ATOM_PATH:-$ATOM}"'

# extracted pure decision function
eval "$(sed -n '/^live_decide() {/,/^}/p' "$GATEWAY")"
mkdir -p "$TMP/emptybin"
eq "flag 1 -> skip:mode even with agy on PATH" "$(live_decide 1 "$TMP/bin")" skip:mode
eq "flag 0, no agy -> skip:noagy" "$(live_decide 0 "$TMP/emptybin")" skip:noagy
eq "flag 0, agy present -> run" "$(live_decide 0 "$TMP/bin")" run
eq "decision never invoked agy" "$(calls)" 0

# extracted live_proof with a stub live_run: skips return 2 and never reach the live call
STUBLOG="$TMP/stub.log"; : > "$STUBLOG"
live_run() { echo called >> "$STUBLOG"; return "${STUB_RC:-0}"; }
eval "$(sed -n '/^live_proof() {/,/^}/p' "$GATEWAY")"
LIVE_RAN=0; LIVE_FIRST=1
( live_proof skip:mode ); eq "live_proof skip:mode returns 2" "$?" 2
( live_proof skip:noagy ); eq "live_proof skip:noagy returns 2" "$?" 2
( live_proof garbage ); eq "live_proof unknown decision returns 1 (fail, not pass)" "$?" 1
eq "no skip path reached the live call" "$(wc -l < "$STUBLOG" | tr -d ' ')" 0
STUB_RC=0 live_proof run; eq "live_proof run passes through a pass (0)" "$?" 0
live_proof run; eq "second call returns the first status without calling again" "$?" 0
eq "live call reached exactly once" "$(wc -l < "$STUBLOG" | tr -d ' ')" 1
LIVE_RAN=0; LIVE_FIRST=1; : > "$STUBLOG"; STUB_RC=1 live_proof run; eq "live_proof passes through a failure (1)" "$?" 1

# total exit mapping, in order: FAILS>0 -> 1, skip -> 2 with the SKIP line, pass -> 0, catch-all 1
TAIL="$(tail -n 5 "$GATEWAY")"
has "mapping: failures exit 1" "$TAIL" 'if [ "$FAILS" -gt 0 ]; then exit 1'
has "mapping: skip exits 2 with the SKIP line" "$TAIL" 'elif [ "$LIVE_STATUS" -eq 2 ]; then echo "SKIP: live real-question proof not run ($LIVE_DECISION; a SKIP fails the gateway)"; exit 2'
has "mapping: pass exits 0" "$TAIL" 'elif [ "$LIVE_STATUS" -eq 0 ]; then exit 0'
has "mapping: catch-all exits 1" "$TAIL" 'else exit 1; fi'
has "a failed live proof is added to FAILS" "$(cat "$GATEWAY")" 'if [ "$LIVE_STATUS" -eq 1 ]; then FAILS=$((FAILS + 1)); fi'
finish
