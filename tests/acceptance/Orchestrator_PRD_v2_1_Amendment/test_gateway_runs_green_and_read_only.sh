#!/usr/bin/env bash
# The task's Verification Gateway (tests/test_prd_v2_1_amendment.sh): exits 0 with ALL GREEN, never writes the
# PRD or the kernel, and is suite-compatible (hermetic, fast). Runs only behind ACC_SKIP_GATEWAY=1.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
if [ "${ACC_SKIP_GATEWAY:-}" != 1 ]; then echo "skip: ACC_SKIP_GATEWAY=1 not set"; exit 0; fi
GW="$VAULT/tests/test_prd_v2_1_amendment.sh"
[ -f "$GW" ] && ok "gateway exists" || bad "gateway exists"
h0="$(shasum "$PRD" "$VAULT/03_Brain/System_Agents.md" | shasum | cut -d' ' -f1)"
rc=0; start=$(date +%s); out="$(cd "$VAULT" && /bin/bash "$GW" 2>&1)" || rc=$?; end=$(date +%s)
[ "$rc" = 0 ] && ok "gateway exits 0" || bad "gateway exits 0 (rc=$rc): $(printf '%s' "$out" | grep FAIL | head -3)"
re  "gateway ends with ALL GREEN" "$(printf '%s\n' "$out" | tail -1)" '^ALL GREEN$'
nre "gateway prints no FAIL line" "$out" '^FAIL:'
re  "gateway prints RED control lines" "$out" '^PASS: RED:'
[ "$((end - start))" -le 10 ] && ok "gateway is fast" || bad "gateway took $((end - start))s"
[ "$(shasum "$PRD" "$VAULT/03_Brain/System_Agents.md" | shasum | cut -d' ' -f1)" = "$h0" ] && ok "gateway left PRD and kernel untouched" || bad "gateway modified PRD or kernel"
# the gateway must go red on a PRD it cannot accept: run it against a copy of the vault layout
mkdir -p "$TMP/v/tests" "$TMP/v/00_Inbox" "$TMP/v/03_Brain"
cp "$GW" "$TMP/v/tests/"; cp "$VAULT/03_Brain/System_Agents.md" "$TMP/v/03_Brain/"
sed -E 's/3200 characters/9999 characters/' "$PRD" > "$TMP/v/00_Inbox/Orchestrator_PRD_v2.md"
rc=0; (cd "$TMP/v" && /bin/bash tests/test_prd_v2_1_amendment.sh >/dev/null 2>&1) || rc=$?
[ "$rc" = 1 ] && ok "gateway exits 1 on a PRD with the wrong brief limit" || bad "gateway exits 1 on a bad PRD (rc=$rc)"
rm "$TMP/v/00_Inbox/Orchestrator_PRD_v2.md"
rc=0; (cd "$TMP/v" && /bin/bash tests/test_prd_v2_1_amendment.sh >/dev/null 2>&1) || rc=$?
[ "$rc" != 0 ] && ok "gateway fails when the PRD file is missing" || bad "gateway passes with no PRD"
finish
