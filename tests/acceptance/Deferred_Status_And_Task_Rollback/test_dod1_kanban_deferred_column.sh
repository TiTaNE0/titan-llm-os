#!/usr/bin/env bash
# DoD 1 (board): update_kanban.sh can move a task into a Deferred column on a board that has none.
. "$(dirname "$0")/_lib.sh"
KV="$TMP/v"; mkvault "$KV"
OLD="$KV/.scripts/old_update_kanban.sh"; red_script update_kanban "$OLD" || finish
B="$TMP/B.md"
board() { # [settings: 1|0] [archive marker: 1|0]
  { printf -- '---\n\nkanban-plugin: basic\n\n---\n\n## Todo\n\n- [ ] [[A]]\n\n## In Progress\n\n- [ ] [[T1]] (note: keep this text)\n- [ ] [[T2]]\n\n## Done\n\n- [x] [[Z]]\n\n'
    [ "${2:-0}" = 1 ] && printf '***\n\n## Archive\n\n- [x] [[Old]]\n\n'
    [ "${1:-1}" = 1 ] && printf '%%%% kanban:settings\n```\n{"kanban-plugin":"basic"}\n```\n%%%%\n'
    true; } > "$B"
}
km() { (cd "$KV" && "$KV/.scripts/${2:-update_kanban.sh}" --board "$B" --task-link "[[T1]]" --from "In Progress" --to "$1" --source-persona Executioner "${@:3}" >/dev/null 2>"$TMP/err"); }
nb() { grep -v '^$' "$1"; }   # non-blank lines, order preserved

# Fixture 1: settings block present
board 1 0; cp "$B" "$TMP/orig"
rc=0; km Deferred || rc=$?
eq "move to a missing Deferred column exits 0" "$rc" 0
eq "exactly one '## Deferred' line" "$(grep -cx '## Deferred' "$B")" 1
dl="$(grep -nx '## Deferred' "$B" | cut -d: -f1)"
eq "original task line text is the first line under Deferred" "$(sed -n "$((dl+1)),\$p" "$B" | grep -v '^$' | head -1)" "- [ ] [[T1]] (note: keep this text)"
[ "$dl" -gt "$(grep -nx '## Done' "$B" | cut -d: -f1)" ] && ok "Deferred after the Done section" || bad "Deferred not after Done"
[ "$dl" -lt "$(grep -n '^%% kanban:settings' "$B" | cut -d: -f1)" ] && ok "Deferred before the settings line" || bad "Deferred not before settings"
eq "link no longer under In Progress" "$(awk '/^## /{s=($0=="## In Progress");next} s&&/\[\[T1\]\]/' "$B" | wc -l | tr -d ' ')" 0
eq "task appears exactly once on the board" "$(grep -c '\[\[T1\]\]' "$B")" 1
exp="$(nb "$TMP/orig" | grep -vF '[[T1]]' | awk '/^%% kanban:settings/{print "## Deferred"; print "- [ ] [[T1]] (note: keep this text)"} {print}')"
eq "all other lines keep their order" "$(nb "$B")" "$exp"
cp "$B" "$TMP/after1"
rc=0; km Deferred || rc=$?
eq "re-run exits 0" "$rc" 0
cmp -s "$B" "$TMP/after1" && ok "re-run is a byte-identical no-op" || bad "re-run changed the board"
ls "$TMP"/B.md.* >/dev/null 2>&1 && bad "temp file left behind" || ok "no mktemp leftovers"

# Move back out of the new column (deferred -> todo on the board)
rc=0; (cd "$KV" && "$KV/.scripts/update_kanban.sh" --board "$B" --task-link "[[T1]]" --from Deferred --to Todo --source-persona Executioner >/dev/null 2>&1) || rc=$?
eq "Deferred -> Todo move exits 0" "$rc" 0
eq "task is now first under Todo" "$(awk '/^## Todo$/{f=1;next} f&&NF{print;exit}' "$B")" "- [ ] [[T1]] (note: keep this text)"

# RED control: pre-change script loses the task on fixture 1
board 1 0; rc=0; km Deferred old_update_kanban.sh || rc=$?
eq "RED: pre-change script exits 0 (silently)" "$rc" 0
eq "RED: pre-change script drops the task from the board" "$(grep -c '\[\[T1\]\]' "$B")" 0

# Variant: no settings block -> appended at EOF
board 0 0; rc=0; km Deferred || rc=$?
eq "no-settings board: exits 0" "$rc" 0
eq "no-settings board: Deferred is the last header" "$(grep '^## ' "$B" | tail -1)" "## Deferred"
eq "no-settings board: task line is last non-blank line" "$(grep -v '^$' "$B" | tail -1)" "- [ ] [[T1]] (note: keep this text)"
# Variant: *** archive marker -> before it
board 1 1; rc=0; km Deferred || rc=$?
eq "archive board: exits 0" "$rc" 0
[ "$(grep -nx '## Deferred' "$B" | cut -d: -f1)" -lt "$(grep -nx '\*\*\*' "$B" | cut -d: -f1)" ] && ok "archive board: Deferred before the *** marker" || bad "Deferred not before ***"
[ "$(grep -nx '## Deferred' "$B" | cut -d: -f1)" -gt "$(grep -nx '## Done' "$B" | cut -d: -f1)" ] && ok "archive board: Deferred after Done" || bad "Deferred before Done"
eq "archive board: Archive column intact" "$(grep -A2 -x '## Archive' "$B" | grep -c '\[\[Old\]\]')" 1
# Variant: --from none
board 1 0; rc=0; (cd "$KV" && "$KV/.scripts/update_kanban.sh" --board "$B" --task-link "[[N]]" --from none --to Deferred --source-persona Executioner >/dev/null 2>&1) || rc=$?
eq "--from none to a missing column exits 0" "$rc" 0
eq "--from none: column created with the checkbox line" "$(awk '/^## Deferred$/{f=1;next} f&&NF{print;exit}' "$B")" "- [ ] [[N]]"
eq "--from none: other cards untouched" "$(grep -c '\[\[T1\]\]\|\[\[T2\]\]\|\[\[A\]\]\|\[\[Z\]\]' "$B")" 4
# Existing column behaviour unchanged: move to Done inserts at top of Done, no new header
board 1 0; cp "$B" "$TMP/orig"; rc=0; km Done || rc=$?
eq "move to existing Done exits 0" "$rc" 0
eq "no new header created" "$(grep -c '^## ' "$B")" "$(grep -c '^## ' "$TMP/orig")"
eq "task is first line under Done" "$(awk '/^## Done$/{f=1;next} f&&NF{print;exit}' "$B")" "- [ ] [[T1]] (note: keep this text)"
board 1 0; cp "$B" "$TMP/n1"; km Done old_update_kanban.sh; cp "$B" "$TMP/oldres"; board 1 0; km Done
cmp -s "$B" "$TMP/oldres" && ok "existing-column result byte-identical to pre-change script" || bad "existing-column result differs from pre-change script"
# Error paths unchanged
rc=0; (cd "$KV" && "$KV/.scripts/update_kanban.sh" --board "$B" --task-link "[[Nope]]" --from "In Progress" --to Deferred --source-persona Executioner >/dev/null 2>&1) || rc=$?
eq "task missing from source still exits 3" "$rc" 3
finish
