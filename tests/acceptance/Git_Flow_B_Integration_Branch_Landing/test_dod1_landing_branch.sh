#!/usr/bin/env bash
# DoD 1: an epic task lands as ONE commit on epic/<slug>; epic none lands on local staging in a staging repo
# and stays on its own task branch otherwise.
. "$(dirname "$0")/_lib.sh"

# epic task, staging repo, local staging ahead of origin
R="$TMP/r1"; mk_repo "$R" "$TMP/o1.git"; add_staging "$R" push
printf 'u\n' > "$R/u.txt"; git -C "$R" add u.txt; git -C "$R" commit -q -m unpublished
STG="$(rp "$R" staging)"; MAIN="$(rp "$R" main)"; ORIG="$(rp "$R" origin/staging)"
dirty "$R" x.txt; ct "$R" T_Epic
eq "epic close exit 0" "$RC" 0
eq "COMMIT_BRANCH first line" "$(line 1)" "COMMIT_BRANCH=epic/sandbox"
eq "epic branch created at the old local staging tip (parent)" "$(rp "$R" epic/sandbox^)" "$STG"
eq "single parent" "$(nparents "$R" epic/sandbox)" 1
SH="$(line 2 | sed s/COMMIT_SHA=//)"; case "$(rp "$R" epic/sandbox)" in "$SH"*) pass "COMMIT_SHA is the landed commit";; *) fail "COMMIT_SHA: $(line 2)";; esac
M="$(git -C "$R" log -1 --format=%B epic/sandbox)"
has "trailer Task-Branch" "$M" "Task-Branch: task/T_Epic"
has "trailer Task-Commit" "$M" "Task-Commit: "
TC="$(printf '%s\n' "$M" | sed -n 's/^Task-Commit: //p')"
eq "squash tree equals task tip tree" "$(git -C "$R" rev-parse "epic/sandbox^{tree}")" "$(git -C "$R" rev-parse "$TC^{tree}")"
eq "temporary branch deleted" "$(rp "$R" refs/heads/task/T_Epic)" ""
eq "HEAD on epic branch" "$(hb "$R")" "epic/sandbox"
eq "index and tree clean" "$(git -C "$R" status --porcelain)" ""
eq "staging unchanged" "$(rp "$R" staging)" "$STG"
eq "main unchanged" "$(rp "$R" main)" "$MAIN"
eq "origin staging unchanged" "$(rp "$R" origin/staging)" "$ORIG"
# second epic task stacks
FIRST="$(rp "$R" epic/sandbox)"; dirty "$R" x.txt; ct "$R" T_Epic2
eq "second epic close exit 0" "$RC" 0
eq "second squash parent is first squash" "$(rp "$R" epic/sandbox^)" "$FIRST"

# epic task, no staging
R="$TMP/r2"; mk_repo "$R" "$TMP/o2.git"; MAIN="$(rp "$R" main)"
dirty "$R" x.txt; ct "$R" T_Epic
eq "no-staging epic exit 0" "$RC" 0
eq "no-staging epic branch parent is main" "$(rp "$R" epic/sandbox^)" "$MAIN"
eq "no-staging HEAD on epic" "$(hb "$R")" "epic/sandbox"
eq "no-staging temp branch gone" "$(rp "$R" refs/heads/task/T_Epic)" ""

# epic none, staging
R="$TMP/r3"; mk_repo "$R" "$TMP/o3.git"; add_staging "$R" push
printf 'u\n' > "$R/u.txt"; git -C "$R" add u.txt; git -C "$R" commit -q -m unpublished
STG="$(rp "$R" staging)"; ORIG="$(rp "$R" origin/staging)"
dirty "$R" z.txt; ct "$R" T_None
eq "none/staging exit 0" "$RC" 0
eq "COMMIT_BRANCH staging" "$(line 1)" "COMMIT_BRANCH=staging"
eq "staging advanced by exactly one commit" "$(rp "$R" staging^)" "$STG"
eq "origin/staging unchanged (local ahead)" "$(rp "$R" origin/staging)" "$ORIG"
eq "HEAD on staging" "$(hb "$R")" "staging"
eq "no epic branch created" "$(git -C "$R" for-each-ref refs/heads/epic | wc -l | tr -d ' ')" 0

# epic none, only origin/staging exists, HEAD on no-track branch at its tip
R="$TMP/r3b"; mk_repo "$R" "$TMP/o3b.git"; add_staging "$R" push
git -C "$R" switch -q --no-track -c wk staging; git -C "$R" branch -q -D staging
OS="$(rp "$R" origin/staging)"; dirty "$R" z.txt; ct "$R" T_None
eq "origin-only staging exit 0" "$RC" 0
eq "local staging created at origin/staging tip" "$(rp "$R" staging^)" "$OS"
eq "no upstream configured" "$(git -C "$R" config --get branch.staging.remote)" ""

# epic none, no staging: stays on own branch
R="$TMP/r4"; mk_repo "$R" "$TMP/o4.git"; MAIN="$(rp "$R" main)"
dirty "$R" z.txt; ct "$R" T_None
eq "none/no-staging exit 0" "$RC" 0
eq "COMMIT_BRANCH own branch" "$(line 1)" "COMMIT_BRANCH=task/T_None"
eq "own branch parent is main" "$(rp "$R" task/T_None^)" "$MAIN"
eq "own branch kept, HEAD on it" "$(hb "$R")" "task/T_None"
eq "main unchanged" "$(rp "$R" main)" "$MAIN"

# missing epic field refused, nothing changed
R="$TMP/r5"; mk_repo "$R"; printf -- '---\nproject: [[P]]\nstatus: in_progress\n---\n# T\n\n## Spec\n\n### Files touched\n- [EDIT] `x.txt`\n' > "$V/02_Tasks/P/T_Noepic.md"
dirty "$R" x.txt; B="$(snap "$R")"; ct "$R" T_Noepic
eq "missing epic exit 3" "$RC" 3
eq "missing epic nothing changed" "$(snap "$R")" "$B"
eq "empty stdout on refusal" "$OUT" ""
finish
