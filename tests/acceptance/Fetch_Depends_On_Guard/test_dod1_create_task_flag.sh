#!/usr/bin/env bash
# DoD 1: create_task.sh --depends-on (repeatable) writes a depends_on list; validation and refusals;
# output without the flag is byte-identical to the pre-change script.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
newsb sb; newsb_rb() { SB2="$TMP/rb"; mkvault "$SB2" red; }; newsb_rb
CT()  { (cd "$SB"  && .scripts/create_task.sh "$@" 2>"$TMP/err"); }
CTR() { (cd "$SB2" && .scripts/create_task.sh "$@" 2>"$TMP/err"); }
std() { printf '%s\n' --project P --priority medium --source-persona Executioner --epic none; }

# single and repeated flag, bare and wiki-link input, title with spaces and commas
rc=0; out="$(CT --title One --project P --priority high --source-persona Executioner --epic none --depends-on Dep_A)" || rc=$?
eq "single --depends-on exits 0" "$rc" 0
eq "stdout is exactly the task path" "$out" "02_Tasks/P/One.md"
eq "single value written" "$(grep '^depends_on:' "$SB/02_Tasks/P/One.md")" 'depends_on: ["[[Dep_A]]"]'

rc=0; out="$(CT --title Multi --project P --priority high --source-persona Executioner --epic none \
  --depends-on "Dep_A" --depends-on "[[Dep With Spaces]]" --depends-on "  [[C15.8 Root, boot|alias]] " --depends-on Dep_A)" || rc=$?
eq "repeated --depends-on exits 0" "$rc" 0
F="$SB/02_Tasks/P/Multi.md"
fm="$(awk 'NR==1{next} /^---$/{exit} {print}' "$F")"
eq "one depends_on line in frontmatter" "$(printf '%s\n' "$fm" | grep -c '^depends_on:')" 1
eq "given order kept, names normalised, duplicates not removed" "$(printf '%s\n' "$fm" | grep '^depends_on:')" \
  'depends_on: ["[[Dep_A]]", "[[Dep With Spaces]]", "[[C15.8 Root, boot]]", "[[Dep_A]]"]'
eq "depends_on is inside the first frontmatter block (closing --- follows)" "$(awk '/^---$/{c++} c==1 && /^depends_on:/{f=1} END{print f+0}' "$F")" 1
hasnt "no template placeholder left" "$(cat "$F")" "{{"
hasnt "template comment text dropped" "$(cat "$F")" "optional: titles"
eq "depends_on directly after epic" "$(printf '%s\n' "$fm" | grep -A1 '^epic:' | tail -1 | cut -c1-11)" "depends_on:"

# the dependency need not exist (created later)
eq "dependency existence is not checked" "$(ls "$SB/02_Tasks/P" | grep -c '^Dep_A')" 0

# refusals: exit 3, no file, message names the flag; error telemetry must not turn them into other codes
refuse() { local label="$1" title="$2"; shift 2; local rc=0
  CT --title "$title" --project P --priority low --source-persona Executioner --epic none "$@" >/dev/null || rc=$?
  eq "refuse $label: exit 3" "$rc" 3
  has "refuse $label: stderr names --depends-on" "$(cat "$TMP/err")" "--depends-on"
  [ ! -e "$SB/02_Tasks/P/$title.md" ] && ok "refuse $label: no file written" || bad "refuse $label: file written"
  [ -z "$(ls -A "$SB/02_Tasks/P" | grep '^\.create_task' )" ] && ok "refuse $label: no temp file left" || bad "refuse $label: temp left"; }
refuse "empty value" R1 --depends-on ""
refuse "no value" R2 --depends-on
refuse "none" R3 --depends-on none
refuse "[[none]]" R3b --depends-on "[[none]]"
refuse "slash" R4 --depends-on "a/b"
refuse "double quote" R5 --depends-on 'X"Y'
refuse "backslash" R6 --depends-on 'X\Y'
refuse "open bracket" R7 --depends-on 'X[Y'
refuse "close bracket" R8 --depends-on 'X]Y'
refuse "self bare" Self_T --depends-on Self_T
refuse "self wiki-link" Self_U --depends-on "[[Self_U]]"
refuse "valid then invalid" R9 --depends-on Good --depends-on "a/b"
refuse "whitespace only" R10 --depends-on "   "

