#!/usr/bin/env bash
# DoD 4: round 1 AGREE|COUNTER with proposal and evidence; round 2 ACCEPT|REJECT; anything else, a timeout or a
# missing agy exits with a DISTINCT code and prints PEER_UNAVAILABLE so the caller can go on without a council.
# The gateway pins each failure alone; this pins that the classes are mutually distinct, that outages print on
# stdout, the verdict-field strictness (empty/blank fields, wrong round's verdict, wrong types) and the stdout
# contract for AGREE with and without a conversation id.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# ---- stdout contract for valid verdicts --------------------------------------------------
FAKE_STDOUT="$(R1_OK AGREE)" r1 V1
eq "AGREE rc" "$RC" 0
eq "AGREE line order: verdict, conversation, json" "$(printf '%s\n' "$OUT" | sed 's/=.*//' | tr '\n' ' ')" "COUNCIL_VERDICT COUNCIL_CONVERSATION COUNCIL_JSON "
FAKE_STDOUT='{"status":"SUCCESS","structured_output":{"verdict":"AGREE","proposal":"p","evidence":"e"}}' r1 V2
eq "AGREE without a conversation id is still valid" "$RC" 0
hasnt "AGREE without a conversation id prints no COUNCIL_CONVERSATION" "$OUT" "COUNCIL_CONVERSATION"
FAKE_STDOUT="$(R1_OK COUNTER)" r1 V3
eq "COUNTER prints the conversation id" "$(printf '%s\n' "$OUT" | sed -n 's/^COUNCIL_CONVERSATION=//p')" conv-123
eq "COUNCIL_JSON is a single compact line" "$(printf '%s\n' "$OUT" | grep -c '^COUNCIL_JSON=')" 1
eq "COUNCIL_JSON carries the verdict, proposal and evidence" "$(printf '%s\n' "$OUT" | sed -n 's/^COUNCIL_JSON=//p' | jq -r '[.verdict,.proposal,.evidence] | join("|")')" "COUNTER|p|e"
FAKE_STDOUT="$(R2_OK REJECT)" r2 V4
eq "round 2 prints exactly verdict and json" "$(printf '%s\n' "$OUT" | sed 's/=.*//' | tr '\n' ' ')" "COUNCIL_VERDICT COUNCIL_JSON "
eq "round 2 json carries a reason" "$(printf '%s\n' "$OUT" | sed -n 's/^COUNCIL_JSON=//p' | jq -r .reason)" r
# structured output delivered as a JSON string (some agy builds) is parsed the same way
FAKE_STDOUT='{"conversation_id":"conv-123","status":"SUCCESS","structured_output":"{\"verdict\":\"COUNTER\",\"proposal\":\"p\",\"evidence\":\"e\"}"}' r1 V5
eq "string-encoded structured_output accepted" "$RC" 0; has "string-encoded verdict" "$OUT" "COUNCIL_VERDICT=COUNTER"

