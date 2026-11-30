#!/usr/bin/env bash
# DoD 1/3: integration branch (staging, epic, own), base guard, ref-conflict E3, no-op, stdout contract.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# parent_of <repo> <ref>: the single parent sha (empty when the commit has none or several)
parent_of() { local p; p="$(git -C "$1" rev-list --parents -n 1 "$2" | cut -d' ' -f2-)"; case "$p" in *" "*) echo "";; *) echo "$p";; esac; }
snap_of() { { git -C "$1" for-each-ref; git -C "$1" symbolic-ref HEAD; git -C "$1" ls-files -s | cksum; git -C "$1" status --porcelain; } | cksum; }

# crit 2a/3/4: staging project; from a feature branch the close is refused, from staging it lands on staging
R="$TMP/r1"; mk_repo "$R"; add_staging "$R"; ST="$(rp "$R" staging)"; MN="$(rp "$R" main)"
git -C "$R" switch -q -c feature/x; printf 'f\n' > "$R/f.txt"; git -C "$R" add f.txt; git -C "$R" commit -q -m f; FX="$(rp "$R" feature/x)"
dirty "$R" a.txt; B4="$(snap_of "$R")"; ct "$R" T_One
eq "feature branch: refused exit" "$RC" 3
case "$ERR" in *"not on the tip of its integration branch staging"*) pass "feature branch: base guard message";; *) fail "base guard text: $ERR";; esac
eq "feature branch: stdout empty" "$OUT" ""
eq "feature branch: nothing changed" "$(snap_of "$R")" "$B4"
git -C "$R" switch -q staging
ct "$R" T_One
eq "from staging exit" "$RC" 0
eq "from staging: HEAD on staging" "$(head_br "$R")" staging
eq "from staging: parent is the old staging tip" "$(parent_of "$R" staging)" "$ST"
eq "feature/x unchanged" "$(rp "$R" feature/x)" "$FX"
eq "main unchanged" "$(rp "$R" main)" "$MN"
eq "task branch deleted" "$(git -C "$R" show-ref --verify --quiet refs/heads/task/T_One && echo y || echo n)" n
eq "COMMIT_BRANCH marker" "$(printf '%s\n' "$OUT" | sed -n 1p)" "COMMIT_BRANCH=staging"
eq "COMMIT_SHA marker second" "$(printf '%s\n' "$OUT" | sed -n 2p | cut -d= -f1)" COMMIT_SHA
eq "COMMIT_STAGED marker third" "$(printf '%s\n' "$OUT" | sed -n 3p)" COMMIT_STAGED=1
# crit 10 no-op rerun
B4="$(git -C "$R" for-each-ref --format='%(refname) %(objectname)')"
ct "$R" T_One
eq "noop exit" "$RC" 0
eq "noop markers" "$(printf '%s\n' "$OUT" | head -3 | tr '\n' ' ')" "COMMIT_BRANCH=none COMMIT_SHA=none COMMIT_STAGED=0 "
eq "noop refs unchanged" "$(git -C "$R" for-each-ref --format='%(refname) %(objectname)')" "$B4"

# crit 2b: origin/staging only: local staging is created without upstream, origin untouched
R="$TMP/r2"; O="$TMP/o2.git"; mk_repo "$R" "$O"; add_staging "$R" push; git -C "$R" branch -q -D staging
ST="$(rp "$R" refs/remotes/origin/staging)"; LS="$(git -C "$R" ls-remote origin)"
git -C "$R" switch -q --no-track -c nt refs/remotes/origin/staging
dirty "$R" a.txt; ct "$R" T_One
eq "origin-staging exit" "$RC" 0
eq "origin-staging: local staging created, parent is origin/staging" "$(parent_of "$R" staging)" "$ST"
eq "origin-staging: HEAD on staging" "$(head_br "$R")" staging
eq "no tracking merge cfg" "$(git -C "$R" config --get branch.staging.merge || true)" ""
eq "no tracking remote cfg" "$(git -C "$R" config --get branch.staging.remote || true)" ""
eq "origin untouched" "$(git -C "$R" ls-remote origin)" "$LS"

# D1 precedence: local staging ahead of origin/staging wins
R="$TMP/r3"; O="$TMP/o3.git"; mk_repo "$R" "$O"; add_staging "$R" push
git -C "$R" switch -q staging; printf 'm\n' > "$R/more.txt"; git -C "$R" add more.txt; git -C "$R" commit -q -m more
LOCAL="$(rp "$R" staging)"
dirty "$R" a.txt; ct "$R" T_One
eq "local staging beats origin/staging" "$(parent_of "$R" staging)" "$LOCAL"

