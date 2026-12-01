#!/usr/bin/env bash
# DoD 2: prunable only when fully merged into the base, or the tip sha is a Task-Commit trailer with its name as
# Task-Branch in the base history. Everything else is kept with the reason. Trailers are produced by the real gf_land.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

R="$TMP/r"; mkrepo "$R"
# merged: ancestor, and one at exactly the base tip
mkbranch "$R" orch/merged; git -C "$R" merge -q --no-ff -m "merge" orch/merged
git -C "$R" branch task/at_tip main
# squash-integrated via the real gf_land, landed on an integration branch which is then merged --no-ff into
# main so the trailered commit sits behind the second parent (not on the first-parent chain)
git -C "$R" branch integ main
mkbranch "$R" task/squashed
land "$R" task/squashed integ "Do the thing" || { bad "gf_land helper"; finish; }
LANDED="$(git -C "$R" rev-parse --short integ)"
git -C "$R" checkout -q main; git -C "$R" merge -q --no-ff -m "merge integ" integ
# the real trailer shape is what gf_land wrote
BODY="$(git -C "$R" log -1 --format=%B integ)"
has "gf_land wrote Task-Branch" "$BODY" "Task-Branch: task/squashed"
has "gf_land wrote Task-Commit" "$BODY" "Task-Commit: $(tip "$R" task/squashed)"
eq "landed commit is not on the first-parent chain of main" "$(git -C "$R" rev-list --first-parent main | grep -c "$(git -C "$R" rev-parse integ)")" 0
# unintegrated
mkbranch "$R" task/unintegrated
# reused slug: landed once, then the same name is reused with a new unlanded tip
git -C "$R" branch -f integ3 main; mkbranch "$R" task/reused2
OLD="$(tip "$R" task/reused2)"
land "$R" task/reused2 integ3 "first use" || bad "land reused2"
git -C "$R" checkout -q main; git -C "$R" merge -q --no-ff -m m3 integ3
git -C "$R" checkout -q -b tmp "$OLD"; commit_on "$R" more.txt "second use new tip"; git -C "$R" checkout -q main
git -C "$R" branch -f task/reused2 tmp; git -C "$R" branch -q -D tmp
# same tip landed under another branch name: a second branch at that tip must be kept
git -C "$R" branch task/alias "$OLD"
# fixed-string name match: dotted name landed, look-alike name at the same tip
git -C "$R" branch -f integ4 main; mkbranch "$R" task/a.b; land "$R" task/a.b integ4 "dot" || bad "land a.b"
git -C "$R" checkout -q main; git -C "$R" merge -q --no-ff -m m4 integ4
git -C "$R" branch task/aXb "$(tip "$R" task/a.b)"
# divider-like body and trailer-like prose in the landed body
git -C "$R" branch -f integ5 main; mkbranch "$R" task/divider
land "$R" task/divider integ5 "$(printf 'subject\n\n---\nafter the divider\n\nTask-Commit: 0000000000000000000000000000000000000000')" || bad "land divider"
git -C "$R" checkout -q main; git -C "$R" merge -q --no-ff -m m5 integ5
# trailer pair only in prose (not the last paragraph) for an unintegrated tip
mkbranch "$R" task/prose; PT="$(tip "$R" task/prose)"
git -C "$R" commit -q --allow-empty -m "$(printf 'note\n\nTask-Branch: task/prose\nTask-Commit: %s\n\nthis is prose after the pair, so no trailer block here' "$PT")"
# truncated sha in a real trailer must not match
mkbranch "$R" task/short; ST="$(tip "$R" task/short)"
git -C "$R" commit -q --allow-empty -m "$(printf 'x\n\nTask-Branch: task/short\nTask-Commit: %s' "${ST:0:12}")"
# trailer with a different branch name for the same tip
mkbranch "$R" task/named_other; NT="$(tip "$R" task/named_other)"
git -C "$R" commit -q --allow-empty -m "$(printf 'x\n\nTask-Branch: task/someone_else\nTask-Commit: %s' "$NT")"

