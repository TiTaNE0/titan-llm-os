#!/usr/bin/env bash
# DoD 2: publication works in both modes, with and without staging; default branch never pushed or merged; no PR merged.
. "$(dirname "$0")/_lib.sh"
ALLCALLS="$TMP/allcalls.log"; ALLGH="$TMP/allgh.log"; : > "$ALLCALLS"; : > "$ALLGH"
keep() { cat "$GITLOG" >> "$ALLCALLS"; cat "$GHLOG" >> "$ALLGH"; }

# --- epic mode with staging
setup_epic_staging s1
E0="$(rp epic/sandbox)"; S0="$(rp staging)"; M0="$(rp main)"; OM0="$(oref main)"
pe --run-id r1; keep
eq "staging epic: exit 0" "$RC" 0
has "staging epic: state" "$OUT" "PUBLISH_STATE=published"
has "staging epic: branch" "$OUT" "PUBLISH_BRANCH=staging"
has "staging epic: PR printed" "$OUT" "RELEASE_PR=https://example.test/pr/1"
for t in T_e1 T_e2 T_s1; do has "gateway ran $t" "$OUT" "GATEWAY: $t exit 0"; done
has "n/a gateway skipped" "$OUT" "GATEWAY_SKIPPED: T_na"
eq "each gateway ran once" "$(sort "$GWFLAG/runs.log" | tr '\n' ' ')" "1 2 3 "
MARKER="$(rp refs/published/epic/sandbox)"
eq "staging tip parents (old staging, epic tip)" "$(parents_of staging)" "$S0 $MARKER"
eq "marker is the epic tip" "$(parents_of "$MARKER" | wc -w | tr -d ' ')" 2
eq "epic tip is a back-merge of staging" "$(parents_of "$MARKER" | cut -d' ' -f2)" "$S0"
eq "epic tip first parent is the old epic tip" "$(parents_of "$MARKER" | cut -d' ' -f1)" "$E0"
eq "task commits keep their shas (ancestors)" "$(g merge-base --is-ancestor "$E0" "$MARKER" && echo y)" y
eq "staging tree equals epic tip tree" "$(rp staging^{tree})" "$(rp "$MARKER^{tree}")"
has "merge message trailer" "$(g log -1 --format=%B staging)" "Epic-Branch: epic/sandbox"
eq "origin staging equals local" "$(oref staging)" "$(rp staging)"
eq "origin main unchanged" "$(oref main)" "$OM0"; eq "local main unchanged" "$(rp main)" "$M0"
eq "one PR created" "$(pr_count)" 1
has "PR is staging -> main" "$(cat "$GHLOG")" "pr create --head staging --base main"
eq "epic branch deleted" "$(exists epic/sandbox && echo y || echo n)" n
eq "HEAD on staging" "$(head_br)" staging
SN="$(snap)"; OS="$(ostate)"
pe --run-id r1; keep
eq "re-run: exit 0" "$RC" 0; has "re-run: already-published" "$OUT" "PUBLISH_STATE=already-published"
eq "re-run: snap unchanged" "$(snap)" "$SN"; eq "re-run: origin unchanged" "$(ostate)" "$OS"
eq "re-run: no push" "$(grep -c '^push' "$GITLOG" || true)" 0
eq "re-run: no PR created" "$(pr_count)" 1

# --- open PR is reused
setup_epic_staging s1b
printf 'https://example.test/pr/77\n' > "$GHSTATE/open_staging"
pe; keep
eq "reuse: exit 0" "$RC" 0; has "reuse: existing PR url" "$OUT" "RELEASE_PR=https://example.test/pr/77"
hasnt "reuse: no pr create" "$(cat "$GHLOG")" "pr create"

# --- epic mode without staging
setup_epic_nostaging n1
E0="$(rp epic/sandbox)"; M0="$(rp main)"; OM0="$(oref main)"
g switch -q main; commit_local z.txt base-z "main moves"; M0="$(rp main)"; g push -q origin main; OM0="$(oref main)"
g switch -q epic/sandbox
pe; keep
eq "no staging epic: exit 0" "$RC" 0; has "no staging epic: state" "$OUT" "PUBLISH_STATE=published"
has "no staging: pushed branch is the epic" "$OUT" "PUBLISH_BRANCH=epic/sandbox"
eq "no staging: back-merge of main (2 parents)" "$(parents_of epic/sandbox | cut -d' ' -f2)" "$M0"
eq "no staging: origin has epic branch" "$(oref epic/sandbox)" "$(rp epic/sandbox)"
eq "no staging: origin main unchanged" "$(oref main)" "$OM0"; eq "no staging: local main unchanged" "$(rp main)" "$M0"
has "no staging: PR epic -> main" "$(cat "$GHLOG")" "pr create --head epic/sandbox --base main"
eq "no staging: marker set" "$(rp refs/published/epic/sandbox)" "$(rp epic/sandbox)"
eq "no staging: HEAD stays on epic" "$(head_br)" epic/sandbox
eq "no staging: epic branch kept" "$(exists epic/sandbox && echo y)" y
pe; keep; eq "no staging re-run: exit 0" "$RC" 0; has "no staging re-run: already-published" "$OUT" "already-published"
eq "no staging re-run: one PR" "$(pr_count)" 1

