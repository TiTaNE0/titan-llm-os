#!/usr/bin/env bash
# DoD 3 (operator reading): print mode with --disable-slash-commands/--print-timeout/--output-format json/
# --json-schema/--sandbox and no --mode; the peer model id comes only from council.peer; no model name in tracked
# files; round 2 resumes the round-1 conversation without resending the brief. The gateway pins the default flags
# and one quoted peer; this adds: --timeout reaches --print-timeout, bounds, each config spelling, only the
# council block is read, invalid peers, same workspace for both rounds, round-2 content, help text, and a wider
# no-model-name scan over everything the atom prints or the change touches.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# --timeout reaches agy as --print-timeout <n>s and the watchdog is derived from it
r1 T1 --timeout 45; eq "timeout rc" "$RC" 0
has "--print-timeout follows --timeout" "$(argv_s)" " --print-timeout 45s "
hasnt "no default 300s when --timeout given" "$(argv_s)" " 300s "
FAKE_STDOUT="$(R2_OK ACCEPT)" r2 T1r2 --timeout 7
has "round 2 --print-timeout follows --timeout" "$(argv_s)" " --print-timeout 7s "
C0="$(calls)"
for bad_t in 0 1801 abc -5 "" 3.5; do
  r1 TB --timeout "$bad_t"; eq "--timeout '$bad_t' is a usage error" "$RC" 2
done
eq "usage errors make no call" "$(calls)" "$C0"
r1 T1max --timeout 1800; eq "--timeout 1800 accepted" "$RC" 0

# the model id comes from council.peer exactly as written, in every YAML spelling
peer_arg() { # <config body> -> the value after --model, or NONE
  printf '%s' "$1" > "$TMP/c.yaml"; CFG="$TMP/c.yaml" r1 PEER
  [ "$RC" -eq 0 ] || { echo "RC$RC"; return; }
  awk '/^--model$/{getline; print; f=1; exit} END{if(!f) print "NONE"}' "$TMP/argv.last"
}
eq "double-quoted" "$(peer_arg $'council:\n  peer: "alpha-1"\n')" alpha-1
eq "single-quoted" "$(peer_arg $'council:\n  peer: \'beta-2\'\n')" beta-2
eq "unquoted" "$(peer_arg $'council:\n  peer: gamma-3\n')" gamma-3
eq "unquoted with trailing comment" "$(peer_arg $'council:\n  peer: delta-4   # why\n')" delta-4
eq "quoted with trailing comment" "$(peer_arg $'council:\n  peer: "eps-5" # why\n')" eps-5
eq "four-space indent" "$(peer_arg $'council:\n    peer: zeta-6\n')" zeta-6
eq "peer after a comment line and another key in the block" "$(peer_arg $'council:\n  # note\n  other: 1\n  peer: eta-7\n')" eta-7
eq "council block in the middle of a larger config" "$(peer_arg $'host: loop\nscope:\n  - a\ncouncil:\n  peer: theta-8\ninterval: 30m\n')" theta-8
eq "model id with dots, colons and slashes survives" "$(peer_arg $'council:\n  peer: "vendor/model:1.5-x"\n')" "vendor/model:1.5-x"
eq "the word default omits the model flag" "$(peer_arg $'council:\n  peer: default\n')" NONE