# ---- every non-verdict outcome: rc >= 6 (or refusal 3-5), PEER_UNAVAILABLE on stdout, no verdict line ----
declare_codes=""
outage() { # <name> <expected rc> <expected reason>
  eq "$1 rc" "$RC" "$2"; has "$1 reason" "$OUT" "PEER_UNAVAILABLE reason=$3"
  hasnt "$1 no verdict line" "$OUT" "COUNCIL_VERDICT"
  declare_codes="$declare_codes $1=$RC"
}
badresp() { # <name> <round> <stdout> <reason>
  if [ "$2" = 1 ]; then FAKE_STDOUT="$3" r1 "$1"; else FAKE_STDOUT="$3" r2 "$1"; fi; outage "$1" 8 "$4"
}
# wrong-round verdicts and malformed verdict objects
badresp ACCEPT_in_r1 1 "$(R1_OK ACCEPT)" invalid_verdict
badresp REJECT_in_r1 1 "$(R1_OK REJECT)" invalid_verdict
badresp AGREE_in_r2  2 "$(R2_OK AGREE)" invalid_verdict
badresp COUNTER_in_r2 2 "$(R2_OK COUNTER)" invalid_verdict
badresp lowercase    1 "$(R1_OK agree)" invalid_verdict
badresp empty_verdict 1 "$(R1_OK '')" invalid_verdict
badresp no_proposal  1 '{"conversation_id":"c","status":"SUCCESS","structured_output":{"verdict":"AGREE","evidence":"e"}}' invalid_verdict
badresp blank_proposal 1 '{"conversation_id":"c","status":"SUCCESS","structured_output":{"verdict":"AGREE","proposal":"   ","evidence":"e"}}' invalid_verdict
badresp empty_evidence 1 '{"conversation_id":"c","status":"SUCCESS","structured_output":{"verdict":"AGREE","proposal":"p","evidence":""}}' invalid_verdict
badresp num_evidence 1 '{"conversation_id":"c","status":"SUCCESS","structured_output":{"verdict":"AGREE","proposal":"p","evidence":5}}' invalid_verdict
badresp no_reason    2 '{"conversation_id":"conv-123","status":"SUCCESS","structured_output":{"verdict":"ACCEPT"}}' invalid_verdict
badresp verdict_number 1 '{"conversation_id":"c","status":"SUCCESS","structured_output":{"verdict":1,"proposal":"p","evidence":"e"}}' invalid_verdict
badresp struct_array 1 '{"conversation_id":"c","status":"SUCCESS","structured_output":["AGREE"]}' invalid_verdict
badresp is_error     1 '{"conversation_id":"c","is_error":true,"structured_output":{"verdict":"AGREE","proposal":"p","evidence":"e"}}' agy_error
badresp json_array   1 '[1,2]' bad_output
badresp empty_out    1 '' bad_output
badresp prose        1 'AGREE, option A looks right' bad_output
badresp r2_noconv    2 '{"status":"SUCCESS","structured_output":{"verdict":"ACCEPT","reason":"r"}}' conversation_lost
badresp status_missing_struct 1 '{"conversation_id":"c","status":"SUCCESS"}' no_structured_output
# a timeout reported in the JSON even though agy exited 0
FAKE_STDOUT='{"status":"ERROR","finished_reason":"print_timeout"}' r1 print_timeout_rc0; outage print_timeout_rc0 7 timeout
FAKE_RC=2 FAKE_STDOUT="$(R1_OK AGREE)" r1 rc2;   outage rc2_with_valid_json 8 agy_error
FAKE_RC=1 FAKE_STDOUT="" r1 rc1;                  outage rc1_empty 8 agy_error
FAKE_RC=3 FAKE_STDOUT="" r1 rc3;                  outage agy_rc3_is_timeout 7 timeout
eq "agy's own exit 3 is never passed through as 3" "$([ "$RC" -ne 3 ] && echo mapped)" mapped
FAKE_SIDE='sleep 30' r1 hang --timeout 2;         outage hang 7 watchdog
CC_PATH="/usr/bin:/bin" r1 noagy;                 outage no_agy 6 agy_missing
# a PATH that does not resolve agy but has a directory named agy is not a binary either
mkdir -p "$TMP/dirpath/agy"; CC_PATH="$TMP/dirpath:/usr/bin:/bin" r1 agydir
eq "a directory named agy is not an agy binary (never a verdict)" "$([ "$RC" -ge 6 ] && echo outage)" outage
hasnt "no verdict from a directory named agy" "$OUT" "COUNCIL_VERDICT"
FAKE_SIDE='echo x > ./w' r1 voided;               outage guard_void 9 guard_tripped

echo "# codes seen:$declare_codes"
# distinct causes have distinct codes: timeout 7, missing agy 6, bad response 8, guard 9; refusals 3/4/5
RC_TIMEOUT="$(printf '%s' "$declare_codes" | tr ' ' '\n' | sed -n 's/^hang=//p')"
RC_NOAGY="$(printf '%s' "$declare_codes" | tr ' ' '\n' | sed -n 's/^no_agy=//p')"
RC_BAD="$(printf '%s' "$declare_codes" | tr ' ' '\n' | sed -n 's/^AGREE_in_r2=//p')"
RC_VOID="$(printf '%s' "$declare_codes" | tr ' ' '\n' | sed -n 's/^guard_void=//p')"
BRIEF_F="$TMP/none.json" r1 REF; RC_REF=$RC
TITAN_COUNCIL_DEPTH=1 r1 REC; RC_REC=$RC
ALL="$RC_NOAGY $RC_TIMEOUT $RC_BAD $RC_VOID $RC_REF $RC_REC"
eq "six outcome classes use six distinct codes" "$(printf '%s\n' $ALL | sort -u | wc -l | tr -d ' ')" 6
eq "codes are 6 7 8 9 (outages) and 3 4 (refusals)" "$(printf '%s\n' $ALL | sort -n | tr '\n' ' ')" "3 4 6 7 8 9 "
for c in $RC_NOAGY $RC_TIMEOUT $RC_BAD $RC_VOID; do [ "$c" -ge 6 ] && ok "outage code $c is >= 6 (caller rule: continue without a council)" || bad "outage code $c < 6"; done
eq "outages leave nothing behind" "$(leftovers)" ""

# refusals (3-5) print COUNCIL_REFUSED, not PEER_UNAVAILABLE; usage errors (2) print neither on stdout
BRIEF_F="$TMP/none.json" r1 R3; has "refusal prints COUNCIL_REFUSED" "$OUT" "COUNCIL_REFUSED reason="; hasnt "refusal is not PEER_UNAVAILABLE" "$OUT" "PEER_UNAVAILABLE"
TITAN_COUNCIL_DEPTH=1 r1 R4; has "recursion prints COUNCIL_REFUSED reason=recursion" "$OUT" "COUNCIL_REFUSED reason=recursion"
r1 R2 --timeout 0; eq "usage error prints nothing on stdout" "$OUT" ""
finish
