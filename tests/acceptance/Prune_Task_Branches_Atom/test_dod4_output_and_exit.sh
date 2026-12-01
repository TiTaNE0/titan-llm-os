#!/usr/bin/env bash
# DoD 4: one line per branch (PRUNED, WOULD_PRUNE or KEPT with the reason, plus the restore sha); exit 0 on
# success. Exit-code and refusal contract; refusals leave every branch in place; odd branch names.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
LINE_RE='^(PRUNED|WOULD_PRUNE|KEPT) [^ ]+ [0-9a-f]{40} \(.+\)$'

R="$TMP/r"; mkrepo "$R"
git -C "$R" branch orch/merged main; mkbranch "$R" task/open; git -C "$R" branch feat/x main; git -C "$R" branch orch/cur main; git -C "$R" checkout -q orch/cur
N="$(git -C "$R" for-each-ref refs/heads | wc -l | tr -d ' ')"
for mode in "--dry-run" ""; do
  run --repo "$R" $mode; label="${mode:-real}"
  eq "$label: exit 0" "$RC" 0; eq "$label: stderr empty" "$ERR" ""
  eq "$label: one line per branch" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "$N"
  eq "$label: every line matches the contract" "$(printf '%s\n' "$OUT" | grep -Ecv "$LINE_RE")" 0
  eq "$label: refname order" "$(printf '%s\n' "$OUT" | awk '{print $2}')" "$(printf '%s\n' "$OUT" | awk '{print $2}' | LC_ALL=C sort)"
  [ -z "$mode" ] && break
done
# sha on each line is the tip the branch had before the run (after a real run, for kept branches it still is)
eq "KEPT task/open carries its tip sha" "$(line task/open | awk '{print $3}')" "$(tip "$R" task/open)"
has "KEPT reason on current branch" "$OUT" "orch/cur $(tip "$R" orch/cur) (current branch)"
has "PRUNED line has a reason" "$OUT" "PRUNED orch/merged "

# no candidates: still exit 0 and one line
E="$TMP/e"; mkrepo "$E"
run --repo "$E"; eq "no candidates exit 0" "$RC" 0; eq "no candidates: one line for the base" "$OUT" "KEPT main $(tip "$E" main) (base branch)"

# refusals: exit code, exactly one E<n> line on stderr, empty stdout, every branch still present
refuse() { # <label> <want rc> <repo> <args...>
  local label="$1" want="$2" repo="$3"; shift 3
  local before; before="$(state "$repo" 2>/dev/null)"
  run "$@"
  eq "$label: exit $want" "$RC" "$want"; eq "$label: stdout empty" "$OUT" ""
  eq "$label: one E$want line on stderr" "$(printf '%s\n' "$ERR" | grep -c "^E$want: ")" 1
  eq "$label: stderr is only that line" "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1
  [ -d "$repo/.git" ] && eq "$label: nothing changed" "$(state "$repo" 2>/dev/null)" "$before"
}
F="$TMP/f"; mkrepo "$F"; git -C "$F" branch orch/merged main; git -C "$F" branch task/merged main
refuse "no args" 3 "$F"
refuse "missing --repo" 3 "$F" --dry-run
refuse "unknown arg" 3 "$F" --repo "$F" --frobnicate
refuse "--repo without value" 3 "$F" --repo
refuse "--base without value" 3 "$F" --repo "$F" --base
refuse "--base empty" 3 "$F" --repo "$F" --base ""
refuse "base missing" 3 "$F" --repo "$F" --base no_such_branch
refuse "base missing with --dry-run" 3 "$F" --repo "$F" --dry-run --base no_such_branch
refuse "positional garbage" 3 "$F" --repo "$F" extra
git -C "$F" tag v1 main
refuse "base is a tag, not a branch" 3 "$F" --repo "$F" --base v1
O="$TMP/o"; mkrepo "$O"; C="$TMP/c"; git clone -q "$O" "$C" 2>/dev/null; git -C "$C" branch orch/merged main
refuse "remote-tracking name is not a base" 3 "$C" --repo "$C" --base origin/main
refuse "missing path" 1 "$TMP/nope" --repo "$TMP/nope"
mkdir -p "$TMP/notrepo"; refuse "not a git repo" 1 "$TMP/notrepo" --repo "$TMP/notrepo"
git init -q --bare "$TMP/bare.git"; refuse "bare repo" 3 "$TMP/bare.git" --repo "$TMP/bare.git"
# no resolvable default branch: neither staging nor main/master
T="$TMP/t"; mkdir -p "$T"; git -C "$T" init -q -b trunk; echo x > "$T/f"; git -C "$T" add f; git -C "$T" commit -q -m i; git -C "$T" branch orch/merged trunk
refuse "no default branch" 3 "$T" --repo "$T"
# ambiguous main + master
A="$TMP/a"; mkrepo "$A"; git -C "$A" branch master main; git -C "$A" branch orch/merged main
refuse "main and master both present" 3 "$A" --repo "$A"
run --repo "$A" --base main --dry-run; eq "explicit --base resolves the ambiguity" "$RC" 0
# rebase / bisect in progress in the main or a linked worktree
for mk in "mkdir -p .git/rebase-merge" "mkdir -p .git/rebase-apply" "touch .git/BISECT_START"; do
  P="$TMP/p$RANDOM"; mkrepo "$P"; git -C "$P" branch orch/merged main; (cd "$P" && eval "$mk")
  refuse "in progress ($mk)" 3 "$P" --repo "$P"