# only the council block is read: a peer key elsewhere is not a council peer
C0="$(calls)"
printf 'other:\n  peer: wrong-1\ncouncil:\n  x: 1\n' > "$TMP/c2.yaml"
CFG="$TMP/c2.yaml" r1 P2; eq "peer under another block is ignored: rc 6" "$RC" 6; has "reason peer_not_configured" "$OUT" "reason=peer_not_configured"
printf 'council:\n  x: 1\nafter:\n  peer: wrong-2\n' > "$TMP/c3.yaml"
CFG="$TMP/c3.yaml" r1 P3; eq "peer after the block ends is ignored: rc 6" "$RC" 6
printf 'peer: wrong-3\n' > "$TMP/c4.yaml"; CFG="$TMP/c4.yaml" r1 P4; eq "top-level peer key is ignored: rc 6" "$RC" 6
printf '# council:\n#   peer: wrong-4\n' > "$TMP/c5.yaml"; CFG="$TMP/c5.yaml" r1 P5; eq "commented-out block is ignored: rc 6" "$RC" 6
printf 'council:\n  peer: -evil\n' > "$TMP/c6.yaml"; CFG="$TMP/c6.yaml" r1 P6
eq "peer with a leading dash is refused: rc 6" "$RC" 6; has "reason peer_invalid" "$OUT" "reason=peer_invalid"
printf 'council:\n  peer: "a\tb"\n' > "$TMP/c7.yaml"; CFG="$TMP/c7.yaml" r1 P7
eq "peer with a control character is refused: rc 6" "$RC" 6; has "reason peer_invalid" "$OUT" "reason=peer_invalid"
eq "no config reached agy" "$(calls)" "$C0"
eq "no leftovers after config refusals" "$(leftovers)" ""
# the config is only read
printf 'council:\n  peer: "keep-1"\n' > "$TMP/c8.yaml"; CK="$(cksum < "$TMP/c8.yaml")"; CFG="$TMP/c8.yaml" r1 P8
eq "config file untouched by a call" "$(cksum < "$TMP/c8.yaml")" "$CK"

# round 2 resumes: same peer, same flags, same conversation, same workspace path as round 1; brief not resent
FAKE_STDOUT="$(R1_OK COUNTER)" r1 RES; CONV="$(printf '%s\n' "$OUT" | sed -n 's/^COUNCIL_CONVERSATION=//p')"
WS1="$(cat "$TMP/pwd.last")"
eq "round 1 handed back a conversation id" "$CONV" conv-123
FAKE_STDOUT="$(R2_OK ACCEPT)" run --task RES --round 2 --conversation "$CONV" --reply-file "$REPLY" --guard-dir "$GUARD"
eq "round 2 rc" "$RC" 0; WS2="$(cat "$TMP/pwd.last")"
eq "round 2 runs from the same workspace path as round 1" "$WS2" "$WS1"
A="$(argv_s)"
has "round 2 --conversation carries the id from round 1" "$A" " --conversation conv-123 "
has "round 2 keeps the same model" "$A" " --model peer-model-x "
for f in " --sandbox " " --disable-slash-commands " " --output-format json " " --json-schema "; do has "round 2 argv has$f" "$A" "$f"; done
hasnt "round 2 argv has no --mode" "$A" " --mode "
eq "round 2 argv has exactly one --conversation" "$(grep -c '^--conversation$' "$TMP/argv.last")" 1
P="$(cat "$TMP/prompt.last")"
has "round 2 prompt carries the proposal verbatim" "$P" "PROPMARK-9c1 use option A"
has "round 2 prompt carries the rationale verbatim" "$P" "RATMARK-9c1 it fixes the key"
for m in GOALMARK DIFFMARK PRIORMARK HYPMARK OPTAMARK OPTBMARK; do hasnt "round 2 prompt omits the $m brief field" "$P" "$m-9c1"; done
for lbl in "GOAL:" "ERROR OR DIFF:" "PRIOR ATTEMPTS:" "HYPOTHESIS:" "OPTION A:" "OPTION B:"; do hasnt "round 2 prompt has no '$lbl' section" "$P" "$lbl"; done
# round 1 never carries --conversation
r1 R1only; hasnt "round 1 argv has no --conversation" "$(argv_s)" "--conversation"
# conversation id and round-shape misuse are usage errors, no call
C0="$(calls)"
run --task X --round 2 --conversation 'a b' --reply-file "$REPLY" --guard-dir "$GUARD"; eq "conversation with a space: usage error" "$RC" 2
run --task X --round 2 --conversation 'x;rm' --reply-file "$REPLY" --guard-dir "$GUARD"; eq "conversation with shell metacharacters: usage error" "$RC" 2
run --task X --round 2 --reply-file "$REPLY" --guard-dir "$GUARD"; eq "round 2 without --conversation: usage error" "$RC" 2
run --task X --round 2 --conversation c1 --guard-dir "$GUARD"; eq "round 2 without --reply-file: usage error" "$RC" 2
run --task X --round 1 --reply-file "$REPLY" --brief-file "$BRIEF" --guard-dir "$GUARD"; eq "round 1 with --reply-file: usage error" "$RC" 2
run --task X --round 3 --brief-file "$BRIEF" --guard-dir "$GUARD"; eq "round 3: usage error" "$RC" 2
run --task X --round 1 --brief-file "$BRIEF" --guard-dir "$GUARD" --bogus 1; eq "unknown flag: usage error" "$RC" 2
run --task X --round 1 --brief-file "$BRIEF"; eq "missing --guard-dir: usage error" "$RC" 2
run --task X --round 1 --brief-file "$BRIEF" --guard-dir "$TMP/atmp"; eq "guard dir outside a git work tree: usage error" "$RC" 2
eq "usage errors made no call" "$(calls)" "$C0"
eq "usage errors left nothing behind" "$(leftovers)" ""
# an agy that echoes a different conversation back is not a resume
FAKE_STDOUT="$(R2_OK ACCEPT | sed 's/conv-123/conv-other/')" r2 mismatch; eq "round 2 answer from another conversation: rc 8" "$RC" 8

