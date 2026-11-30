#!/usr/bin/env bash
# Old-style runbook calls (today's arguments only), base guard refusals with working remedies, integrate_task legacy and idempotency.
. "$(dirname "$0")/_lib.sh"

# old sequence in a staging repo: Step 4.5 commit_task, Step 4.7 integrate_task without --allow-missing-branch
R="$TMP/a"; mk_repo "$R" "$TMP/a.git"; add_staging "$R" push; dirty "$R" x.txt
ct "$R" T_Epic --run-id run-7
eq "old-style commit_task exit 0" "$RC" 0
eq "stdout marker order 1" "$(line 1 | cut -d= -f1)" "COMMIT_BRANCH"; eq "marker order 2" "$(line 2 | cut -d= -f1)" "COMMIT_SHA"; eq "marker order 3" "$(line 3 | cut -d= -f1)" "COMMIT_STAGED"
eq "COMMIT_STAGED counts files" "$(line 3)" "COMMIT_STAGED=1"
B="$(snap "$R")"; it "$R" T_Epic
eq "Step 4.7 exit 0" "$RC" 0
eq "markers in order" "$(printf '%s\n' "$OUT" | cut -d= -f1 | grep -E '^INTEGRATE|^RELEASE' | tr '\n' ' ')" "INTEGRATE_SHA INTEGRATE_STATE INTEGRATE_TASK_BRANCH RELEASE_PR "
has "already-integrated" "$OUT" "INTEGRATE_STATE=already-integrated"; has "task branch trailer value" "$OUT" "INTEGRATE_TASK_BRANCH=task/T_Epic"
has "RELEASE_PR skipped" "$OUT" "RELEASE_PR=skipped"; has "nothing pushed warning" "$OUT" "WARN: nothing pushed"
eq "integrate changed nothing" "$(snap "$R")" "$B"
# commit_task no-op re-run
ct "$R" T_Epic; eq "re-run no-op exit 0" "$RC" 0; eq "re-run COMMIT_BRANCH none" "$(line 1)" "COMMIT_BRANCH=none"; eq "re-run COMMIT_SHA none" "$(line 2)" "COMMIT_SHA=none"
it "$R" T_Epic --allow-missing-branch; eq "allow-missing after a land still already-integrated" "$(printf '%s\n' "$OUT" | grep -c already-integrated)" 1
# no branch, nothing landed
R="$TMP/b"; mk_repo "$R"; it "$R" T_None; eq "no branch, nothing landed E3" "$RC" 3
it "$R" T_Other --allow-missing-branch >/dev/null 2>&1; it "$R" T_None --allow-missing-branch
has "skipped-no-branch" "$OUT" "INTEGRATE_STATE=skipped-no-branch"
# integrate never emits 5 and runs w/o origin/staging
eq "no exit 5 without origin" "$([ $RC -ne 5 ] && echo ok)" ok