# forged / copied trailer pair on the base: tree differs from the branch tip's tree, so it is not a landing
mkbranch "$R" task/forged; FT="$(tip "$R" task/forged)"
git -C "$R" commit -q --allow-empty -m "$(printf 'fake landing\n\nTask-Branch: task/forged\nTask-Commit: %s' "$FT")"
FORGED_TREE_DIFFERS="$([ "$(git -C "$R" rev-parse "$FT^{tree}")" != "$(git -C "$R" rev-parse 'HEAD^{tree}')" ] && echo yes || echo no)"
eq "forged fixture: landing tree differs from the tip tree" "$FORGED_TREE_DIFFERS" yes

before="$(git -C "$R" for-each-ref --format='%(refname:short)' refs/heads | wc -l | tr -d ' ')"
run --repo "$R" --dry-run; eq "exit 0" "$RC" 0
want() { has "$1" "$OUT" "$2"; }
want "ancestor merged" "WOULD_PRUNE orch/merged $(tip "$R" orch/merged) (merged into main)"
want "branch at the base tip" "WOULD_PRUNE task/at_tip $(tip "$R" task/at_tip) (merged into main)"
want "squash-integrated, behind second parent" "WOULD_PRUNE task/squashed $(tip "$R" task/squashed) (squash-integrated into main as $LANDED)"
want "dotted name squash" "WOULD_PRUNE task/a.b $(tip "$R" task/a.b) (squash-integrated into main as"
want "divider-like body still found" "WOULD_PRUNE task/divider $(tip "$R" task/divider) (squash-integrated into main as"
want "forged trailer pair with a different tree kept" "KEPT task/forged $(tip "$R" task/forged) (not integrated into main)"
want "unintegrated kept" "KEPT task/unintegrated $(tip "$R" task/unintegrated) (not integrated into main)"
want "reused slug with new tip kept" "KEPT task/reused2 $(tip "$R" task/reused2) (not integrated into main)"
want "same tip under another name kept (look-alike)" "KEPT task/aXb $(tip "$R" task/aXb) (not integrated into main)"
want "quoted pair in prose kept" "KEPT task/prose $(tip "$R" task/prose) (not integrated into main)"
want "truncated sha kept" "KEPT task/short $(tip "$R" task/short) (not integrated into main)"
want "trailer naming another branch kept" "KEPT task/named_other $(tip "$R" task/named_other) (not integrated into main)"
# task/alias sits at the old tip OLD which was landed as task/reused2, so a different name: must be kept
want "alias name differs from Task-Branch" "KEPT task/alias $OLD (not integrated into main)"

# real run deletes exactly the prunable ones, and the printed sha restores them
PRUNABLE="$(printf '%s\n' "$OUT" | awk '$1=="WOULD_PRUNE"{print $2}' | sort | tr '\n' ' ')"
KEEPERS="$(printf '%s\n' "$OUT" | awk '$1=="KEPT"{print $2}' | sort | tr '\n' ' ')"
run --repo "$R"; eq "real run exit 0" "$RC" 0
eq "real run deletes exactly the WOULD_PRUNE set" "$(printf '%s\n' "$OUT" | awk '$1=="PRUNED"{print $2}' | sort | tr '\n' ' ')" "$PRUNABLE"
eq "remaining branches are exactly the KEPT set" "$(git -C "$R" for-each-ref --format='%(refname:short)' refs/heads | sort | tr '\n' ' ')" "$KEEPERS"
S1="$(printf '%s\n' "$OUT" | awk '$2=="task/squashed"{print $3}')"
git -C "$R" branch task/squashed "$S1" 2>/dev/null; eq "restore sha re-creates the branch at the same tip" "$(git -C "$R" rev-parse refs/heads/task/squashed)" "$S1"
run --repo "$R" --dry-run
eq "after restore, only the restored branch is prunable again" "$(printf '%s\n' "$OUT" | awk '$1=="WOULD_PRUNE"{print $2}' | tr '\n' ' ')" "task/squashed "
finish