# help: lists only the atom's own flags and the exit codes; never the agy model flag or a --mode flag
C0="$(calls)"; run --help; eq "--help exits 0" "$RC" 0
for c in "0  valid" "2  usage" "3  brief" "4  recursion" "5  another" "6  PEER_UNAVAILABLE" "7  PEER_UNAVAILABLE" "8  PEER_UNAVAILABLE" "9  PEER_UNAVAILABLE"; do has "help lists exit $c" "$OUT" "$c"; done
hasnt "help never mentions --model" "$OUT" "--model"; hasnt "help never mentions --mode" "$OUT" "--mode"
eq "help made no call" "$(calls)" "$C0"

# no model name anywhere: atom code, atom help/prompt output, template, and the council: block's example text
SCAN='(gemini|claude|gpt|grok|sonnet|opus|haiku)[- ]?[0-9]'
eq "atom code has no model id token" "$(grep -v '^[[:space:]]*#' "$ATOM" | grep -ciE "$SCAN")" 0
eq "atom has no literal --model value" "$(grep -v '^[[:space:]]*#' "$ATOM" | grep -cE -- "--model[[:space:]=]+[\"']?[A-Za-z0-9]")" 0
eq "atom --model is only ever given the variable" "$(grep -c -- '--model "\$PEER"' "$ATOM")" 1
eq "template has no model id token" "$(grep -v '^[[:space:]]*#' "$TEMPLATE" | grep -ciE "$SCAN")" 0
eq "template council block comment names no model id" "$(sed -n '/^# COUNCIL/,/^council:/p' "$TEMPLATE" | grep -ciE "$SCAN")" 0
eq "template comment lines added for council do not contain --model" "$(sed -n '/^# COUNCIL/,/^council:/p' "$TEMPLATE" | grep -c -- '--model')" 0
r1 SCANPROMPT; hasnt "round 1 prompt names no model" "$(cat "$TMP/prompt.last")" "peer-model-x"
eq "template: peer empty by default" "$(awk '/^council:/{b=1;next} b&&/^[^[:space:]#]/{b=0} b&&/^[[:space:]]+peer:/{print; exit}' "$TEMPLATE")" '  peer: ""'
eq "template: last line unchanged" "$(tail -n 1 "$TEMPLATE")" "degraded_spec_gate: false"
eq "template: council block precedes the DEGRADED block" "$(awk '/^council:/{c=NR} /^# DEGRADED/{d=NR} END{print (c<d)}' "$TEMPLATE")" 1
finish