# without the flag: byte-identical to the pre-change script on the same template
rc=0; CT --title Plain --project P --priority medium --source-persona Executioner --epic none >/dev/null || rc=$?
eq "no flag: exit 0" "$rc" 0
rc=0; CTR --title Plain --project P --priority medium --source-persona Executioner --epic none >/dev/null || rc=$?
eq "pre-change create_task exit 0 (control)" "$rc" 0
grep -v '^created:' "$SB/02_Tasks/P/Plain.md" > "$TMP/new.txt"; grep -v '^created:' "$SB2/02_Tasks/P/Plain.md" > "$TMP/old.txt"
if cmp -s "$TMP/new.txt" "$TMP/old.txt" && [ -s "$TMP/new.txt" ]; then ok "no flag: byte-identical to pre-change output"; else bad "no flag: output differs from pre-change"; diff "$TMP/old.txt" "$TMP/new.txt" | head -5; fi
eq "no flag: no depends_on text anywhere" "$(grep -c 'depends_on' "$SB/02_Tasks/P/Plain.md")" 0

# with --objective and a flag together, the objective still lands
rc=0; CT --title ObjT --project P --priority low --source-persona Executioner --epic none --objective "Do the thing" --depends-on Dep_A >/dev/null || rc=$?
eq "flag with --objective exit 0" "$rc" 0
has "objective written alongside depends_on" "$(cat "$SB/02_Tasks/P/ObjT.md")" "Do the thing"

# RED: the pre-change script does not know the flag
rc=0; CTR --title RedT --project P --priority low --source-persona Executioner --epic none --depends-on X >/dev/null || rc=$?
eq "RED: pre-change create_task rejects --depends-on (exit 3)" "$rc" 3

# template documents the field (structural, no section counts)
T="$VAULT/00_Templates/Task_Template.md"
tfm="$(awk 'NR==1 && /^---$/{next} /^---$/{exit} {print}' "$T")"
eq "template: exactly one depends_on line in frontmatter" "$(printf '%s\n' "$tfm" | grep -c '^depends_on:')" 1
has "template: the line documents --depends-on" "$(printf '%s\n' "$tfm" | grep '^depends_on:')" "--depends-on"
eq "template: type is still directly followed by epic" "$(printf '%s\n' "$tfm" | grep -A1 '^type:' | tail -1)" "epic: {{epic}}"
eq "template: depends_on directly after epic" "$(printf '%s\n' "$tfm" | grep -A1 '^epic:' | tail -1 | cut -c1-11)" "depends_on:"
hasnt "template: comment has no ] after the empty list" "$(printf '%s\n' "$tfm" | grep '^depends_on:' | sed 's/^depends_on: \[\]//')" "]"
git -C "$VAULT" show "$RED_REF:00_Templates/Task_Template.md" | awk 'NR==1{next}/^---$/{exit}{print}' | cut -d: -f1 | grep -v '^[ #]' > "$TMP/k_old"
printf '%s\n' "$tfm" | grep -v '^depends_on:' | cut -d: -f1 | grep -v '^[ #]' > "$TMP/k_new"
if cmp -s "$TMP/k_old" "$TMP/k_new"; then ok "template: other frontmatter keys and order unchanged vs pre-change"; else bad "template: frontmatter keys changed"; fi
# template without the line and a flag: E1
mkdir -p "$TMP/nt"; mkvault "$TMP/nt"; grep -v '^depends_on:' "$VAULT/00_Templates/Task_Template.md" > "$TMP/nt/00_Templates/Task_Template.md"
rc=0; (cd "$TMP/nt" && .scripts/create_task.sh --title X1 --project P --priority low --source-persona Executioner --epic none --depends-on A >/dev/null 2>"$TMP/err") || rc=$?
eq "template lacking depends_on line plus flag: exit 1" "$rc" 1
has "template lacking line: E1 message" "$(cat "$TMP/err")" "E1"
[ ! -e "$TMP/nt/02_Tasks/P/X1.md" ] && ok "template lacking line: no file written" || bad "file written despite E1"
finish