done
W="$TMP/w"; mkrepo "$W"; git -C "$W" branch orch/merged main; git -C "$W" branch orch/inwt main; git -C "$W" worktree add -q "$TMP/wtw" orch/inwt
mkdir -p "$W/.git/worktrees/wtw/rebase-merge"
refuse "rebase in a linked worktree" 3 "$W" --repo "$W"

# exit 2: one deletion fails, the others are still processed and every branch gets exactly one line
D="$TMP/d"; mkrepo "$D"; for b in orch/a orch/b orch/c; do git -C "$D" branch "$b" main; done
: > "$D/.git/refs/heads/orch/b.lock"
run --repo "$D"; eq "delete failure: exit 2" "$RC" 2
eq "delete failure: one E2 line" "$(printf '%s\n' "$ERR" | grep -c '^E2: ')" 1
has "failed branch is KEPT with the git reason" "$OUT" "KEPT orch/b $(tip "$D" orch/b) (delete failed: "
has "branch before it was pruned" "$OUT" "PRUNED orch/a "; has "branch after it was still processed" "$OUT" "PRUNED orch/c "
eq "failed branch: a single KEPT line, no PRUNED line for a branch that was not deleted" "$(printf '%s\n' "$OUT" | awk '$2=="orch/b"{print $1}' | tr '\n' ' ')" "KEPT "
eq "one line per branch" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 4
eq "survivors after failure" "$(branches "$D")" "main orch/b "

# tip moves between classification and deletion: kept, not an error, new tip untouched
Q="$TMP/q"; mkrepo "$Q"; git -C "$Q" branch orch/race main; git -C "$Q" branch orch/other main
git -C "$Q" checkout -q -b scratch main; commit_on "$Q" n "new work"; NEWTIP="$(git -C "$Q" rev-parse HEAD)"; git -C "$Q" checkout -q main; git -C "$Q" branch -D scratch >/dev/null
OLDTIP="$(tip "$Q" orch/race)"
RACE_REF=refs/heads/orch/race RACE_SHA="$NEWTIP" run --repo "$Q"
eq "race: exit 0" "$RC" 0
has "race: KEPT as tip moved" "$OUT" "KEPT orch/race $OLDTIP (tip moved during run)"
eq "race: moved branch untouched" "$(tip "$Q" orch/race)" "$NEWTIP"
has "race: other branch pruned" "$OUT" "PRUNED orch/other "

