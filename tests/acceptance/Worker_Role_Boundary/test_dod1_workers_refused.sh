#!/usr/bin/env bash
# DoD 1: full gateway and the five close atoms refuse a worker-class caller with E4, one line, no side effect.
. "$(dirname "$0")/_lib.sh"
before="$(sig)"
for role in $WORKERS; do
  for a in $ATOMS; do
    atom "$a" "$role"
    eq "$a/$role exit 4" "$RC" 4
    eq "$a/$role one stderr line" "$(printf '%s' "$ERR" | grep -c '')" 1
    eq "$a/$role empty stdout" "$OUT" ""
    printf '%s' "$ERR" | grep -Eq "^E4: .*coordinator-only; caller role '$role' is worker-class\. Use the coordinator session" \
      && pass "$a/$role message" || fail "$a/$role message: $ERR"
  done
done
eq "no side effects after all refusals" "$(sig)" "$before"
[ ! -e "$MARK/full" ] && pass "full gateway never ran" || fail "full gateway ran for a worker"
finish
