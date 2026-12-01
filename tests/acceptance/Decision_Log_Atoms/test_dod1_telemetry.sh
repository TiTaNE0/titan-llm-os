#!/usr/bin/env bash
# DoD 1: log_decision.sh emits telemetry (success and error); persona gate is Executioner-only.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"
TEL="$V/04_Logs/Telemetry/$(date -u +%Y-%m).jsonl"
good "$V" Alpha MyTask tel1 project >/dev/null
[ -f "$TEL" ] && ok "telemetry file written inside the temp vault" || bad "no telemetry file"
S="$(grep -F '"macro":"log_decision"' "$TEL" | grep -F '"status":"success"')"
has "success row persona" "$S" '"persona":"Executioner"'
has "success row task" "$S" '"task":"MyTask"'
ld "$V" --project Alpha --task T --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona Architect >/dev/null 2>&1
E4="$(grep -F '"macro":"log_decision"' "$TEL" | grep -F '"error_class":"E4"')"
has "E4 error row emitted" "$E4" '"status":"error"'
ld "$V" --project Alpha --task T --kind bogus --tier pm --topic t --decision d --basis b --scope project --source-persona Executioner >/dev/null 2>&1
has "E3 error row emitted" "$(grep -F '"macro":"log_decision"' "$TEL")" '"error_class":"E3"'
eq "telemetry write did not touch the live vault" "$([ -e "$LIVE_DECISIONS" ] && echo yes || echo no)" "$([ "$LIVE_EXISTED_AT_START" = 1 ] && echo yes || echo no)"
# a failing telemetry emitter must not break the write
printf '#!/usr/bin/env bash\nexit 1\n' > "$V/.scripts/emit_telemetry.sh"
good "$V" Alpha T tel2 project >/dev/null 2>&1; eq "append still succeeds when telemetry emitter fails" "$?" 0
finish
