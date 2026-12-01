#!/usr/bin/env bash
# DoD 2: six brief fields; exit 3 and no call for a missing field or a brief over 3200 characters; never truncates.
# The builder's gateway pins single missing/blank/numeric/unknown fields and the 3200/3201 boundary. This adds
# the edges seen from outside: limit is a SUM across fields, unreadable and non-object files, null values,
# several defects at once, the brief file is never rewritten, refusals leave no lock/workspace and write a
# refused telemetry row, and the 3200-char case round-trips every byte into the prompt.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

refused() { # <name> <expected reason fragment>
  local c0="$CALLS0"
  eq "$1 rc 3" "$RC" 3
  has "$1 reason" "$OUT" "COUNCIL_REFUSED reason=$2"
  eq "$1 no agy call" "$(calls)" "$c0"
  eq "$1 no leftovers" "$(leftovers)" ""
  hasnt "$1 no PEER_UNAVAILABLE (it is a refusal, not an outage)" "$OUT" "PEER_UNAVAILABLE"
}
CALLS0="$(calls)"

# the limit is a sum over the six values: six fields of 534 chars = 3204 > 3200
S="$(rep s 534)"
jq -n --arg s "$S" '{goal:$s,error_or_diff:$s,prior_attempts:$s,hypothesis:$s,option_a:$s,option_b:$s}' > "$TMP/sum.json"
BRIEF_F="$TMP/sum.json" r1 sum_over; refused sum_over "too_long:3204"
S="$(rep s 533)"; T="$(rep t 2)"
jq -n --arg s "$S" --arg t "$T" '{goal:$s,error_or_diff:$s,prior_attempts:$s,hypothesis:$s,option_a:$s,option_b:($s+$t)}' > "$TMP/sum_ok.json"
BRIEF_F="$TMP/sum_ok.json" r1 sum_exact
eq "sum of exactly 3200 across six fields is accepted" "$RC" 0
for k in goal option_b; do
  v="$(jq -r ".$k" "$TMP/sum_ok.json")"
  grep -qF -- "$v" "$TMP/prompt.last" && ok "no truncation: $k verbatim in prompt" || bad "$k truncated in prompt"
done

# refusal never edits the caller's file
CK0="$(cksum < "$TMP/sum.json")"; BRIEF_F="$TMP/sum.json" r1 untouched >/dev/null
eq "an over-limit brief file is left byte-identical" "$(cksum < "$TMP/sum.json")" "$CK0"

# unreadable and non-object payloads
CALLS0="$(calls)"
BRIEF_F="$TMP/does_not_exist.json" r1 nofile; refused nofile "unreadable"
printf '[1,2,3]' > "$TMP/arr.json"; BRIEF_F="$TMP/arr.json" r1 array; refused array "invalid_json"
printf '"just a string"' > "$TMP/str.json"; BRIEF_F="$TMP/str.json" r1 scalar; refused scalar "invalid_json"
: > "$TMP/empty.json"; BRIEF_F="$TMP/empty.json" r1 emptyfile; refused emptyfile "invalid_json"
printf '{}' > "$TMP/obj.json"; BRIEF_F="$TMP/obj.json" r1 emptyobj; refused emptyobj "missing_field:goal"
jq '.option_a = null' "$BRIEF" > "$TMP/null.json"; BRIEF_F="$TMP/null.json" r1 nullval; refused nullval "not_string:option_a"
jq '.hypothesis = ["a"]' "$BRIEF" > "$TMP/list.json"; BRIEF_F="$TMP/list.json" r1 listval; refused listval "not_string:hypothesis"
jq '.prior_attempts = ""' "$BRIEF" > "$TMP/e.json"; BRIEF_F="$TMP/e.json" r1 emptystr; refused emptystr "empty_field:prior_attempts"
jq '.goal = "\n\t  "' "$BRIEF" > "$TMP/ws.json"; BRIEF_F="$TMP/ws.json" r1 wsonly; refused wsonly "empty_field:goal"
# case-sensitive key names: a near-miss is a missing field
jq 'with_entries(if .key == "goal" then .key = "Goal" else . end)' "$BRIEF" > "$TMP/case.json"; BRIEF_F="$TMP/case.json" r1 casekey
eq "wrong-case key is refused" "$RC" 3
# two JSON documents in one file is not a brief
cat "$BRIEF" "$BRIEF" > "$TMP/two.json"; BRIEF_F="$TMP/two.json" r1 two; refused two "invalid_json"

# refusal is also telemetry: one error E3 row, macro council_call_r1_refused, persona/task carried
CALLS0="$(calls)"; N0="$(telrows)"
BRIEF_F="$TMP/obj.json" r1 "[[Tel_Task]]" --source-persona Executioner
ROW="$(last_row)"
eq "refusal wrote one telemetry row" "$(( $(telrows) - N0 ))" 1
eq "refusal macro" "$(printf '%s' "$ROW" | jq -r .macro)" council_call_r1_refused
eq "refusal status" "$(printf '%s' "$ROW" | jq -r .status)" error
eq "refusal error class" "$(printf '%s' "$ROW" | jq -r .error_class)" E3
eq "refusal persona" "$(printf '%s' "$ROW" | jq -r .persona)" Executioner
eq "refusal task has the [[ ]] wrapper stripped" "$(printf '%s' "$ROW" | jq -r .task)" Tel_Task

# a refusal precedes the peer check: an unconfigured peer does not hide a bad brief
printf 'council:\n  peer: ""\n' > "$TMP/cfg_empty.yaml"
CFG="$TMP/cfg_empty.yaml" BRIEF_F="$TMP/obj.json" r1 order; eq "bad brief with empty peer is still exit 3" "$RC" 3

# a 3200-character brief made of one huge field plus five 1-char fields reaches the peer byte for byte
BIG="$(rep x 3195)"
jq -n --arg g "$BIG" '{goal:$g,error_or_diff:"a",prior_attempts:"b",hypothesis:"c",option_a:"d",option_b:"e"}' > "$TMP/big.json"
BRIEF_F="$TMP/big.json" r1 big; eq "3200 chars accepted" "$RC" 0
grep -qF -- "GOAL: $BIG" "$TMP/prompt.last" && ok "3195-char goal delivered whole after its label" || bad "goal not delivered whole"
# JSON escapes count by the decoded character, not the escaped width
jq -n --arg g "$(printf 'line1\nline2\t"q"\\')" '{goal:$g,error_or_diff:"a",prior_attempts:"b",hypothesis:"c",option_a:"d",option_b:"e"}' > "$TMP/esc.json"
BRIEF_F="$TMP/esc.json" r1 esc; eq "escaped characters accepted" "$RC" 0
grep -qF -- 'line1' "$TMP/prompt.last" && grep -qF -- '"q"' "$TMP/prompt.last" && ok "escapes decoded into prompt" || bad "escapes lost"
finish
