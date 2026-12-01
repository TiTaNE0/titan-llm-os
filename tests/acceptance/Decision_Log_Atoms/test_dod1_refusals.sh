#!/usr/bin/env bash
# DoD 1: a missing field is refused with exit 3; plus every other refusal path and that none writes anything.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
V="$TMP/v"; mkvault "$V"; D="$V/04_Logs/Decisions"
F=(project task kind tier topic decision basis scope source-persona)
VAL=(Proj Tsk decision pm topic dec bas project Executioner)
for i in 0 1 2 3 4 5 6 7 8; do
  args=(); for j in 0 1 2 3 4 5 6 7 8; do [ "$j" -ne "$i" ] && args+=("--${F[$j]}" "${VAL[$j]}"); done
  ld "$V" "${args[@]}" >/dev/null 2>&1; eq "omitted --${F[$i]} exit 3" "$?" 3
  args=(); for j in 0 1 2 3 4 5 6 7 8; do if [ "$j" -eq "$i" ]; then args+=("--${F[$j]}" ""); else args+=("--${F[$j]}" "${VAL[$j]}"); fi; done
  ld "$V" "${args[@]}" >/dev/null 2>&1; eq "empty --${F[$i]} exit 3" "$?" 3
done
# trailing flag with no value
ld "$V" --project Proj --task T --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona >/dev/null 2>&1
eq "flag without value exit 3" "$?" 3
ERR="$(ld "$V" --project Proj --task Tsk --kind decision --tier pm --decision d --basis b --scope project --source-persona Executioner 2>&1 >/dev/null)"
has "stderr names the missing flag with E3" "$ERR" "E3: missing required arg --topic"
eq "no Decisions dir created by any refusal so far" "$(snap "$D")" ""
[ ! -e "$D" ] && ok "Decisions dir absent after refusals" || bad "Decisions dir created by a refusal"

b=(--project Proj --task Tsk --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona Executioner)
refuse() { # name rc args...
  local n="$1" want="$2"; shift 2; ld "$V" "$@" >/dev/null 2>&1; local rc=$?
  eq "$n exit" "$rc" "$want"; [ ! -e "$D" ] && ok "$n wrote nothing" || bad "$n created $D"
}
refuse "invalid kind" 3 --project Proj --task Tsk --kind nope --tier pm --topic t --decision d --basis b --scope project --source-persona Executioner
refuse "invalid tier" 3 --project Proj --task Tsk --kind decision --tier nope --topic t --decision d --basis b --scope project --source-persona Executioner
refuse "invalid scope" 3 --project Proj --task Tsk --kind decision --tier pm --topic t --decision d --basis b --scope nope --source-persona Executioner
refuse "kind is case-sensitive" 3 --project Proj --task Tsk --kind Decision --tier pm --topic t --decision d --basis b --scope project --source-persona Executioner
refuse "LF in decision" 3 --project Proj --task Tsk --kind decision --tier pm --topic t --decision $'a\nb' --basis b --scope project --source-persona Executioner
refuse "CR in topic" 3 --project Proj --task Tsk --kind decision --tier pm --topic $'a\rb' --decision d --basis b --scope project --source-persona Executioner
refuse "LF in task" 3 --project Proj --task $'a\nb' --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona Executioner
for P in ../x a/b _global .hidden 'sp ace' 'a|b' '..' 'a;b'; do
  refuse "project '$P'" 3 --project "$P" --task Tsk --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona Executioner
done
refuse "project '_global' even with scope global" 3 --project _global --task Tsk --kind decision --tier pm --topic t --decision d --basis b --scope global --source-persona Executioner
refuse "unknown flag" 3 "${b[@]}" --bogus x
refuse "unexpected positional" 3 "${b[@]}" stray
refuse "source-persona Architect" 4 --project Proj --task Tsk --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona Architect
refuse "source-persona lowercase" 4 --project Proj --task Tsk --kind decision --tier pm --topic t --decision d --basis b --scope project --source-persona executioner
printf '%s\n' "$ARCH_JSON" > "$V/.session_state.json"
refuse "live persona Architect" 4 "${b[@]}"
rm -f "$V/.session_state.json"
refuse "no session file at all" 4 "${b[@]}"
printf '%s\n' "$EXEC_JSON" > "$V/.session_state.json"
# E1: Decisions path is a regular file so mkdir -p cannot create the directory
mkdir -p "$V/04_Logs"; : > "$V/04_Logs/Decisions"
ld "$V" "${b[@]}" >/dev/null 2>&1; eq "uncreatable Decisions dir exit 1" "$?" 1
rm -f "$V/04_Logs/Decisions"
# E1: unwritable dir
mkdir -p "$D"; chmod a-w "$D"
ld "$V" "${b[@]}" >/dev/null 2>&1; eq "unwritable Decisions dir exit 1" "$?" 1
chmod u+w "$D"; eq "unwritable-dir case wrote no files" "$(find "$D" -type f | wc -l | tr -d ' ')" 0
# recovery: a valid call after all the refusals still succeeds
ld "$V" "${b[@]}" >/dev/null 2>&1; eq "valid call after refusals exit 0" "$?" 0
eq "exactly one entry after the whole refusal gauntlet" "$(ents "$D/Proj.md")" 1
finish
