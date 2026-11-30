#!/usr/bin/env bash
# DoD 3: one append-only file per project under 04_Logs/Decisions/; concurrent sessions in different
# projects never write the same file.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"
for p in Alpha Beta Gamma.v2 delta-x; do good "$V" "$p" T "e-$p" project >/dev/null; done
eq "one file per project, nothing else" "$(ls -A "$D" | tr '\n' ' ')" "Alpha.md Beta.md Gamma.v2.md delta-x.md "
for p in Alpha Beta Gamma.v2 delta-x; do
  eq "$p.md holds only its own entry" "$(grep -E "$ENTRY_RE" "$D/$p.md" | grep -vc "project: $p |")" 0
  eq "$p.md has exactly one entry" "$(ents "$D/$p.md")" 1
done
good "$V" Alpha T a2 project >/dev/null; cp "$D/Alpha.md" "$TMP/s2"
good "$V" Alpha T a3 task >/dev/null
cmp -s "$TMP/s2" <(head -c "$(wc -c < "$TMP/s2")" "$D/Alpha.md") && ok "earlier content is an untouched byte prefix" || bad "earlier content modified"
cp "$D/Beta.md" "$TMP/beta.b"; good "$V" Alpha T a4 project >/dev/null
cmp -s "$TMP/beta.b" "$D/Beta.md" && ok "a write to Alpha leaves Beta.md byte-identical" || bad "Beta.md changed by an Alpha write"
V3="$TMP/v3"; mkvault "$V3"; D3="$V3/04_Logs/Decisions"
mkdir -p "$TMP/rcs"; n=0
for k in 1 2 3 4 5 6 7 8; do
  for p in P1 P2 P3; do
    n=$((n + 1)); ( good "$V3" "$p" "T$n" "conc-$p-$k" project >/dev/null 2>&1; echo $? > "$TMP/rcs/rc.$n" ) &
  done
done
wait
BADRC=0; for f in "$TMP"/rcs/rc.*; do [ "$(cat "$f")" = 0 ] || BADRC=$((BADRC + 1)); done
eq "all 24 concurrent writers exit 0" "$(ls "$TMP"/rcs | wc -l | tr -d ' ') bad=$BADRC" "24 bad=0"
for p in P1 P2 P3; do
  eq "$p.md has 8 entries" "$(ents "$D3/$p.md")" 8
  eq "$p.md entries all belong to $p" "$(grep -E "$ENTRY_RE" "$D3/$p.md" | grep -c "project: $p | ")" 8
  eq "$p.md title once" "$(grep -c '^# Decision Log$' "$D3/$p.md")" 1
  eq "$p.md every entry is a whole line" "$(grep -E "$ENTRY_RE" "$D3/$p.md" | grep -cE "$FULL_RE")" 8
done
eq "only the three project files exist" "$(ls -A "$D3" | tr '\n' ' ')" "P1.md P2.md P3.md "
V4="$TMP/v4"; mkvault "$V4"; D4="$V4/04_Logs/Decisions"
for k in 1 2 3 4 5 6 7 8 9 10; do for p in P1 P2; do ( good "$V4" "$p" T "g-$p-$k" global >/dev/null 2>&1 ) & done; done
wait
eq "global file keeps all 20 concurrent lines" "$(ents "$D4/_global.md")" 20
eq "global lines all whole" "$(grep -E "$ENTRY_RE" "$D4/_global.md" | grep -cE "$FULL_RE")" 20
eq "global file title once (seeded exactly once)" "$(grep -c '^# Decision Log$' "$D4/_global.md")" 1
finish