# --- tail mode
new_repo t1 yes
commit_local x.txt tx1 "t1"; g commit -q --amend -m "task T_t1" -m "Task-Branch: task/T_t1"
commit_local y.txt ty1 "t2"; g commit -q --amend -m "task T_t2" -m "Task-Branch: task/T_t2"
mk_task T_t1 none done 1; mk_task T_t2 none done 2
pt; keep
eq "tail: exit 0" "$RC" 0; has "tail: state" "$OUT" "PUBLISH_STATE=published"
has "tail: gateways ran" "$OUT" "GATEWAY: T_t1 exit 0"; has "tail: gateway 2" "$OUT" "GATEWAY: T_t2 exit 0"
eq "tail: origin staging equals local" "$(oref staging)" "$(rp staging)"
has "tail: PR created" "$(cat "$GHLOG")" "pr create --head staging --base main"
pt; keep; has "tail: nothing to publish" "$OUT" "PUBLISH_STATE=nothing-to-publish"
commit_local z.txt tz1 "t3"; g commit -q --amend -m "task T_t3" -m "Task-Branch: task/T_t3"; mk_task T_t3 none done 3
pt; keep; eq "tail re-run: exit 0" "$RC" 0; hasnt "tail re-run: PR reused" "$(cat "$GHLOG")" "pr create"
commit_local a.txt ta1 "no trailer"
SN="$(snap)"; OS="$(ostate)"; pt; keep
eq "tail untrailered commit: exit 3" "$RC" 3; has "tail untrailered: names the sha" "$ERR" "$(g rev-parse --short=7 HEAD)"
eq "tail untrailered: origin untouched" "$(ostate)" "$OS"
new_repo t2 no; pt; keep; eq "tail without staging: exit 3" "$RC" 3

# --- tail mode PR resume: pr create fails once after the push, the identical re-run opens the PR
new_repo t3 yes
commit_local x.txt rx1 "r1"; g commit -q --amend -m "task T_r1" -m "Task-Branch: task/T_r1"
commit_local y.txt ry1 "r2"; g commit -q --amend -m "task T_r2" -m "Task-Branch: task/T_r2"
mk_task T_r1 none done 1; mk_task T_r2 none done 2
touch "$GHSTATE/fail_create"
pt; keep
eq "tail resume first run: exit 2" "$RC" 2; has "tail resume first run: names the PR step" "$ERR" "pr create"
eq "tail resume first run: staging pushed" "$(oref staging)" "$(rp staging)"; eq "tail resume first run: no PR" "$(pr_count)" 0
: > "$GWFLAG/runs.log"
pt; keep
eq "tail resume re-run: exit 0" "$RC" 0; has "tail resume re-run: published" "$OUT" "PUBLISH_STATE=published"
hasnt "tail resume re-run: not a no-op" "$OUT" "nothing-to-publish"
eq "tail resume re-run: one PR" "$(pr_count)" 1
eq "tail resume re-run: no gateway re-run" "$(cat "$GWFLAG/runs.log" | wc -l | tr -d ' ')" 0
pt; keep; has "tail resume third run: nothing-to-publish" "$OUT" "PUBLISH_STATE=nothing-to-publish"; eq "tail resume third run: still one PR" "$(pr_count)" 1

# --- tail mode after a merged Release PR, local default branch stale
new_repo m1 yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1; g push -q origin staging
rp staging > "$GHSTATE/merged_staging"
pt
eq "merged PR same head: exit 0" "$RC" 0; has "merged PR same head: nothing-to-publish" "$OUT" "PUBLISH_STATE=nothing-to-publish"
hasnt "merged PR same head: no pr create" "$(cat "$GHLOG")" "pr create"

# --- merged PR whose head differs from the staging tip, local default branch stale, pr create fails
new_repo m2 yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1; g push -q origin staging
echo deadbeefdeadbeefdeadbeefdeadbeefdeadbeef > "$GHSTATE/merged_staging"; touch "$GHSTATE/fail_create"
g switch -q main; land staging T_s2 y.txt s2 2>/dev/null; g switch -q staging; mk_task T_s2 none done 2
pt; keep
eq "merged PR other head: exit 2" "$RC" 2; has "merged PR other head: names the stale default branch" "$ERR" "local main may be behind origin/main"

# --- across all runs
hasnt "gh never merged a PR" "$(cat "$ALLGH")" "pr merge"
while IFS= read -r l; do
  case "$l" in push*) case "$l" in
    "push origin refs/heads/staging:refs/heads/staging"|"push origin refs/heads/epic/"*":refs/heads/epic/"*|"push origin --delete refs/heads/epic/"*) pass "push form ok: $l";;
    *) fail "unexpected push: $l";; esac
    case "$l" in *" -f"*|*--force*|*" +"*|*--mirror*|*--all*|*"refs/heads/main"*) fail "forbidden push: $l";; esac;; esac
done < "$ALLCALLS"
finish
