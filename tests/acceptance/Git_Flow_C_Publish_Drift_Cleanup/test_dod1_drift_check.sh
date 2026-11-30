#!/usr/bin/env bash
# DoD 1: drift check changes no file and is silent without a conflict; a conflict queues one entry per base tip.
. "$(dirname "$0")/_lib.sh"

# no staging: base is main
new_repo d1 no; g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x
mk_task T_e1 "$EPIC_S" in_progress 1
g switch -q main; commit_local z.txt base-z "base moves elsewhere"; g switch -q epic/sandbox
B1="$(snap)"; F1="$(gitfiles)"; N1="$(find "$R/.git/objects" -type f | wc -l)"
dc T_e1 --run-id r1
eq "no conflict: exit 0" "$RC" 0
eq "no conflict: stdout empty" "$OUT" ""
eq "no conflict: stderr empty" "$ERR" ""
eq "no conflict: snap unchanged" "$(snap)" "$B1"
eq "no conflict: .git files unchanged" "$(gitfiles)" "$F1"
eq "no conflict: object count unchanged" "$(find "$R/.git/objects" -type f | wc -l)" "$N1"
eq "no conflict: queue file absent" "$([ -e "$Q" ] && echo yes || echo no)" no
CALLS="$(cat "$GITLOG")"
for w in status merge switch update-ref push fetch checkout reset; do
  if printf '%s\n' "$CALLS" | grep -Eq "^(-C [^ ]+ )?$w( |$)"; then fail "drift check ran git $w"; else pass "no git $w"; fi
done

# real conflict: same line on both sides
g switch -q main; commit_local x.txt base-x "base edits x"; g switch -q epic/sandbox
BT="$(rp main)"; B2="$(snap)"; F2="$(gitfiles)"
dc T_e1 --run-id r1
eq "conflict: exit 0" "$RC" 0
has "conflict: DRIFT line" "$OUT" "DRIFT: epic/sandbox conflicts with main"
eq "conflict: one stdout line" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 1
eq "conflict: one open entry" "$(entries '^- \[ \].*drift_conflict')" 1
has "conflict: entry carries epic" "$(cat "$Q")" "[[Epic - Sandbox]]"
has "conflict: entry carries full base tip" "$(cat "$Q")" "base-tip: $BT"
eq "conflict: snap unchanged" "$(snap)" "$B2"
eq "conflict: .git files unchanged" "$(gitfiles)" "$F2"

dc T_e1 --run-id r1; eq "same run id: silent" "$OUT" ""; eq "same run id: still one entry" "$(entries drift_conflict)" 1
dc T_e1 --run-id r2; eq "other run id: silent" "$OUT" ""; eq "other run id: still one entry" "$(entries drift_conflict)" 1
sed -i.bak 's/^- \[ \]/- [x]/' "$Q"; rm -f "$Q.bak"
dc T_e1 --run-id r3; eq "resolved entry: silent" "$OUT" ""; eq "resolved entry: no new entry" "$(entries drift_conflict)" 1

# base advances, still conflicts: a second entry
g switch -q main; commit_local x.txt base-x2 "base edits x again"; g switch -q epic/sandbox
dc T_e1 --run-id r4
has "new tip: DRIFT line" "$OUT" "DRIFT:"
eq "new tip: second entry" "$(entries drift_conflict)" 2
has "new tip: carries the new tip" "$(cat "$Q")" "base-tip: $(rp main)"

# not applicable cases
mk_task T_none none in_progress 1; : > "$Q.n"
cp "$Q" "$Q.before"; dc T_none; eq "epic none: silent" "$OUT" ""; eq "epic none: exit 0" "$RC" 0
eq "epic none: queue unchanged" "$(cmp -s "$Q" "$Q.before" && echo same)" same
mk_task T_ghost '[[Epic - Ghost]]' in_progress 1
dc T_ghost; eq "absent epic branch: silent" "$OUT" ""; eq "absent epic branch: exit 0" "$RC" 0
eq "absent epic branch: queue unchanged" "$(cmp -s "$Q" "$Q.before" && echo same)" same
printf -- '---\nproject: [[Proj]]\nepic: a/b\nstatus: in_progress\n---\n# Task: T_bad\n' > "$V/02_Tasks/Proj/T_bad.md"
dc T_bad; eq "invalid epic: exit 0" "$RC" 0; has "invalid epic: WARN" "$ERR" "WARN: drift check skipped"
eq "invalid epic: no entry" "$(cmp -s "$Q" "$Q.before" && echo same)" same

# queue write failure
mkdir -p "$TMP/ro"; chmod 555 "$TMP/ro"
run_in "$R" drift_check.sh --task-path "$V/02_Tasks/Proj/T_e1.md" --queue-file "$TMP/ro/sub/q.md" --run-id r9
if [ "$(id -u)" != 0 ]; then
  eq "queue failure: exit 0" "$RC" 0; has "queue failure: WARN" "$ERR" "WARN:"
fi
finish
