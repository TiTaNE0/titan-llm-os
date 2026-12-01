#!/usr/bin/env bash
# DoD 3: the over-64 KiB chain-consolidation helpers no longer die of SIGPIPE under pipefail.
# The regression input is 1 MiB with the match at offset 0, so the reader exits while far more than one
# 64 KiB pipe buffer is unwritten: the pre-fix failure is deterministic, not a race (repeated N times below).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# helper source extracted straight from the real file, never re-typed
HELPERS="$(awk '/^(want|deny|want_re|deny_w)\(\) \{/ { f = 1 } f { print } f && /^}/ { f = 0 }' "$CHAIN")"
[ "$(grep -cE '^(want|deny|want_re|deny_w)\(\) \{' <<< "$HELPERS")" -eq 4 ] && pass "four helpers extracted from tests/test_chain_consolidation.sh" || fail "could not extract the four helpers"

# static: no pipe-fed grep -q on the helper haystack ("$2"). Three small MEAS_BLOCK pipes elsewhere in the
# file are pre-existing, tiny and out of scope ("nothing else in the file changes").
eq "no '\"\$2\" | grep -q' form remains in test_chain_consolidation.sh" "$(grep -c '"$2" | grep -q' "$CHAIN")" 0
eq "the four helper bodies themselves hold no pipe into grep" "$(grep -c '|[[:space:]]*grep' <<< "$HELPERS")" 0
[ "$(grep -cF '<<< "$2"' "$CHAIN")" -ge 4 ] && pass "helpers read the haystack through a here-string" || fail "fewer than four here-string reads"

NEEDLE='EARLY_NEEDLE_AT_OFFSET_ZERO'
{ printf '%s\n' "$NEEDLE"; head -c 1048576 /dev/zero | tr '\0' x | fold -w 100; } > "$TMP/big.txt"
BIG="$(cat "$TMP/big.txt")"
[ "${#BIG}" -ge 1000000 ] && pass "regression text is ${#BIG} bytes (>> 64 KiB)" || fail "regression text too small"
[ "$(head -c ${#NEEDLE} "$TMP/big.txt")" = "$NEEDLE" ] && pass "needle sits at offset 0 of line 1" || fail "needle not at offset 0"

# run_helper <helper-source> <helper> <text> <pattern> : prints PASS or FAIL as the helper reports, under pipefail
run_helper() { ( set -o pipefail; pass() { echo PASS; }; fail() { echo FAIL; }; eval "$1"; shift; "$@" ); }
NEW="$HELPERS"
OLD='want() { if printf "%s\n" "$2" | grep -qF -- "$3"; then pass "$1"; else fail "$1"; fi; }
deny() { if printf "%s\n" "$2" | grep -qF -- "$3"; then fail "$1"; else pass "$1"; fi; }'

# determinism: the same verdict on every one of 15 runs
repeat() { # <label> <expected> <helper-source> <helper> <text> <pattern>
  local label="$1" want="$2" src="$3" h="$4" txt="$5" pat="$6" i bad=0 got
  for i in $(seq 1 15); do got="$(run_helper "$src" "$h" t "$txt" "$pat")"; [ "$got" = "$want" ] || bad=$((bad + 1)); done
  [ "$bad" -eq 0 ] && pass "$label (15/15 runs)" || fail "$label: $bad of 15 runs gave a different verdict"
}
repeat "RED control: pre-fix want misses the offset-0 needle (SIGPIPE 141 under pipefail)" FAIL "$OLD" want "$BIG" "$NEEDLE"
repeat "RED control: pre-fix deny false-passes on a present string" PASS "$OLD" deny "$BIG" "$NEEDLE"
repeat "fixed want finds the offset-0 needle" PASS "$NEW" want "$BIG" "$NEEDLE"
repeat "fixed deny reports the present needle" FAIL "$NEW" deny "$BIG" "$NEEDLE"
repeat "fixed want_re finds the offset-0 needle" PASS "$NEW" want_re "$BIG" '^EARLY_NEEDLE_AT'
repeat "fixed deny_w reports the present word" FAIL "$NEW" deny_w "$BIG" "$NEEDLE"

# the other directions still behave like grep
eq "want reports an absent string" "$(run_helper "$NEW" want t "$BIG" ABSENT_NOT_THERE)" FAIL
eq "deny passes an absent string" "$(run_helper "$NEW" deny t "$BIG" ABSENT_NOT_THERE)" PASS
eq "want_re reports an absent pattern" "$(run_helper "$NEW" want_re t "$BIG" '^ABSENT[0-9]+$')" FAIL
eq "deny_w passes an absent word" "$(run_helper "$NEW" deny_w t "$BIG" ABSENT_NOT_THERE)" PASS
LATE="$(head -c 400000 /dev/zero | tr '\0' x | fold -w 100; printf '\nLATE_NEEDLE\n')"
eq "want finds a match on the last line of a large text" "$(run_helper "$NEW" want t "$LATE" LATE_NEEDLE)" PASS
eq "want is fixed-string: regex metacharacters match literally" "$(run_helper "$NEW" want t 'a [b] *c* (d)' '[b] *c*')" PASS
eq "want is fixed-string: a regex that would match is not honoured" "$(run_helper "$NEW" want t 'abc' 'a.c')" FAIL
eq "want handles a pattern that starts with a dash" "$(run_helper "$NEW" want t 'x --state y' '--state')" PASS
eq "deny_w is whole-word: a substring does not trip it" "$(run_helper "$NEW" deny_w t 'backend-builder' 'build')" PASS
eq "want on an empty haystack reports missing" "$(run_helper "$NEW" want t '' 'x')" FAIL

# the real trigger: execute_task.md itself, which pushed the file over 64 KiB
LEN="$(wc -c < "$EXEC_MD" | tr -d ' ')"
[ "$LEN" -gt 65536 ] && pass "kit execute_task.md is $LEN bytes (> 64 KiB)" || fail "kit execute_task.md is only $LEN bytes; the regression premise no longer holds"
EXEC_TXT="$(cat "$EXEC_MD")"
eq "want finds '4 agent starts' in the whole execute_task.md" "$(run_helper "$NEW" want t "$EXEC_TXT" '4 agent starts')" PASS
eq "deny reports a string present early in execute_task.md" "$(run_helper "$NEW" deny t "$EXEC_TXT" '4 agent starts')" FAIL
eq "RED control: pre-fix want on the real execute_task.md reproduces the failure" "$(run_helper "$OLD" want t "$EXEC_TXT" '4 agent starts')" FAIL

# the file's own skip-mode run shows no FAIL (this is what was red)
( cd "$VAULT" && ACC_SKIP_GATEWAY=1 CHAIN_SKIP_SUITES=1 bounded 150 bash tests/test_chain_consolidation.sh ) > "$TMP/chain.out" 2>&1; rc=$?
[ "$rc" -ne 142 ] && ! grep -q '^FAIL:' "$TMP/chain.out" && pass "test_chain_consolidation.sh (CHAIN_SKIP_SUITES=1) has no FAIL line" || fail "chain consolidation skip-mode: rc=$rc $(grep -m3 '^FAIL' "$TMP/chain.out")"
grep -qxF 'PASS: DoD2 states 4 agent starts' "$TMP/chain.out" && pass "the previously SIGPIPE-red check 'DoD2 states 4 agent starts' passes" || fail "'DoD2 states 4 agent starts' did not pass"
done_
