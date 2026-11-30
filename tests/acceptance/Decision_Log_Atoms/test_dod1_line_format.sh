#!/usr/bin/env bash
# DoD 1: log_decision.sh appends one line with timestamp, project, task, kind, tier, topic, decision, basis, scope.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"
T0="$(date -u +%s)"
OUT="$(good "$V" Alpha "Task One" "flaky | gateway [x]" project)"; RC=$?
T1="$(date -u +%s)"
eq "exit 0" "$RC" 0
eq "exactly one entry line" "$(ents "$D/Alpha.md")" 1
L="$(grep -E "$ENTRY_RE" "$D/Alpha.md")"
rematch "full documented format" "$L" "$FULL_RE"
eq "fields after timestamp, in order" "${L#- ????-??-??T??:??:??Z }" \
  "| project: Alpha | task: [[Task One]] | kind: decision | tier: pm | topic: flaky | gateway [x] | decision: the verdict | basis: PRD 15 | scope: project"
TS="${L:2:20}"
EPOCH="$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$TS" +%s 2>/dev/null || date -u -d "$TS" +%s)"
if [ "$EPOCH" -ge $((T0 - 1)) ] && [ "$EPOCH" -le $((T1 + 1)) ]; then ok "timestamp is stamped now in UTC"; else bad "timestamp is stamped now in UTC ($TS)"; fi
eq "stdout reports path and the entry line" "$OUT" "logged: 04_Logs/Decisions/Alpha.md $L"
eq "entry is a single physical line (file ends with newline, no blank continuation)" "$(tail -c1 "$D/Alpha.md" | od -An -c | tr -d ' ')" '\n'

# task given pre-wrapped in [[ ]] is normalised, not doubled
good "$V" Alpha "[[Wrapped Task]]" wrapped >/dev/null
W="$(grep -F 'topic: wrapped' "$D/Alpha.md")"
has "wrapped task keeps single brackets" "$W" "task: [[Wrapped Task]] |"
hasnt "no doubled brackets" "$W" "[[[["

# every enum value in the DoD is accepted and recorded verbatim
for k in decision runbook deferred arbiter; do
  good "$V" Enums T "k-$k" project "$k" pm >/dev/null; eq "kind $k accepted" "$?" 0
  has "kind $k recorded" "$(grep -F "topic: k-$k" "$D/Enums.md")" "| kind: $k |"
done
for t in pm council arbiter breaker; do
  good "$V" Enums T "t-$t" project decision "$t" >/dev/null; eq "tier $t accepted" "$?" 0
  has "tier $t recorded" "$(grep -F "topic: t-$t" "$D/Enums.md")" "| tier: $t |"
done
for s in task project; do
  good "$V" Enums T "s-$s" "$s" >/dev/null; eq "scope $s accepted" "$?" 0
  has "scope $s recorded" "$(grep -F "topic: s-$s" "$D/Enums.md")" "| scope: $s"
done
# punctuation-heavy free text survives intact
good "$V" Punct T 'a "q" $HOME `x` \n & ; *' project >/dev/null
has "shell metacharacters stored literally" "$(grep -F 'topic: a' "$D/Punct.md")" 'topic: a "q" $HOME `x` \n & ; * |'
# --help is usable and writes nothing
H="$("$V/.scripts/log_decision.sh" --help 2>&1)"; eq "--help exit 0" "$?" 0; has "--help prints Usage" "$H" "Usage"
finish
