#!/usr/bin/env bash
# Landing failure points LF0-LF3 through both atoms: exit 2, stated state, identical re-run finishes; ref-only landing.
. "$(dirname "$0")/_lib.sh"
sub() { sed -E 's/^(-C [^ ]+ )?(-c [^ ]+ )*//' | awk '{print $1}'; }
nosw() { # <label> <log-lines>
  local n; n="$(printf '%s\n' "$2" | grep -c .)"
  [ "$n" -ge 1 ] || { fail "$1 window empty"; return; }
  if printf '%s\n' "$2" | sub | grep -Eq '^(switch|checkout)$'; then fail "$1 invoked switch/checkout"; else pass "$1 no switch/checkout"; fi
}
# setup_ct: no-staging repo, epic task work dirty on main
setup_ct() { R="$TMP/$1"; rm -rf "$R"; mk_repo "$R"; dirty "$R" x.txt; MAIN="$(rp "$R" main)"; }
# setup_it: leftover task branch with one commit on top of main, HEAD on it
setup_it() { R="$TMP/$1"; rm -rf "$R"; mk_repo "$R"; MAIN="$(rp "$R" main)"
  git -C "$R" switch -q --no-track -c task/T_Epic main; printf 'it\n' >> "$R/x.txt"; git -C "$R" commit -q -am work; T="$(rp "$R" HEAD)"; }
run() { if [ "$1" = ct ]; then ct "$2" T_Epic; else it "$2" T_Epic --allow-missing-branch; fi; }
nsq() { git -C "$1" log --format=%B epic/sandbox | grep -c "^Task-Commit: $2$"; }

# first-run windows: commit_task from the commit call; integrate from commit-tree
setup_ct w1; : > "$GIT_CALLS"; ct "$R" T_Epic; eq "ct close exit 0" "$RC" 0
nosw "ct first-run landing" "$(sed -n '/^\(-C [^ ]* \)\{0,1\}commit /,$p' "$GIT_CALLS")"
setup_it w2; : > "$GIT_CALLS"; it "$R" T_Epic --allow-missing-branch; eq "it land exit 0" "$RC" 0
has "integrate state" "$OUT" "INTEGRATE_STATE=integrated"
nosw "it first-run landing" "$(sed -n '/commit-tree/,$p' "$GIT_CALLS")"
eq "it: branch deleted" "$(rp "$R" refs/heads/task/T_Epic)" ""; eq "it: HEAD on epic" "$(hb "$R")" "epic/sandbox"
eq "it: nothing pushed marker" "$(printf '%s' "$OUT" | grep -c RELEASE_PR=skipped)" 1

for via in ct it; do
  for lf in 0 1 2 3; do
    case $lf in 0) PAT="commit-tree";; 1) PAT="update-ref refs/heads/epic/sandbox";; 2) PAT="symbolic-ref HEAD refs/heads/epic/sandbox";; 3) PAT="branch -D task/T_Epic";; esac
    if [ $via = ct ]; then setup_ct "lf$lf$via"; else setup_it "lf$lf$via"; fi
    rm -f "$FAKE_MARK"; : > "$GIT_CALLS"; export FAKE_GIT_FAIL_MATCH="$PAT"; run $via "$R"; unset FAKE_GIT_FAIL_MATCH
    [ -e "$FAKE_MARK" ] && pass "$via LF$lf injection fired" || fail "$via LF$lf injection did not fire"
    eq "$via LF$lf exit 2" "$RC" 2
    has "$via LF$lf stderr names the step" "$ERR" "E2: landing step $lf failed"
    eq "$via LF$lf stdout empty" "$OUT" ""
    TB="$(rp "$R" refs/heads/task/T_Epic)"; [ -n "$TB" ] && pass "$via LF$lf task branch present" || fail "$via LF$lf task branch missing"
    case $lf in
      0|1) eq "$via LF$lf integration branch not created" "$(rp "$R" refs/heads/epic/sandbox)" ""; eq "$via LF$lf HEAD on task branch" "$(hb "$R")" "task/T_Epic";;
      2) eq "$via LF2 epic at squash" "$(git -C "$R" log -1 --format=%P epic/sandbox)" "$MAIN"; eq "$via LF2 HEAD on task branch" "$(hb "$R")" "task/T_Epic";;
      3) eq "$via LF3 epic at squash" "$(git -C "$R" log -1 --format=%P epic/sandbox)" "$MAIN"; eq "$via LF3 HEAD on epic" "$(hb "$R")" "epic/sandbox";;
    esac
    TTIP="$TB"; : > "$GIT_CALLS"; run $via "$R"; RERUN="$(cat "$GIT_CALLS")"
    eq "$via LF$lf identical re-run exit 0" "$RC" 0
    eq "$via LF$lf one squash with Task-Commit" "$(nsq "$R" "$TTIP")" 1
    eq "$via LF$lf single parent on main" "$(rp "$R" epic/sandbox^)" "$MAIN"
    eq "$via LF$lf branch deleted" "$(rp "$R" refs/heads/task/T_Epic)" ""
    eq "$via LF$lf HEAD on epic" "$(hb "$R")" "epic/sandbox"
    eq "$via LF$lf tree clean" "$(git -C "$R" status --porcelain)" ""
    nosw "$via LF$lf re-run" "$RERUN"
  done
done

# LF1 variant: integration branch moved before the re-run -> exit 3, no different-base land
setup_ct v1; rm -f "$FAKE_MARK"; export FAKE_GIT_FAIL_MATCH="update-ref refs/heads/epic/sandbox"; ct "$R" T_Epic; unset FAKE_GIT_FAIL_MATCH
eq "LF1 variant first exit 2" "$RC" 2
git -C "$R" branch epic/sandbox "$(git -C "$R" commit-tree "main^{tree}" -p main -m moved)"
B="$(snap "$R")"; ct "$R" T_Epic
eq "LF1 variant re-run exit 3" "$RC" 3; eq "LF1 variant nothing changed" "$(snap "$R")" "$B"

# P2: already landed, integration moved on, HEAD on a recreated task branch
setup_ct p2; ct "$R" T_Epic; TC="$(git -C "$R" log -1 --format=%B epic/sandbox | sed -n 's/^Task-Commit: //p')"
dirty "$R" x.txt; ct "$R" T_Epic2; eq "second close exit 0" "$RC" 0
git -C "$R" branch task/T_Epic "$TC"; git -C "$R" switch -q task/T_Epic
B="$(snap "$R")"; ct "$R" T_Epic
eq "P2 exit 3" "$RC" 3; has "P2 remedy names git switch epic/sandbox" "$ERR" "git switch epic/sandbox"; eq "P2 nothing changed" "$(snap "$R")" "$B"
git -C "$R" switch -q epic/sandbox; ct "$R" T_Epic
eq "after switch re-run exit 0" "$RC" 0; eq "after switch branch deleted" "$(rp "$R" refs/heads/task/T_Epic)" ""
finish
