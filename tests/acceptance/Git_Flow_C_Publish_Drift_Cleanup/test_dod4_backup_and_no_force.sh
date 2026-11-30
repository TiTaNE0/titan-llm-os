#!/usr/bin/env bash
# DoD 4: backup push is off unless project flag and no-deploy statement are both committed on the base; no force push anywhere.
. "$(dirname "$0")/_lib.sh"

commit_conf() { g switch -q "$1"; printf '%s\n' "$2" > "$R/.vault_project.conf"; g add .vault_project.conf; g commit -q -m "conf"; g switch -q epic/sandbox; }
fresh() { new_repo "$1" no; g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt ex1; mk_task T_e1 "$EPIC_S" in_progress 1; OS="$(ostate)"; }
assert_off() {
  pb T_e1; eq "$1: exit 0" "$RC" 0; has "$1: backup-off" "$OUT" "PUBLISH_STATE=backup-off"
  eq "$1: no push call" "$(grep -c '^push' "$GITLOG" || true)" 0; eq "$1: origin unchanged" "$(ostate)" "$OS"
}
fresh b1; assert_off "no conf file"
commit_conf main "backup_push: on"; assert_off "only backup_push"
fresh b2; commit_conf main "branch_push_starts_build: no"; assert_off "only no-build statement"
fresh b3; commit_conf main $'backup_push: On\nbranch_push_starts_build: no'; assert_off "value On"
fresh b4; commit_conf main $'backup_push: on\nbranch_push_starts_build: yes'; assert_off "build statement yes"
fresh b5; printf 'backup_push: on\nbranch_push_starts_build: no\n' > "$R/.vault_project.conf"; assert_off "working tree only"
fresh b5b; commit_conf epic/sandbox $'backup_push: on\nbranch_push_starts_build: no'; assert_off "committed on the epic branch only"

fresh b6; commit_conf main $'# note\nbackup_push: on\nbranch_push_starts_build: no'
OM6="$(oref main)"; pb T_e1; eq "both keys: exit 0" "$RC" 0; has "both keys: backed-up" "$OUT" "PUBLISH_STATE=backed-up"
eq "both keys: origin epic equals local" "$(oref epic/sandbox)" "$(rp epic/sandbox)"
eq "both keys: push refspec exact" "$(grep '^push' "$GITLOG")" "push origin refs/heads/epic/sandbox:refs/heads/epic/sandbox"
eq "both keys: origin main not pushed" "$(oref main)" "$OM6"

# diverged origin
g clone -q "$O" "$TMP/b6clone"; "$RG" -C "$TMP/b6clone" config user.name T; "$RG" -C "$TMP/b6clone" config user.email t@e.com
"$RG" -C "$TMP/b6clone" switch -q epic/sandbox; printf 'other\n' > "$TMP/b6clone/o.txt"; "$RG" -C "$TMP/b6clone" add -A; "$RG" -C "$TMP/b6clone" commit -q -m other; "$RG" -C "$TMP/b6clone" push -q origin epic/sandbox
commit_local y.txt more "more local work"; OS="$(ostate)"
pb T_e1; eq "diverged: exit 8" "$RC" 8; eq "diverged: one publish_gate" "$(entries '^- \[ \].*publish_gate')" 1
has "diverged: for the epic" "$(cat "$Q")" "[[Epic - Sandbox]]"; eq "diverged: origin unchanged" "$(ostate)" "$OS"
case "$(cat "$GITLOG")" in *--force*|*" -f"*|*" +refs"*) fail "diverged: force used";; *) pass "diverged: no force";; esac

# epic none and staging never pushed
new_repo b7 yes; g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt e; mk_task T_e1 "$EPIC_S" in_progress 1; mk_task T_n none in_progress 1
commit_conf staging $'backup_push: on\nbranch_push_starts_build: no'; commit_local z.txt sz "staging ahead"; OSTG="$(oref staging)"
pb T_n; has "epic none: not-epic" "$OUT" "PUBLISH_STATE=not-epic"
pb T_e1; has "staging project backup: backed-up" "$OUT" "PUBLISH_STATE=backed-up"
eq "staging never pushed in backup mode" "$(oref staging)" "$OSTG"

# static: no force anywhere in scripts, only publish.sh pushes
cd "$VAULT"
bad="$(grep -nE -- '--force|--force-with-lease|pr merge' .scripts/*.sh | grep -v '^\S*:[0-9]*:\s*#' || true)"
eq "no --force / pr merge in any vault script (non-comment)" "$bad" ""
eq "only publish.sh contains git push" "$(grep -l 'git push' .scripts/*.sh | tr '\n' ' ')" ".scripts/publish.sh "
eq "publish.sh push lines carry no -f or +" "$(grep -n 'git push' .scripts/publish.sh | grep -E ' -f( |$)| \+' | grep -v '^[0-9]*:\s*#' || true)" ""
hits() { grep -v '^[[:space:]]*#' "$1" | sed -e 's/rebase-merge//g' -e 's/rebase-apply//g' -e 's/git fetch origin staging//g' -e 's/git fetch origin \$br//g' | grep -nE 'rebase|reset|stash|fetch|--no-verify' || true; }
for f in publish drift_check epic_switch_check lib_git_flow_publish; do
  eq "$f: no reset/stash/fetch/--no-verify/rebase outside the exact remedy strings" "$(hits ".scripts/$f.sh")" ""
done
cp .scripts/publish.sh "$TMP/probe.sh"; printf '  die 3 E3 "remedy: git fetch origin staging; git fetch origin"\n' >> "$TMP/probe.sh"
eq "a remedy line with extra fetch text is caught" "$(hits "$TMP/probe.sh" | wc -l | tr -d ' ')" 1
eq "publish.sh does not overwrite positional parameters" "$(grep -nE '(^|[^A-Za-z_-])set --' .scripts/publish.sh || true)" ""
finish
