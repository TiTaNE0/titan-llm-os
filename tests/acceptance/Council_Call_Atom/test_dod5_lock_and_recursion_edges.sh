#!/usr/bin/env bash
# DoD 5: TITAN_COUNCIL_DEPTH=1 exported to the peer and refused when already set; a per-task lock refuses a second
# concurrent council; the brief template forbids calling another CLI. The gateway pins depth export, depth
# refusal, nested call, busy, stale-lock reaping and the pinned sentences. This adds: refusal precedes every other
# check (even a broken command line), a busy refusal touches nothing of the holder, the [[Task]] and Task spellings
# share one lock, a live foreign pid blocks while a dead one does not, lock lifecycle on every exit class, release
# after TERM (eventually), and that the depth variable never leaks into the caller's own environment.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# recursion refusal is checked first: before argument parsing, config and brief validation, and with no side effect
C0="$(calls)"; N0="$(telrows)"
TITAN_COUNCIL_DEPTH=1 run --bogus-flag; eq "depth set + broken command line: still rc 4 (not 2)" "$RC" 4
TITAN_COUNCIL_DEPTH=1 run; eq "depth set + no args: rc 4" "$RC" 4
TITAN_COUNCIL_DEPTH=0 r1 D0; eq "depth set to 0 still refuses (any set value)" "$RC" 4
TITAN_COUNCIL_DEPTH=1 CFG="$TMP/none.yaml" BRIEF_F="$TMP/none.json" r1 D1; eq "depth set + bad config + bad brief: rc 4" "$RC" 4
TITAN_COUNCIL_DEPTH=1 run --help; eq "depth set + --help: rc 4 (refusal wins)" "$RC" 4
eq "recursion refusals: no agy call" "$(calls)" "$C0"
eq "recursion refusals: no telemetry" "$(telrows)" "$N0"
eq "recursion refusals: no lock, workspace or temp dir" "$(leftovers)" ""
eq "recursion refusals: state dir not even created for the lock" "$(ls -A "$TMP/state" | wc -l | tr -d ' ')" 0

# the peer gets depth 1 even when the caller's environment had other council variables, and the atom does not
# change the caller's shell
FAKE_SIDE='echo "$TITAN_COUNCIL_DEPTH" > "$FAKE_DIR/d.val"' r1 E1; eq "peer env depth is exactly 1" "$(cat "$TMP/d.val")" 1
eq "caller shell has no TITAN_COUNCIL_DEPTH afterwards" "${TITAN_COUNCIL_DEPTH-unset}" unset

start_holder() { # <task> <side snippet>: background call that holds the lock, once its agy call is logged
  rm -f "$TMP/holder.rc"; local before; before="$(calls)"
  ( FAKE_SIDE="$2" cc --task "$1" --round 1 --brief-file "$BRIEF" --guard-dir "$GUARD" >"$TMP/holder.out" 2>&1; echo $? > "$TMP/holder.rc" ) &
  local i=0; while [ ! -f "$TMP/state/.council_lock.$(printf '%s' "$1" | sed 's/^\[\[//;s/\]\]$//;s/[^A-Za-z0-9._-]/_/g')/pid" ] && [ "$i" -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
  i=0; while [ "$(calls)" -le "$before" ] && [ "$i" -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
}
wait_holder() { local i=0; while [ ! -f "$TMP/holder.rc" ] && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i + 1)); done; cat "$TMP/holder.rc" 2>/dev/null; }

