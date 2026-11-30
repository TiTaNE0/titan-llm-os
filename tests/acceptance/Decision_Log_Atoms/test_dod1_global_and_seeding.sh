#!/usr/bin/env bash
# DoD 1: creates the project file from the template when absent; global scope goes to _global.md.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"
[ -f "$TEMPLATE" ] && ok "template exists in the live vault" || bad "template missing"
good "$V" Alpha T seed1 project >/dev/null
HEAD_N="$(wc -l < "$TEMPLATE" | tr -d ' ')"
cmp -s "$TEMPLATE" <(head -n "$HEAD_N" "$D/Alpha.md") && ok "new file starts with the template verbatim" || bad "new file does not start with the template verbatim"
eq "file is template plus one entry line" "$(wc -l < "$D/Alpha.md" | tr -d ' ')" "$((HEAD_N + 1))"
# existing file is never re-seeded or rewritten
cp "$D/Alpha.md" "$TMP/before"
good "$V" Alpha T seed2 task >/dev/null
SZ="$(wc -c < "$TMP/before" | tr -d ' ')"
cmp -s "$TMP/before" <(head -c "$SZ" "$D/Alpha.md") && ok "second call only appends (old bytes intact)" || bad "second call changed existing bytes"
eq "template title occurs once" "$(grep -c '^# Decision Log$' "$D/Alpha.md")" 1
# a hand-prepared pre-existing file with its own content is preserved
printf 'custom header\n## Entries\n' > "$D/Pre.md"
good "$V" Pre T pre1 project >/dev/null
eq "pre-existing file not replaced by template" "$(head -n1 "$D/Pre.md")" "custom header"
eq "pre-existing file got the entry" "$(ents "$D/Pre.md")" 1

# global scope
good "$V" Alpha T glob1 global >/dev/null; eq "global write exit 0" "$?" 0
[ -f "$D/_global.md" ] && ok "_global.md created" || bad "_global.md not created"
cmp -s "$TEMPLATE" <(head -n "$HEAD_N" "$D/_global.md") && ok "_global.md seeded from template" || bad "_global.md not seeded from template"
has "global entry carries originating project and scope global" "$(grep -F 'topic: glob1' "$D/_global.md")" "project: Alpha | task: [[T]] | kind: decision | tier: pm | topic: glob1"
has "global entry scope field" "$(grep -F 'topic: glob1' "$D/_global.md")" "| scope: global"
eq "global entry NOT in the project file" "$(grep -cF 'topic: glob1' "$D/Alpha.md")" 0
eq "project entries NOT in _global.md" "$(grep -cE 'topic: (seed|pre)' "$D/_global.md")" 0
# global with a brand-new project does not create that project's file
good "$V" Fresh T glob2 global >/dev/null
[ ! -e "$D/Fresh.md" ] && ok "global scope creates no project file" || bad "global scope created Fresh.md"
eq "_global.md now has two entries" "$(ents "$D/_global.md")" 2
# scope task goes to the project file
good "$V" Beta T tsk1 task >/dev/null
eq "scope task lands in project file" "$(grep -cF 'topic: tsk1' "$D/Beta.md")" 1

# missing template: fallback seed still gives a valid log
V2="$TMP/v2"; mkvault "$V2" 0; good "$V2" Alpha T nt1 project >/dev/null; eq "no template: exit 0" "$?" 0
eq "no template: fallback title" "$(head -n1 "$V2/04_Logs/Decisions/Alpha.md")" "# Decision Log"
has "no template: fallback has Entries heading" "$(cat "$V2/04_Logs/Decisions/Alpha.md")" "## Entries"
eq "no template: one entry" "$(ents "$V2/04_Logs/Decisions/Alpha.md")" 1
# no seed temp files left behind
eq "no stray temp/seed files" "$(ls -A "$D" | grep -c '^\.seed')" 0
finish
