#!/usr/bin/env bash
# DoD 5: epic branch cleanup and the clean-tree switch check (rule 9).
. "$(dirname "$0")/_lib.sh"

# --- cleanup guard, staging project
setup_epic_staging c1
g push -q origin epic/sandbox
SN="$(snap)"; OS="$(ostate)"
pc; eq "unpublished cleanup: exit 3" "$RC" 3; has "unpublished cleanup: not published" "$ERR" "not published"
eq "unpublished cleanup: snap unchanged" "$(snap)" "$SN"; eq "unpublished cleanup: origin unchanged" "$(ostate)" "$OS"
eq "unpublished cleanup: no push/branch -D" "$(grep -cE '^(push|branch)' "$GITLOG" || true)" 0
g update-ref refs/published/epic/sandbox "$(rp epic/sandbox)"; SN="$(snap)"
pc; eq "HEAD on epic: exit 3" "$RC" 3; has "HEAD on epic: names switch" "$ERR" "git switch staging"
eq "HEAD on epic: snap unchanged" "$(snap)" "$SN"
g switch -q staging
pc; eq "after switch: exit 0" "$RC" 0; has "after switch: cleaned" "$OUT" "PUBLISH_STATE=cleaned"
eq "local branch gone" "$(exists epic/sandbox && echo y || echo n)" n; eq "remote branch gone" "$(oref epic/sandbox)" none
eq "marker stays" "$(g rev-parse -q --verify refs/published/epic/sandbox >/dev/null && echo y)" y
pc; has "re-run: already-cleaned" "$OUT" "already-cleaned"

# --- staging project: branch deleted at publication, remote backup removed
setup_epic_staging c2; g push -q origin epic/sandbox
pe; eq "publish with backup: exit 0" "$RC" 0
eq "publish deletes local epic" "$(exists epic/sandbox && echo y || echo n)" n
eq "publish deletes remote epic" "$(oref epic/sandbox)" none
has "delete is a plain --delete" "$(cat "$GITLOG")" "push origin --delete refs/heads/epic/sandbox"

# --- no staging cleanup timing
setup_epic_nostaging n1
pc; eq "no staging, unpublished: exit 3" "$RC" 3; has "no staging, unpublished: msg" "$ERR" "not published"
pe; eq "no staging publish: exit 0" "$RC" 0; MK="$(rp refs/published/epic/sandbox)"
g switch -q main; SN="$(snap)"; OS="$(ostate)"
pc; eq "PR not merged: exit 3" "$RC" 3; eq "PR not merged: nothing changed" "$(snap)" "$SN"; eq "PR not merged: origin unchanged" "$(ostate)" "$OS"
g switch -q epic/sandbox; printf '%s\n' "$MK" > "$GHSTATE/merged_epic_sandbox"
pc; eq "HEAD on epic: exit 3" "$RC" 3; has "HEAD on epic: names switch main" "$ERR" "git switch main"
g switch -q main; pc
eq "after merge+switch: exit 0" "$RC" 0; has "cleaned" "$OUT" "PUBLISH_STATE=cleaned"
eq "local gone" "$(exists epic/sandbox && echo y || echo n)" n; eq "remote gone" "$(oref epic/sandbox)" none
pc; has "already-cleaned" "$OUT" "already-cleaned"
hasnt "no PR merge" "$(cat "$GHLOG")" "pr merge"

# --- published epic whose branch was recreated with a new commit
setup_epic_staging p1; pe >/dev/null
g switch -q -c epic/sandbox; land epic/sandbox T_late x.txt late; mk_task T_late "$EPIC_S" done 4
SN="$(snap)"; OS="$(ostate)"; pe
eq "reopened epic: exit 3" "$RC" 3; has "reopened: names rule" "$ERR" "never reopened"
eq "reopened: snap unchanged" "$(snap)" "$SN"; eq "reopened: origin unchanged" "$(ostate)" "$OS"

# --- switch check
new_repo w1 yes; g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt e
mk_task T_e1 "$EPIC_S" in_progress 1; mk_task T_o "$EPIC_O" in_progress 1; mk_task T_n none in_progress 1
printf 'dirty\n' >> "$R/a.txt"
sw T_e1; eq "same epic dirty: exit 0" "$RC" 0; has "same epic dirty: none" "$OUT" "SWITCH=none"
g checkout -q -- a.txt
sw T_o; eq "other epic clean: exit 0" "$RC" 0; has "other epic: needed" "$OUT" "SWITCH=needed"; has "other epic: target" "$OUT" "SWITCH_TARGET="
sw T_n; has "epic none clean: needed" "$OUT" "SWITCH=needed"
printf 'staged\n' >> "$R/a.txt"; g add a.txt; sw T_o; eq "staged: exit 3" "$RC" 3; has "staged: names path" "$ERR" "a.txt"; g reset -q --hard
printf 'edit\n' >> "$R/b.txt"; sw T_o; eq "unstaged: exit 3" "$RC" 3; has "unstaged: names path" "$ERR" "b.txt"; g checkout -q -- b.txt
printf 'u\n' > "$R/untracked.txt"; sw T_o; eq "untracked: exit 3" "$RC" 3; has "untracked: names path" "$ERR" "untracked.txt"
rm "$R/untracked.txt"
printf 'ign.txt\n' > "$R/.gitignore"; g add .gitignore; g commit -q -m ign; printf 'i\n' > "$R/ign.txt"
sw T_o; eq "ignored file passes: exit 0" "$RC" 0; has "ignored: needed" "$OUT" "SWITCH=needed"
SN="$(snap)"; sw T_o; eq "check never switches" "$(snap)" "$SN"
g update-ref refs/published/epic/sandbox "$(rp epic/sandbox)"
sw T_e1; eq "published epic task: exit 3" "$RC" 3; has "published: never reopened" "$ERR" "never reopened"
finish
