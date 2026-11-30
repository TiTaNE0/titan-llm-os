#!/usr/bin/env bash
# DoD 3: a red test gets one repair round; a merge conflict one attempt, then gateway and validator, then the attention queue.
. "$(dirname "$0")/_lib.sh"

# --- red gateway, staging project
setup_epic_staging r1
touch "$GWFLAG/red_2"; S0="$(rp staging)"; OS="$(ostate)"
pe --run-id r1
eq "red: exit 5" "$RC" 5
has "red: output evidence" "$OUT" "gateway 2 is red"
has "red: marker line" "$OUT" "--- GATEWAY OUTPUT T_e2 ---"
eq "red: staging unchanged" "$(rp staging)" "$S0"; eq "red: origin untouched" "$(ostate)" "$OS"
has "red: repair marker keyed by epic and staging tip" "$(cat "$V/04_Logs/Orchestrator/.publish_repair")" "epic/sandbox@$S0"
# repair lands as a task of the epic
rm -f "$GWFLAG/red_2"; g switch -q epic/sandbox; land epic/sandbox T_fix x.txt fixed; mk_task T_fix "$EPIC_S" done 4
pe --run-id r1
eq "after repair: exit 0" "$RC" 0; has "after repair: published" "$OUT" "PUBLISH_STATE=published"
has "after repair: fix task gated" "$OUT" "GATEWAY: T_fix exit 0"

# red twice: escalate
setup_epic_staging r2
touch "$GWFLAG/red_1"; S0="$(rp staging)"; OS="$(ostate)"
pe --run-id r1; eq "red first: exit 5" "$RC" 5
pe --run-id r1
eq "red second: exit 8" "$RC" 8
eq "red second: one publish_gate entry" "$(entries '^- \[ \].*publish_gate')" 1
has "red second: entry names the epic" "$(cat "$Q")" "[[Epic - Sandbox]]"
eq "red second: staging unchanged" "$(rp staging)" "$S0"; eq "red second: origin untouched" "$(ostate)" "$OS"
eq "red second: nothing pushed" "$(grep -c '^push' "$GITLOG" || true)" 0

# red twice in tail mode
new_repo r3 yes
commit_local x.txt tx "t1"; g commit -q --amend -m "task T_t1" -m "Task-Branch: task/T_t1"; mk_task T_t1 none done 1
touch "$GWFLAG/red_1"; OS="$(ostate)"
pt; eq "tail red first: exit 5" "$RC" 5
has "tail red: key is staging@origin tip" "$(cat "$V/04_Logs/Orchestrator/.publish_repair")" "staging@$(oref staging)"
pt; eq "tail red second: exit 8" "$RC" 8
eq "tail red second: publish_gate for the project" "$(entries '\[\[Proj\]\].*publish_gate')" 1
eq "tail red: origin untouched" "$(ostate)" "$OS"

# --- merge conflict
setup_epic_staging c1
land staging T_s2 x.txt stg-x; mk_task T_s2 none done 3 archive; g switch -q epic/sandbox
SN="$(snap)"; N0="$(find "$R/.git/objects" -type f | wc -l)"; OS="$(ostate)"
pe --run-id r1
eq "conflict: exit 6" "$RC" 6; has "conflict: remedy names the merge" "$ERR" "git merge --no-ff staging"
eq "conflict: snap unchanged" "$(snap)" "$SN"
eq "conflict: no MERGE_HEAD" "$(g rev-parse -q --verify MERGE_HEAD >/dev/null && echo y || echo n)" n
eq "conflict: object count unchanged" "$(find "$R/.git/objects" -type f | wc -l)" "$N0"
eq "conflict: origin untouched" "$(ostate)" "$OS"
# the attempt
g merge --no-ff -q staging >/dev/null 2>&1; printf 'resolved\n' > "$R/x.txt"; g add x.txt; g commit -q --no-edit
TIP="$(rp epic/sandbox)"
pe --run-id r1
eq "after attempt: exit 7" "$RC" 7
has "after attempt: gateway ran before the validator demand" "$OUT" "GATEWAY: T_e1 exit 0"
has "after attempt: names the epic tip" "$ERR" "$(printf '%s' "$TIP" | cut -c1-7)"
eq "after attempt: not published" "$(g rev-parse -q --verify refs/published/epic/sandbox >/dev/null && echo y || echo n)" n
pe --run-id r1 --validated "$(rp main)"; eq "wrong validated sha: exit 7" "$RC" 7
pe --run-id r1 --validated "$TIP"
eq "validated tip: exit 0" "$RC" 0; has "validated tip: published" "$OUT" "PUBLISH_STATE=published"