# base guards: every refusal is one stderr line, empty stdout, snapshot unchanged, remedy works
guard() { # <label> <repo> <task> <want-substring> <switch-target>
  local B; B="$(snap "$2")"; ct "$2" "$3"
  eq "$1 exit 3" "$RC" 3; eq "$1 stdout empty" "$OUT" ""; eq "$1 one stderr line" "$(printf '%s\n' "$ERR" | grep -c .)" 1
  has "$1 names $4" "$ERR" "$4"; eq "$1 snapshot unchanged" "$(snap "$2")" "$B"
}
# staging -> epic Y whose branch exists
R="$TMP/g1"; mk_repo "$R" "$TMP/g1.git"; add_staging "$R" push; git -C "$R" switch -q --no-track -c epic/other staging; printf "o\n" > "$R/o.txt"; git -C "$R" add o.txt; git -C "$R" commit -q -m o; git -C "$R" switch -q staging
dirty "$R" y.txt; guard "staging->existing epic" "$R" T_Other "git switch epic/other"
git -C "$R" switch -q epic/other; ct "$R" T_Other; eq "after remedy lands" "$RC" 0; eq "lands on epic/other" "$(line 1)" "COMMIT_BRANCH=epic/other"
# epic/X -> epic none in staging repo
R="$TMP/g2"; mk_repo "$R" "$TMP/g2.git"; add_staging "$R" push; git -C "$R" switch -q --no-track -c epic/sandbox staging; printf "o\n" > "$R/o.txt"; git -C "$R" add o.txt; git -C "$R" commit -q -m o
dirty "$R" z.txt; guard "epic->none" "$R" T_None "git switch staging"
git -C "$R" switch -q staging; ct "$R" T_None; eq "remedy lands" "$RC" 0; eq "on staging" "$(line 1)" "COMMIT_BRANCH=staging"
# epic/X -> epic Y absent: base remedy, migration tool not suggested
R="$TMP/g3"; mk_repo "$R"; git -C "$R" switch -q --no-track -c epic/sandbox main; printf 'q\n' > "$R/q.txt"; git -C "$R" add q.txt; git -C "$R" commit -q -m q
dirty "$R" y.txt; guard "epic->absent epic" "$R" T_Other "git switch main"; hasnt "migration tool not suggested" "$ERR" "migrate_run_chain"
git -C "$R" switch -q main; ct "$R" T_Other; eq "remedy lands" "$RC" 0; eq "epic/other from main" "$(rp "$R" epic/other^)" "$(rp "$R" main)"
# no staging, HEAD on own task branch -> next none task
R="$TMP/g4"; mk_repo "$R"; dirty "$R" z.txt; ct "$R" T_None; eq "first own-branch close" "$RC" 0
dirty "$R" z.txt; guard "own branch -> next none task" "$R" T_None2 "git switch main"
# overlap variant: N dirty on a file L committed; guard refuses, git switch refuses, nothing else changed
R="$TMP/g5"; mk_repo "$R" "$TMP/g5.git"; add_staging "$R" push; git -C "$R" switch -q --no-track -c epic/other staging
printf 'oth\n' > "$R/z.txt"; git -C "$R" commit -q -am "L work on z"; printf 'dirty-on-z\n' >> "$R/z.txt"
guard "base guard with HEAD on other epic" "$R" T_None "git switch staging"
B="$(snap "$R")"; git -C "$R" switch -q staging 2>/dev/null; [ $? -ne 0 ] && pass "git switch refuses on overlap" || fail "git switch did not refuse on overlap"
eq "refused switch changed nothing" "$(snap "$R")" "$B"
# legacy run branch for this task
R="$TMP/g6"; mk_repo "$R"; git -C "$R" branch orch/r1/T_Epic; dirty "$R" x.txt
B="$(snap "$R")"; ct "$R" T_Epic; eq "legacy run branch E3" "$RC" 3; has "names legacy" "$ERR" "orch/r1/T_Epic"; eq "legacy nothing changed" "$(snap "$R")" "$B"
# branch-name conflicts
R="$TMP/g7"; mk_repo "$R"; git -C "$R" branch epic; dirty "$R" x.txt; B="$(snap "$R")"; ct "$R" T_Epic
eq "branch named epic blocks epic/<slug>" "$RC" 3; has "names blocker" "$ERR" "epic"; eq "conflict nothing changed" "$(snap "$R")" "$B"

# integrate_task legacy candidate
mk_legacy() { R="$TMP/$1"; rm -rf "$R"; mk_repo "$R" "$R.git"; add_staging "$R" push; git -C "$R" switch -q --no-track -c orch/r1/T_None staging; printf 'l\n' >> "$R/z.txt"; git -C "$R" commit -q -am legacy; }
mk_legacy l1; it "$R" T_None
eq "legacy on staging tip lands" "$RC" 0; has "state integrated" "$OUT" "INTEGRATE_STATE=integrated"
eq "legacy branch deleted" "$(rp "$R" refs/heads/orch/r1/T_None)" ""; eq "HEAD on staging" "$(hb "$R")" "staging"
mk_legacy l2; git -C "$R" switch -q main; B="$(snap "$R")"; it "$R" T_None
eq "legacy with HEAD on main E3" "$RC" 3; has "names git switch" "$ERR" "git switch"; eq "snapshot unchanged" "$(snap "$R")" "$B"
mk_legacy l3; git -C "$R" switch -q --no-track -c orch/r1/T_Stack orch/r1/T_None; printf 's\n' >> "$R/z.txt"; git -C "$R" commit -q -am stacked
git -C "$R" branch -q -m orch/r1/T_Stack orch/r1/T_None2; B="$(snap "$R")"; it "$R" T_None2
eq "stacked legacy candidate E3" "$RC" 3; has "names the lower branch" "$ERR" "orch/r1/T_None"; eq "stacked snapshot unchanged" "$(snap "$R")" "$B"
mk_legacy l4; git -C "$R" switch -q staging; printf 'm\n' > "$R/m.txt"; git -C "$R" add m.txt; git -C "$R" commit -q -m moved; git -C "$R" switch -q orch/r1/T_None
B="$(snap "$R")"; it "$R" T_None; eq "candidate behind integration tip E3" "$RC" 3; eq "behind snapshot unchanged" "$(snap "$R")" "$B"
finish
