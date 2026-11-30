#!/usr/bin/env bash
# DoD 2/4: a query with regex characters is plain text, never a pattern, never a crash.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"; mkdir -p "$D"
P="2027-01-01T00:00:"
seed "$D/R.md"
{
  entry "${P}01Z" R 'a.b*c[1]'
  entry "${P}02Z" R 'axbbbc1'
  entry "${P}03Z" R 'C:\temp\x'
  entry "${P}04Z" R '(open paren'
  entry "${P}05Z" R 'cost $5 ^caret'
  entry "${P}06Z" R 'x+y?z{2}'
  entry "${P}07Z" R 'xxyyzz'
  entry "${P}08Z" R 'back\\slash'
  entry "${P}09Z" R 'a|b alt'
  entry "${P}10Z" R 'plain a only'
} >> "$D/R.md"
q() { OUT="$(lk "$V" --project R --query "$1")"; RC=$?; N="$(printf '%s' "$OUT" | grep -c '^- ')"; }
q 'a.b*c[1]';  eq "literal 'a.b*c[1]' exit" "$RC" 0; eq "literal 'a.b*c[1]' one line" "$N" 1; has "returns the literal line" "$OUT" 'topic: a.b*c[1]'; hasnt "regex decoy not returned" "$OUT" axbbbc1
q '.*';        eq "'.*' is not match-all (exit 1)" "$RC" 1
q '^- 2027';   eq "'^- 2027' anchor is literal (exit 1)" "$RC" 1
q 'C:\temp';   eq "backslash query exit" "$RC" 0; has "backslash line returned" "$OUT" 'C:\temp\x'
q 'back\\slash'; eq "double backslash taken literally exit" "$RC" 0; has "double backslash line" "$OUT" 'back\\slash'
q 'back\slash'; eq "single backslash does not match the doubled text" "$RC" 1
q '(open paren'; eq "unbalanced paren exit 0 (no regex error)" "$RC" 0; eq "unbalanced paren one line" "$N" 1
q '[zz';       eq "'[zz' unterminated class exit 1 (not 2)" "$RC" 1
q '(zzz';      eq "'(zzz' exit 1 (not 2)" "$RC" 1
q '$5 ^caret'; eq "'\$5 ^caret' literal exit" "$RC" 0; eq "'\$5 ^caret' one line" "$N" 1
q 'x+y?z{2}';  eq "'x+y?z{2}' literal exit" "$RC" 0; eq "'x+y?z{2}' one line" "$N" 1; hasnt "decoy xxyyzz not returned" "$OUT" xxyyzz
q 'a|b';       eq "'a|b' literal exit" "$RC" 0; has "'a|b' literal line returned" "$OUT" 'a|b alt'; eq "'a|b' is not an alternation (1 line)" "$N" 1
q '-e';        eq "query starting with dash handled (no match exit 1, not usage error)" "$RC" 1
q '--';        eq "query '--' handled without error (exit 0 or 1)" "$([ "$RC" -le 1 ] && echo ok)" ok
q '.';         eq "'.' matches only lines containing a literal dot" "$RC" 0
eq "'.' returns only the dot-bearing line(s), not all 10" "$N" 1
finish
