#!/usr/bin/env bash
# DoD 1: usage --repo <path> [--dry-run] [--base <branch>]; the base defaults to staging when the repo has it,
# else the repo's default branch.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

run --help; eq "--help exit 0" "$RC" 0
has "--help usage names --repo" "$OUT" "--repo"; has "--help usage names --dry-run" "$OUT" "--dry-run"; has "--help usage names --base" "$OUT" "--base"

R="$TMP/r1"; mkrepo "$R"; mkbranch "$R" orch/m1
git -C "$R" merge -q --no-ff -m merge orch/m1
run --repo "$R" --dry-run; eq "plain repo exit 0" "$RC" 0
has "default base is main (no staging)" "$OUT" "WOULD_PRUNE orch/m1 $(tip "$R" orch/m1) (merged into main)"

# --repo accepts any path inside the work tree
mkdir -p "$R/sub/dir"; run --repo "$R/sub/dir" --dry-run; eq "subdir --repo exit 0" "$RC" 0
has "subdir --repo classifies the same" "$OUT" "WOULD_PRUNE orch/m1"

# staging wins over the default branch when present
S="$TMP/s1"; mkrepo "$S"
mkbranch "$S" orch/on_main_only; git -C "$S" merge -q --no-ff -m m orch/on_main_only   # on main only
git -C "$S" branch staging main
mkbranch "$S" orch/on_staging; git -C "$S" checkout -q staging; git -C "$S" merge -q --no-ff -m m orch/on_staging
git -C "$S" checkout -q main
mkbranch "$S" orch/on_neither
run --repo "$S" --dry-run; eq "staging repo exit 0" "$RC" 0
has "merged into staging is prunable" "$OUT" "WOULD_PRUNE orch/on_staging $(tip "$S" orch/on_staging) (merged into staging)"
# on_main_only is an ancestor of staging too (staging branched off main after the merge): prunable
has "ancestor of staging is prunable" "$OUT" "WOULD_PRUNE orch/on_main_only"
has "unintegrated kept against staging" "$OUT" "KEPT orch/on_neither $(tip "$S" orch/on_neither) (not integrated into staging)"

# commit only on main after staging forked: merged in main, not in staging => KEPT by default, pruned with --base main
git -C "$S" checkout -q main; mkbranch "$S" orch/main_late
git -C "$S" merge -q --no-ff -m late orch/main_late
run --repo "$S" --dry-run
has "default base is staging, so main-only work is kept" "$OUT" "KEPT orch/main_late $(tip "$S" orch/main_late) (not integrated into staging)"
run --repo "$S" --dry-run --base main
has "--base main overrides staging" "$OUT" "WOULD_PRUNE orch/main_late $(tip "$S" orch/main_late) (merged into main)"
run --repo "$S" --base nope --base main --dry-run; eq "repeated --base: last wins" "$RC" 0
has "last --base used" "$OUT" "(merged into main)"
run --repo "$S" --dry-run --base main --base staging
has "last --base used (staging)" "$OUT" "KEPT orch/main_late"

# master repo
M="$TMP/m1"; mkdir -p "$M"; git -C "$M" init -q -b master; echo x > "$M/f"; git -C "$M" add f; git -C "$M" commit -q -m i
git -C "$M" branch task/old master
run --repo "$M" --dry-run; eq "master repo exit 0" "$RC" 0
has "default branch master used" "$OUT" "WOULD_PRUNE task/old $(tip "$M" task/old) (merged into master)"

# default branch from origin/HEAD that differs from main/master
O="$TMP/origin1"; mkdir -p "$O"; git -C "$O" init -q -b develop; echo x > "$O/f"; git -C "$O" add f; git -C "$O" commit -q -m i
git -C "$O" checkout -q -b task/ahead; commit_on "$O" a "ahead"; git -C "$O" checkout -q develop
C="$TMP/clone1"; git clone -q "$O" "$C" 2>/dev/null
git -C "$C" branch task/local_old develop
run --repo "$C" --dry-run; eq "clone exit 0" "$RC" 0
has "origin/HEAD default (develop) is the base" "$OUT" "WOULD_PRUNE task/local_old $(tip "$C" task/local_old) (merged into develop)"

# remote-only origin/staging counts as staging
O2="$TMP/origin2"; mkrepo "$O2"; git -C "$O2" checkout -q -b staging; commit_on "$O2" s "stg"; git -C "$O2" checkout -q main
C2="$TMP/clone2"; git clone -q "$O2" "$C2" 2>/dev/null
git -C "$C2" branch orch/at_stg origin/staging; git -C "$C2" branch orch/at_main main
run --repo "$C2" --dry-run; eq "clone2 exit 0" "$RC" 0
has "origin/staging as base: branch at its tip merged into staging" "$OUT" "WOULD_PRUNE orch/at_stg $(tip "$C2" orch/at_stg) (merged into staging)"

finish
