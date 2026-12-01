#!/usr/bin/env bash
# Gateway contract: ASW_SKIP_LIVE=1 makes the live section report-only, the skip env is discoverable by the
# run_gateway worker guard, the chain aggregator is wired, and the gateway runs under macOS /bin/bash 3.2.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
GW="$VAULT/tests/test_attention_stale_sweep.sh"
eq "ASW_SKIP_LIVE=1 appears in the first 20 lines of the gateway (run_gateway worker guard)" \
  "$(head -n 20 "$GW" | grep -oE '[A-Z][A-Z0-9_]*SKIP[A-Z0-9_]*=1' | sort -u | tr '\n' ' ')" "ASW_SKIP_LIVE=1 "
has "chain aggregator exports ASW_SKIP_LIVE=1 for the gateway" "$(cat "$VAULT/tests/test_chain_consolidation.sh")" \
  '[ "$b" = test_attention_stale_sweep.sh ] && envp="ASW_SKIP_LIVE=1"'
eq "aggregator wiring is a single envp assignment line extension (other skip envs kept)" \
  "$(grep -c 'GFP_SKIP_SUITES=1"; \[ "\$b" = test_attention_stale_sweep.sh \] && envp="ASW_SKIP_LIVE=1"' "$VAULT/tests/test_chain_consolidation.sh")" 1
# stale entries left in place: strict mode is red, skip mode is green and report-only
sandbox "$TMP/sb"
H0="$(shasum "$SB/Needs_Attention.md" | cut -d' ' -f1)"
GRC=0; STRICT="$(cd "$SB" && ASW_RED_REF=HEAD /bin/bash tests/test_attention_stale_sweep.sh 2>&1)" || GRC=$?
eq "strict mode exits 1 on stale entries" "$GRC" 1
has "strict mode prints FAIL: for a stale entry" "$STRICT" "FAIL: stale open entry: [[Re Alpha]]"
GRC=0; SKIP="$(cd "$SB" && ASW_SKIP_LIVE=1 ASW_RED_REF=HEAD /bin/bash tests/test_attention_stale_sweep.sh 2>&1)" || GRC=$?
eq "skip mode exits 0 on stale entries" "$GRC" 0
hasnt "skip mode prints no FAIL: line" "$SKIP" "FAIL:"
has "skip mode reports stale entries as INFO:" "$SKIP" "INFO: stale open entry: [[Re Alpha]]"
has "skip mode still prints STALE_OPEN" "$SKIP" "STALE_OPEN=5"
has "skip mode ends with SWEEP: OK" "$(printf '%s\n' "$SKIP" | tail -1)" "SWEEP: OK"
has "fixture and regression checks still run under skip (R3 red control)" "$SKIP" "PASS: R3 pre-fix script no-ops"
eq "gateway never writes the queue (strict and skip)" "$(shasum "$SB/Needs_Attention.md" | cut -d' ' -f1)" "$H0"
# a regression the gateway must catch in skip mode too: unresolvable RED ref is a FAIL
GRC=0; BADREF="$(cd "$SB" && ASW_SKIP_LIVE=1 ASW_RED_REF=no-such-ref /bin/bash tests/test_attention_stale_sweep.sh 2>&1)" || GRC=$?
eq "unresolvable ASW_RED_REF fails even in skip mode" "$GRC" 1
# and the fixed script is what is under test: pointing the RED ref at the fixed script makes R3 fail
(cd "$SB" && git add -A >/dev/null 2>&1; git -c user.name=T -c user.email=t@e.com commit -q -m fixed --allow-empty)
GRC=0; NOCTL="$(cd "$SB" && ASW_SKIP_LIVE=1 ASW_RED_REF=HEAD /bin/bash tests/test_attention_stale_sweep.sh 2>&1)" || GRC=$?
eq "RED control is meaningful: a fixed script as RED ref makes the gateway fail" "$GRC" 1
finish