# busy: the second council is refused (rc 5, COUNCIL_REFUSED reason=busy) and touches nothing of the holder
start_holder LockT 'sleep 3'
WS="$TMP/atmp/titan_council_ws.LockT"
eq "holder workspace exists while it runs" "$([ -d "$WS" ] && echo y)" y
WSINO="$(ls -di "$WS" | cut -d" " -f1)"
LOCKPID="$(cat "$TMP/state/.council_lock.LockT/pid")"
C0="$(calls)"; N0="$(telrows)"
r1 LockT
eq "second council on the same task: rc 5" "$RC" 5; has "reason busy" "$OUT" "COUNCIL_REFUSED reason=busy"
eq "busy made no agy call" "$(calls)" "$C0"
eq "holder's lock dir survived the busy call" "$([ -d "$TMP/state/.council_lock.LockT" ] && echo y)" y
eq "holder's pid file unchanged" "$(cat "$TMP/state/.council_lock.LockT/pid" 2>/dev/null)" "$LOCKPID"
eq "holder's workspace is the same directory after the busy call" "$(ls -di "$WS" 2>/dev/null | cut -d" " -f1)" "$WSINO"
eq "busy wrote one telemetry row" "$(( $(telrows) - N0 ))" 1
eq "busy row macro" "$(last_row | jq -r .macro)" council_call_r1_busy
eq "busy row error class" "$(last_row | jq -r .error_class)" E2
# wrapper spelling and different round share the same lock
r1 "[[LockT]]"; eq "[[LockT]] collides with LockT" "$RC" 5
run --task LockT --round 2 --conversation conv-123 --reply-file "$REPLY" --guard-dir "$GUARD"; eq "round 2 on the same task also sees the lock" "$RC" 5
# a different task and a different spelling of unsafe chars are independent
r1 OtherT; eq "different task runs during the hold" "$RC" 0
eq "holder finishes cleanly" "$(wait_holder)" 0
eq "lock released after the holder ends" "$([ -d "$TMP/state/.council_lock.LockT" ] && echo held || echo free)" free
eq "holder's workspace removed after the holder ends" "$([ -d "$WS" ] && echo left || echo gone)" gone
r1 LockT; eq "the task can be councilled again after release" "$RC" 0

# [[Foo]] and Foo are one lock key
start_holder "[[WrapT]]" 'sleep 3'
r1 WrapT; eq "plain name collides with the wrapped holder" "$RC" 5
wait_holder >/dev/null
# unsafe characters are normalised, never used as a path
r1 'a/b c' ; eq "task with slash and space is usable" "$RC" 0
eq "no stray directory created from the raw task name" "$([ -e "$TMP/state/a" ] && echo y || echo n)" n
r1 '../../escape'; eq "dot-dot task cannot escape the state dir" "$RC" 0
eq "no escape artifact next to the state dir" "$(ls -A "$TMP" | grep -c '^escape$')" 0
eq "leftovers after odd task names" "$(leftovers)" ""

# a live foreign pid in the lock blocks; a dead one is reaped; non-numeric and empty pid files block
sleep 30 & LIVE=$!
mkdir -p "$TMP/state/.council_lock.Live"; echo "$LIVE" > "$TMP/state/.council_lock.Live/pid"
C0="$(calls)"; r1 Live; eq "lock held by a live pid: rc 5" "$RC" 5
eq "live foreign lock left in place" "$([ -d "$TMP/state/.council_lock.Live" ] && echo y)" y
mkdir -p "$TMP/state/.council_lock.Empty"; r1 Empty; eq "lock with no pid yet (holder mid-create): rc 5" "$RC" 5
eq "no call made for either" "$(calls)" "$C0"
kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
r1 Live; eq "same lock after its holder died: reaped, rc 0" "$RC" 0
eq "reaped lock is gone after the call" "$([ -d "$TMP/state/.council_lock.Live" ] && echo held || echo free)" free
rm -rf "$TMP/state/.council_lock.Empty"

# the lock is released on every exit class, not just success
for spec in "guard|echo x > ./w|9" "bad|exit 1|8" "timeout|exit 3|7"; do
  IFS='|' read -r nm snip want <<<"$spec"
  FAKE_SIDE="$snip" r1 "Rel_$nm"; eq "$nm path rc" "$RC" "$want"
  eq "$nm path released lock and temp dirs" "$(leftovers)" ""
done
BRIEF_F="$TMP/none.json" r1 Rel_refused; eq "refusal path leaves nothing" "$(leftovers)" ""

# TERM ends the call with 130 and release the lock (the cleanup runs once agy has finished)
for sig in TERM; do
  ( FAKE_SIDE='sleep 4' cc --task "Sig$sig" --round 1 --brief-file "$BRIEF" --guard-dir "$GUARD" --timeout 2 >"$TMP/sig.out" 2>&1; echo $? > "$TMP/sig.rc" ) &
  i=0; while [ ! -f "$TMP/state/.council_lock.Sig$sig/pid" ] && [ "$i" -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
  kill "-$sig" "$(cat "$TMP/state/.council_lock.Sig$sig/pid")" 2>/dev/null
  i=0; while [ ! -f "$TMP/sig.rc" ] && [ "$i" -lt 100 ]; do sleep 0.2; i=$((i + 1)); done
  eq "$sig: atom ended with 130" "$(cat "$TMP/sig.rc" 2>/dev/null)" 130
  eq "$sig: lock released" "$([ -d "$TMP/state/.council_lock.Sig$sig" ] && echo held || echo free)" free
  eq "$sig: workspace and private tmp removed" "$(leftovers)" ""
  rm -f "$TMP/sig.rc"
done
finish
