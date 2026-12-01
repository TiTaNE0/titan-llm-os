#!/usr/bin/env bash
# DoD 5: a per-task lock refuses a second concurrent council, also when several councils start at the same
# instant (no sequencing by the test): exactly one wins the mkdir, the others are refused with exit 5 before any
# call, and the one agy call is the winner's. Also the stale-lock case: simultaneous callers over one dead holder.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

race() { # <task> <label>: 5 simultaneous callers; sets WIN BUSY OTHER
  local t="$1" i
  rm -f "$TMP"/race.rc.*
  for i in 1 2 3 4 5; do
    ( FAKE_SIDE='sleep 2' cc --task "$t" --round 1 --brief-file "$BRIEF" --guard-dir "$GUARD" >/dev/null 2>&1; echo $? > "$TMP/race.rc.$i" ) &
  done
  i=0; while [ "$(ls "$TMP"/race.rc.* 2>/dev/null | wc -l | tr -d ' ')" -lt 5 ] && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i + 1)); done
  WIN="$(cat "$TMP"/race.rc.* | grep -c '^0$')"; BUSY="$(cat "$TMP"/race.rc.* | grep -c '^5$')"
  OTHER="$(cat "$TMP"/race.rc.* | grep -cv '^[05]$')"
}

C0="$(calls)"
race RaceT
eq "fresh lock: exactly one of five simultaneous councils ran" "$WIN" 1
eq "fresh lock: the other four were refused busy (5)" "$BUSY" 4
eq "fresh lock: no other exit code" "$OTHER" 0
eq "fresh lock: exactly one agy call" "$(( $(calls) - C0 ))" 1
eq "fresh lock: nothing left behind" "$(leftovers)" ""

# a dead holder's lock: callers reap it, and still only one may proceed. The reap/retry window is a race, so
# repeat it; one violating round is enough to fail.
BADROUNDS=0; SEEN=""
for round in 1 2 3 4 5 6; do
  sleep 0.1 & DEAD=$!; wait "$DEAD" 2>/dev/null
  rm -rf "$TMP/state/.council_lock.RaceStale"; mkdir -p "$TMP/state/.council_lock.RaceStale"
  echo "$DEAD" > "$TMP/state/.council_lock.RaceStale/pid"
  C0="$(calls)"
  race RaceStale
  CALLED=$(( $(calls) - C0 ))
  if [ "$WIN" -ne 1 ] || [ "$BUSY" -ne 4 ] || [ "$CALLED" -ne 1 ]; then
    BADROUNDS=$((BADROUNDS + 1))
    SEEN="$SEEN [round $round: rc=$(cat "$TMP"/race.rc.* | sort | tr '\n' ',') agy_calls=$CALLED]"
  fi
done
eq "stale lock: in every round exactly one council ran, four refused busy, one agy call$SEEN" "$BADROUNDS" 0
eq "stale lock: nothing left behind" "$(leftovers)" ""
finish