# crit 7: ref-name conflicts: one E3 line, nothing mutated
R="$TMP/r4"; mk_repo "$R"; git -C "$R" branch epic; dirty "$R" a.txt
B4="$(snap_of "$R")"; ct "$R" T_Epic
eq "E3 exit" "$RC" 3
eq "E3 one stderr line" "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1
case "$ERR" in E3:*"'epic'"*"epic/sandbox"*) pass "E3 names epic and epic/sandbox";; *) fail "E3 text: $ERR";; esac
eq "E3 stdout empty" "$OUT" ""
eq "E3 nothing mutated" "$(snap_of "$R")" "$B4"
# nested-under-target variant
R="$TMP/r4b"; mk_repo "$R"; git -C "$R" branch task/T_One/old; dirty "$R" a.txt; ct "$R" T_One --run-id run-8
eq "nested conflict exit" "$RC" 3
case "$ERR" in *task/T_One/old*) pass "nested conflict names blocker";; *) fail "nested text: $ERR";; esac
# branch named task blocks task/<slug> interactive
R="$TMP/r4c"; mk_repo "$R"; git -C "$R" branch task; dirty "$R" a.txt; ct "$R" T_One
eq "task blocker exit" "$RC" 3

# crit 6: no staging: stacking is retired; a second task needs a switch to main first
R="$TMP/r5"; mk_repo "$R"; dirty "$R" a.txt; ct "$R" T_One --run-id run-123
eq "orch exit" "$RC" 0
eq "orch branch is task/<slug>" "$(head_br "$R")" task/T_One
dirty "$R" c.txt; B4="$(snap_of "$R")"; ct "$R" T_Two --run-id run-123
eq "second task while on task/T_One: refused" "$RC" 3
eq "second task refused: nothing changed" "$(snap_of "$R")" "$B4"
git -C "$R" switch -q main
ct "$R" T_Two --run-id run-123
eq "second task after switch exit" "$RC" 0
eq "second task branch" "$(head_br "$R")" task/T_Two
eq "second task cut from main" "$(rp "$R" task/T_Two~1)" "$(rp "$R" main)"
eq "no orch ref" "$(git -C "$R" for-each-ref --format='%(refname)' refs/heads/orch/ | wc -l | tr -d ' ')" 0

# crit 8 + amendment 5: staging project, three closes with different run ids land in sequence
R="$TMP/r6"; O="$TMP/o6.git"; mk_repo "$R" "$O"; add_staging "$R" push; ST="$(rp "$R" staging)"; LS="$(git -C "$R" ls-remote origin)"
git -C "$R" switch -q staging
dirty "$R" a.txt; ct "$R" T_One --run-id run-s
eq "run-s exit" "$RC" 0
eq "run-s lands on staging" "$(head_br "$R")" staging
eq "run-s parent is the old staging tip" "$(parent_of "$R" staging)" "$ST"
S1="$(rp "$R" staging)"
dirty "$R" c.txt; ct "$R" T_Two --run-id run-s
eq "second close lands on the first squash" "$(parent_of "$R" staging)" "$S1"
S2="$(rp "$R" staging)"
dirty "$R" d.txt; ct "$R" T_Three --run-id run
eq "different run id lands on the second squash" "$(parent_of "$R" staging)" "$S2"
eq "origin unchanged" "$(git -C "$R" ls-remote origin)" "$LS"
eq "no orch ref" "$(git -C "$R" for-each-ref refs/heads/orch/ | wc -l | tr -d ' ')" 0
# crit 10 run-id no-op creates no ref
R2="$TMP/r7"; mk_repo "$R2"; add_staging "$R2"; ct "$R2" T_One --run-id run-s2
eq "run-id noop markers" "$(printf '%s\n' "$OUT" | head -3 | tr '\n' ' ')" "COMMIT_BRANCH=none COMMIT_SHA=none COMMIT_STAGED=0 "
eq "run-id noop no ref" "$(git -C "$R2" for-each-ref refs/heads/orch/ | wc -l | tr -d ' ')" 0

# D1: default branch unresolved (main+master, no origin/HEAD) in a staging project: staging needs no default
R="$TMP/r8"; mk_repo "$R"; add_staging "$R"; git -C "$R" branch master main; git -C "$R" switch -q master
dirty "$R" a.txt; ct "$R" T_One
eq "ambiguous-default from master: refused" "$RC" 3
git -C "$R" switch -q staging; ST="$(rp "$R" staging)"
ct "$R" T_One
eq "ambiguous-default from staging exit" "$RC" 0
eq "ambiguous-default lands on staging" "$(head_br "$R")" staging
eq "ambiguous-default parent" "$(parent_of "$R" staging)" "$ST"

# D1 fallback retired: staging touches d.txt; main has dirty out-of-list d.txt: both callers get the base guard
for mode in run-id interactive; do
  R="$TMP/r9$mode"; mk_repo "$R"; git -C "$R" switch -q -c staging; printf 'sd\n' > "$R/d.txt"; git -C "$R" commit -q -am sd; git -C "$R" switch -q main
  dirty "$R" a.txt; printf 'mine\n' > "$R/d.txt"; B4="$(snap_of "$R")"
  if [ "$mode" = run-id ]; then ct "$R" T_One --run-id run-f; else ct "$R" T_One; fi
  eq "fallback $mode: base guard exit" "$RC" 3
  eq "fallback $mode: nothing changed" "$(snap_of "$R")" "$B4"
  eq "fallback $mode: worktree d intact" "$(cat "$R/d.txt")" mine
  eq "fallback $mode: no task branch" "$(git -C "$R" show-ref --verify --quiet refs/heads/task/T_One && echo y || echo n)" n
done
finish