# conflict re-run without resolving: escalate
setup_epic_staging c2
land staging T_s2 x.txt stg-x; mk_task T_s2 none done 3 archive; g switch -q epic/sandbox
pe --run-id r1; eq "conflict first: exit 6" "$RC" 6
SN="$(snap)"; pe --run-id r1
eq "conflict unresolved re-run: exit 8" "$RC" 8
eq "conflict unresolved: one publish_gate entry" "$(entries '^- \[ \].*publish_gate')" 1
eq "conflict unresolved: snap unchanged" "$(snap)" "$SN"
# --- the validator gate covers every merge: hand-resolved back-merge, base advances, clean second back-merge
setup_epic_staging v1
land staging T_s2 x.txt stg-x; mk_task T_s2 none done 3 archive; g switch -q epic/sandbox
pe --run-id r1; eq "every merge: conflict first" "$RC" 6
g merge --no-ff -q staging >/dev/null 2>&1; printf 'resolved\n' > "$R/x.txt"; g add x.txt; g commit -q --no-edit
HAND="$(rp epic/sandbox)"
pe --run-id r1; eq "every merge: hand-resolved merge needs the validator" "$RC" 7
land staging T_s3 z.txt stg-z; mk_task T_s3 none done 3 archive; g switch -q epic/sandbox
pe --run-id r1
eq "every merge: clean second back-merge still needs the validator" "$RC" 7
has "every merge: names the hand-resolved merge" "$ERR" "$(printf '%s' "$HAND" | cut -c1-7)"
pe --run-id r1 --validated "$HAND"; eq "every merge: old tip as validated" "$RC" 7
pe --run-id r1 --validated "$(rp epic/sandbox)"; eq "every merge: new tip validated" "$RC" 0

# --- rejected push, then the documented sync merge (tail mode)
new_repo y1 yes
commit_local x.txt yx1 "y1"; g commit -q --amend -m "task T_y1" -m "Task-Branch: task/T_y1"
mk_task T_y1 none done 1
CL="$TMP/y1clone"; "$RG" clone -q "$O" "$CL" 2>/dev/null; "$RG" -C "$CL" config user.name T; "$RG" -C "$CL" config user.email t@e.com
"$RG" -C "$CL" switch -q staging; printf 'f\n' > "$CL/f.txt"; "$RG" -C "$CL" add -A; "$RG" -C "$CL" commit -q -m foreign; "$RG" -C "$CL" push -q origin staging
OS="$(ostate)"; pt --run-id r1
eq "sync merge tail: rejected push exits 8" "$RC" 8; has "sync merge tail: remedy names the fetch" "$ERR" "git fetch origin staging"
eq "sync merge tail: origin untouched" "$(ostate)" "$OS"
g fetch -q origin staging; g merge --no-ff -q -m sync origin/staging
pt --run-id r1
eq "sync merge tail: identical re-run exits 0" "$RC" 0; has "sync merge tail: published" "$OUT" "PUBLISH_STATE=published"
eq "sync merge tail: only the task commit gated" "$(printf '%s\n' "$OUT" | grep -c '^GATEWAY: ')" 1
eq "sync merge tail: origin staging equals local" "$(oref staging)" "$(rp staging)"

# --- epic mode: origin/staging ahead (fetched), P0(e) remedy, then the sync merge
setup_epic_staging y2
CL="$TMP/y2clone"; "$RG" clone -q "$O" "$CL" 2>/dev/null; "$RG" -C "$CL" config user.name T; "$RG" -C "$CL" config user.email t@e.com
"$RG" -C "$CL" switch -q staging; printf 'f\n' > "$CL/f.txt"; "$RG" -C "$CL" add -A; "$RG" -C "$CL" commit -q -m foreign; "$RG" -C "$CL" push -q origin staging
g fetch -q origin staging; SN="$(snap)"
pe --run-id r1
eq "sync merge epic: P0(e) refusal exits 3" "$RC" 3; has "sync merge epic: remedy names the fetch" "$ERR" "git fetch origin staging"
eq "sync merge epic: refusal changes nothing" "$(snap)" "$SN"
g switch -q staging; g merge --no-ff -q -m sync origin/staging; g switch -q epic/sandbox
pe --run-id r1
eq "sync merge epic: identical re-run exits 0" "$RC" 0; has "sync merge epic: published" "$OUT" "PUBLISH_STATE=published"
eq "sync merge epic: only task commits gated" "$(printf '%s\n' "$OUT" | grep -c '^GATEWAY: ')" 3
eq "sync merge epic: origin staging equals local" "$(oref staging)" "$(rp staging)"
# a merge of a foreign branch made directly on the origin tip is not a sync merge
new_repo n1 yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1; g push -q origin staging
g switch -q -c feat; commit_local feat.txt feat "feat, no trailer"; g switch -q staging; g merge --no-ff -q -m "merge feat" feat
BM="$(rp staging)"; SN="$(snap)"; OS="$(ostate)"
pt
eq "foreign merge on origin tip: exit 3" "$RC" 3; has "foreign merge: names the merge" "$ERR" "${BM:0:7}"
eq "foreign merge: nothing pushed" "$(ostate)" "$OS"; eq "foreign merge: nothing changed" "$(snap)" "$SN"
# epic mode: the same foreign merge directly on the origin staging tip is refused too
setup_epic_staging n2
g switch -q staging; g switch -q -c feat2; commit_local feat.txt feat "feat, no trailer"; g switch -q staging
g reset -q --hard origin/staging; g merge --no-ff -q -m "merge feat" feat2; g switch -q epic/sandbox
BM="$(rp staging)"; SN="$(snap)"; OS="$(ostate)"
pe --run-id r2
eq "foreign merge epic: exit 3" "$RC" 3; has "foreign merge epic: names the merge" "$ERR" "${BM:0:7}"
eq "foreign merge epic: origin untouched" "$(ostate)" "$OS"; eq "foreign merge epic: nothing changed" "$(snap)" "$SN"
finish
