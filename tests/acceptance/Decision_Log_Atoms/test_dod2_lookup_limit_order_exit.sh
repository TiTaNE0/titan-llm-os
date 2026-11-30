#!/usr/bin/env bash
# DoD 2: decision_lookup.sh --project --query prints at most 5 matching lines from the project file and
# _global.md, newest first; exit 0 with matches, exit 1 with none.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"; mkdir -p "$D"
P="2027-03-04T05:06:"
seed "$D/Proj.md"
{ # written out of chronological order on purpose
  entry "${P}30Z" Proj "needle mid"
  entry "${P}10Z" Proj "needle oldest"
  entry "${P}50Z" Proj "needle newest-project"
  entry "${P}20Z" Proj "haystack only"
  entry "${P}40Z" Proj "needle fourth"
} >> "$D/Proj.md"
seed "$D/_global.md"
{ entry "${P}45Z" Other "needle global-a"; entry "${P}05Z" Other "needle global-oldest"; entry "${P}55Z" Other "needle global-newest"; } >> "$D/_global.md"
seed "$D/Other.md"; entry "${P}59Z" Other "needle other-project-must-not-appear" >> "$D/Other.md"

OUT="$(lk "$V" --project Proj --query needle)"; RC=$?
eq "exit 0 with matches" "$RC" 0
eq "at most 5 lines (7 candidates exist)" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 5
eq "newest first, project and global interleaved by timestamp" \
  "$(printf '%s\n' "$OUT" | cut -c3-22 | tr '\n' ' ')" "${P}55Z ${P}50Z ${P}45Z ${P}40Z ${P}30Z "
hasnt "the two oldest matches are cut by the limit" "$OUT" "oldest"
hasnt "another project's file is never read" "$OUT" "other-project-must-not-appear"
hasnt "non-matching line excluded" "$OUT" "haystack"
eq "output lines are raw entry lines" "$(printf '%s\n' "$OUT" | grep -cE "$FULL_RE")" 5

OUT="$(lk "$V" --project Proj --query "needle global")"; eq "partial: exit 0" "$?" 0
eq "partial: all three global matches" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 3
eq "partial: newest first" "$(printf '%s\n' "$OUT" | head -n1 | cut -c3-22)" "${P}55Z"
eq "two matches only for 'newest'" "$(lk "$V" --project Proj --query newest | wc -l | tr -d ' ')" 2

eq "case-insensitive" "$(lk "$V" --project Proj --query NEEDLE | wc -l | tr -d ' ')" 5
eq "matches text in the basis field" "$(lk "$V" --project Proj --query 'basis: b' | wc -l | tr -d ' ')" 5

OUT="$(lk "$V" --project Proj --query zzz-no-such)"; RC=$?
eq "no match: exit 1" "$RC" 1; eq "no match: stdout empty" "$OUT" ""
OUT="$(lk "$V" --project Proj --query "Decision Log")"; RC=$?
eq "template text never matches (exit 1)" "$RC" 1; eq "template text never matches (stdout empty)" "$OUT" ""
OUT="$(lk "$V" --project Proj --query "ISO8601Z")"; eq "schema example line is not an entry (exit 1)" "$?" 1
OUT="$(lk "$V" --project NoSuchProj --query "global-a")"; RC=$?
eq "project file absent: global still searched, exit 0" "$RC" 0; has "project absent: global line returned" "$OUT" "global-a"
V2="$TMP/v2"; mkvault "$V2"; OUT="$(lk "$V2" --project Proj --query x)"; RC=$?
eq "no Decisions dir: exit 1" "$RC" 1; eq "no Decisions dir: empty stdout" "$OUT" ""
lk "$V" --project Proj >/dev/null 2>&1; eq "missing --query exit 3" "$?" 3
lk "$V" --project Proj --query "" >/dev/null 2>&1; eq "empty --query exit 3" "$?" 3
lk "$V" --query needle >/dev/null 2>&1; eq "missing --project exit 3" "$?" 3
lk "$V" --project ../x --query needle >/dev/null 2>&1; eq "traversal project exit 3" "$?" 3
lk "$V" --project _global --query needle >/dev/null 2>&1; eq "_global as project exit 3" "$?" 3
lk "$V" --project Proj --query needle --bogus >/dev/null 2>&1; eq "unknown flag exit 3" "$?" 3
good "$V" RT T "rt-unique-topic" project >/dev/null; sleep 1; good "$V" RT T "rt-unique-topic second" global >/dev/null
OUT="$(lk "$V" --project RT --query rt-unique-topic)"; eq "round trip: exit 0" "$?" 0
eq "round trip: 2 lines (project + global)" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 2
has "round trip: later write first" "$(printf '%s\n' "$OUT" | head -n1)" "second"
finish