# tip moves at the delete call itself (after the re-read): the compare-and-swap refuses, the new work survives
Q2="$TMP/q2"; mkrepo "$Q2"; git -C "$Q2" branch orch/race main; git -C "$Q2" branch orch/other main
git -C "$Q2" checkout -q -b scratch main; commit_on "$Q2" n "new work"; NEWTIP2="$(git -C "$Q2" rev-parse HEAD)"; git -C "$Q2" checkout -q main; git -C "$Q2" branch -D scratch >/dev/null
OLDTIP2="$(tip "$Q2" orch/race)"; rm -f "$TMP/race_done"
RACE_AT=delete RACE_REF=refs/heads/orch/race RACE_SHA="$NEWTIP2" run --repo "$Q2"
eq "cas race: exit 0" "$RC" 0
eq "cas race: the only line for the branch is KEPT" "$(printf '%s\n' "$OUT" | awk '$2=="orch/race"')" "KEPT orch/race $OLDTIP2 (tip moved during run)"
eq "cas race: ref still present on the new tip" "$(tip "$Q2" orch/race)" "$NEWTIP2"
eq "cas race: new commit intact" "$(git -C "$Q2" cat-file -t "$NEWTIP2")" commit
has "cas race: other branch pruned" "$OUT" "PRUNED orch/other "

# stdout closed: the first sorted branch is deleted, its PRUNED line cannot be written, so it is restored on its
# sha and nothing after it is deleted (base sorts last)
C1="$TMP/c1"; mkrepo "$C1"; git -C "$C1" branch -m main trunk; git -C "$C1" branch orch/a trunk; git -C "$C1" branch orch/b trunk
CB="$(branches "$C1")"; CA="$(tip "$C1" orch/a)"; CBB="$(tip "$C1" orch/b)"
PATH="$TMP/bin:$PATH" "$ATOM" --repo "$C1" --base trunk >&- 2>"$TMP/err"; RC=$?
eq "closed stdout: exit 2" "$RC" 2
eq "closed stdout: one E2 line naming the branch" "$(grep -c '^E2: .*orch/a' "$TMP/err")" 1
eq "closed stdout: stderr is only that line" "$(wc -l < "$TMP/err" | tr -d ' ')" 1
eq "closed stdout: every branch present again" "$(branches "$C1")" "$CB"
eq "closed stdout: restored branch is on its original sha" "$(tip "$C1" orch/a)" "$CA"
eq "closed stdout: later branch untouched" "$(tip "$C1" orch/b)" "$CBB"
PATH="$TMP/bin:$PATH" "$ATOM" --repo "$C1" --base trunk 2>"$TMP/err" | (exec 0<&-; exit 0)
eq "dead pipe: every branch present" "$(branches "$C1")" "$CB"
eq "dead pipe: restored branch is on its original sha" "$(tip "$C1" orch/a)" "$CA"
eq "dead pipe: later branch untouched" "$(tip "$C1" orch/b)" "$CBB"
eq "dead pipe: E2 line naming the branch" "$(grep -c '^E2: .*orch/a' "$TMP/err")" 1

# odd but legal branch names: pruned exactly, neighbours with similar names unaffected
G="$TMP/g"; mkrepo "$G"
ODD=('orch/a$b' "orch/it's" 'task/semi;colon' 'task/amp&ersand' 'orch/(paren)' 'task/--delete' 'orch/-dash' 'task/ünï' 'task/a b' 'orch/#hash' 'task/a.b' 'orch/x{1}' 'task/back\slash')
for b in "${ODD[@]}"; do git -C "$G" branch "$b" main 2>/dev/null || echo "(skip invalid name: $b)"; done
git -C "$G" branch task/aXb main; mkbranch "$G" orch/unmerged_neighbour
WANT="$(git -C "$G" for-each-ref --format='%(refname:short)' refs/heads/ | grep -v -e '^main$' -e unmerged_neighbour | sort | tr '\n' '|')"
run --repo "$G" --dry-run; eq "odd names: dry-run exit 0" "$RC" 0
eq "odd names: WOULD_PRUNE set" "$(printf '%s\n' "$OUT" | awk '$1=="WOULD_PRUNE"{print $2}' | sort | tr '\n' '|')" "$WANT"
run --repo "$G"; eq "odd names: real exit 0" "$RC" 0
eq "odd names: only main and the unmerged neighbour survive" "$(branches "$G")" "main orch/unmerged_neighbour "
finish
