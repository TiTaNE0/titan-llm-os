#!/usr/bin/env bash
# DoD 2: decision_lookup.sh is read-only (no writes, no file creation, no telemetry), any persona.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"
good "$V" Alpha T ro1 project >/dev/null; good "$V" Alpha T ro2 global >/dev/null
mv "$V/04_Logs/Telemetry" "$TMP/tel_moved"
BEFORE="$(snap "$V")"; BT="$(find "$V" | sort | wc -l)"
lk "$V" --project Alpha --query ro >/dev/null
lk "$V" --project Alpha --query nomatchzzz >/dev/null
lk "$V" --project Missing --query ro >/dev/null
lk "$V" --project Alpha --query 'a.b[' >/dev/null
lk "$V" --project Alpha >/dev/null 2>&1
eq "no file content changed" "$(snap "$V")" "$BEFORE"
eq "no file or dir created (tree listing unchanged)" "$(find "$V" | sort | wc -l)" "$BT"
[ ! -e "$V/04_Logs/Telemetry" ] && ok "no telemetry written" || bad "lookup wrote telemetry"
[ ! -e "$D/Missing.md" ] && ok "no file created for unknown project" || bad "lookup created Missing.md"
chmod -R a-w "$D"
OUT="$(lk "$V" --project Alpha --query ro)"; RC=$?
chmod -R u+w "$D"
eq "succeeds on a read-only tree" "$RC" 0; eq "returns both lines on read-only tree" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 2
printf '%s\n' "$ARCH_JSON" > "$V/.session_state.json"; lk "$V" --project Alpha --query ro >/dev/null; eq "Architect persona allowed" "$?" 0
mv "$V/.session_state.json" "$TMP/ss_moved"; lk "$V" --project Alpha --query ro >/dev/null; eq "no session file allowed" "$?" 0
S="$(grep -vE '^[[:space:]]*#' "$VAULT/.scripts/decision_lookup.sh")"
hasnt "no emit_telemetry call" "$S" "emit_telemetry"
hasnt "no persona_check call" "$S" "persona_check"
hasnt "no mkdir" "$S" "mkdir"
hasnt "no append redirection" "$S" ">>"
finish
