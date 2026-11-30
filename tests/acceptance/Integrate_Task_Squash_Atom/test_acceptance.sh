#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
SC="$VAULT/.scripts/integrate_task.sh"
LIB="$VAULT/.scripts/lib_git_flow.sh"
odump() { git --git-dir="$1" for-each-ref; }

# DoD1 + 2-commit task squashes to one single-parent commit; branch deleted; markers pinned; nothing pushed.
O="$TMP/o1.git"; R="$TMP/r1"; mk_repo "$R" "$O"
OLD="$(rp "$R" staging)"; mk_branch "$R" task/T_One a.txt new 2; TIP="$(rp "$R" task/T_One)"
printf 'keep\n' > "$R/CODEMAP.md"; SUM="$(cksum < "$R/CODEMAP.md")"; OB="$(odump "$O")"
it "$R" T_One
eq "integrate exits 0" "$RC" 0
eq "one new commit on staging" "$(git -C "$R" rev-list --count "$OLD..staging")" 1
eq "single parent" "$(git -C "$R" rev-list --parents -n1 staging | wc -w | tr -d ' ')" 2
eq "no merge commits" "$(git -C "$R" rev-list --merges --count staging)" 0
eq "staging parent is old tip" "$(rp "$R" staging~1)" "$OLD"
eq "squash tree equals task tree" "$(rp "$R" 'staging^{tree}')" "$(rp "$R" "$TIP^{tree}")"
eq "origin untouched (nothing pushed)" "$(odump "$O")" "$OB"
eq "HEAD on staging" "$(git -C "$R" symbolic-ref --short HEAD)" staging
eq "task branch deleted" "$(git -C "$R" for-each-ref refs/heads/task | wc -l | tr -d ' ')" 0
eq "subject" "$(git -C "$R" log -1 --format=%s staging)" "task(Acme): T_One"
TR="$(git -C "$R" log -1 --format=%B staging | git interpret-trailers --parse)"
has "trailer Task-Branch" "$TR" "Task-Branch: task/T_One"
has "trailer Task-Commit" "$TR" "Task-Commit: $TIP"
eq "stdout marker order" "$(printf '%s\n' "$OUT" | sed -n '1,4p' | cut -d= -f1 | paste -sd, -)" "INTEGRATE_SHA,INTEGRATE_STATE,INTEGRATE_TASK_BRANCH,RELEASE_PR"
has "state integrated" "$OUT" "INTEGRATE_STATE=integrated"
has "release PR skipped" "$OUT" "RELEASE_PR=skipped"
has "nothing pushed warning" "$OUT" "WARN: nothing pushed (local integration only; publication is a separate command)"
eq "untracked file byte-identical" "$(cksum < "$R/CODEMAP.md")" "$SUM"
eq "origin main untouched" "$(git --git-dir="$O" rev-parse main)" "$(rp "$R" origin/main)"
eq "stderr empty on success" "$ERR" ""

# DoD3 re-run idempotent: the branch recreated at the landed tip while HEAD is on main, staging not reset.
git -C "$R" branch task/T_One "$TIP"; git -C "$R" switch -q main
LANDED="$(rp "$R" staging)"; CNT="$(git -C "$R" rev-list --count staging)"
it "$R" T_One
eq "re-run exits 0" "$RC" 0
has "already-integrated" "$OUT" "INTEGRATE_STATE=already-integrated"
has "reports the landed commit" "$OUT" "INTEGRATE_SHA=$(rp "$R" --short "$LANDED")"
eq "no new commit" "$(git -C "$R" rev-list --count staging)" "$CNT"
eq "staging not moved" "$(rp "$R" staging)" "$LANDED"
eq "branch deleted on idempotent path" "$(git -C "$R" for-each-ref refs/heads/task | wc -l | tr -d ' ')" 0
eq "HEAD still on main" "$(git -C "$R" symbolic-ref --short HEAD)" main

# DoD3 reused slug with new tip integrates anew (local staging gains one commit).
mk_branch "$R" task/T_One a.txt other
it "$R" T_One
eq "reused slug exit 0" "$RC" 0
has "reused slug integrated" "$OUT" "INTEGRATE_STATE=integrated"
eq "local staging gained exactly one commit" "$(git -C "$R" rev-list --count staging)" "$((CNT + 1))"

# Network failures are irrelevant: push, fetch and ls-remote are never run (origin untouched, exit 0).
for v in push fetch ls-remote; do
  O="$TMP/o2$v.git"; R="$TMP/r2$v"; mk_repo "$R" "$O"; mk_branch "$R" task/T_Two c.txt new
  touch "$O/reject"; OB="$(odump "$O")"
  FAKE_GIT_FAIL=$v it "$R" T_Two
  eq "$v failure injected: exit 0" "$RC" 0
  has "$v failure injected: integrated" "$OUT" "INTEGRATE_STATE=integrated"
  eq "$v failure injected: origin untouched" "$(odump "$O")" "$OB"
  eq "$v failure injected: gh not called" "$(wc -l < "$GH_LOG" | tr -d ' ')" 0
done

# Dirty tracked / staged files do not block when HEAD is on the candidate; the landing leaves them untouched.
O="$TMP/o5.git"; R="$TMP/r5"; mk_repo "$R" "$O"; mk_branch "$R" task/T_Two c.txt new
printf 'x\n' >> "$R/a.txt"; printf 'n\n' > "$R/new.txt"; git -C "$R" add new.txt
CK="$(cksum "$R/a.txt" "$R/new.txt")"; ST="$(git -C "$R" status --porcelain)"; IDX="$(git -C "$R" ls-files -s | cksum)"
it "$R" T_Two
eq "modified and staged tracked files: exit 0" "$RC" 0
has "integrated" "$OUT" "INTEGRATE_STATE=integrated"
eq "files byte-identical" "$(cksum "$R/a.txt" "$R/new.txt")" "$CK"
eq "status unchanged" "$(git -C "$R" status --porcelain)" "$ST"
eq "index untouched" "$(git -C "$R" ls-files -s | cksum)" "$IDX"
# ... and the same candidate with HEAD on main is refused (Landing P3), snapshot identical.
O="$TMP/o5b.git"; R="$TMP/r5b"; mk_repo "$R" "$O"; mk_branch "$R" task/T_Two c.txt new; git -C "$R" switch -q main
B="$(snap "$R" "$O")"
it "$R" T_Two
eq "HEAD on main: exit 3" "$RC" 3
has "names git switch" "$ERR" "git switch task/T_Two"
eq "HEAD on main: empty stdout" "$OUT" ""
eq "HEAD on main: unchanged" "$(snap "$R" "$O")" "$B"

# Recovery: a landing failure (commit-tree) is exit 2 with nothing changed; the identical re-run succeeds.
git -C "$R" switch -q task/T_Two; B="$(snap "$R" "$O")"
FAKE_GIT_FAIL=commit-tree it "$R" T_Two
eq "landing failure exit 2" "$RC" 2
has "landing failure message" "$ERR" "landing step 0 failed"
eq "landing failure: nothing changed" "$(snap "$R" "$O")" "$B"
it "$R" T_Two
eq "retry exit 0" "$RC" 0
eq "exactly one commit carries the trailer" "$(git -C "$R" log --first-parent --fixed-strings --grep="Task-Commit: " --format=%H staging | wc -l | tr -d ' ')" 1

# gh is never invoked, with or without gh on PATH.
O="$TMP/o3.git"; R="$TMP/r3"; mk_repo "$R" "$O"; mk_branch "$R" task/T_Three a.txt z
FAKE_GH_FAIL=create FAKE_GH_PR=9 it "$R" T_Three
eq "gh failure env: exit 0" "$RC" 0
has "RELEASE_PR skipped" "$OUT" "RELEASE_PR=skipped"
eq "gh log empty" "$(wc -l < "$GH_LOG" | tr -d ' ')" 0
mk_branch "$R" task/T_One c.txt q
PATH="$TMP/bin:/usr/bin:/bin" it "$R" T_One
eq "gh missing exit 0" "$RC" 0
has "gh missing: RELEASE_PR skipped" "$OUT" "RELEASE_PR=skipped"
eq "gh missing: no gh warning" "$(printf '%s\n' "$OUT" | grep -c 'gh')" 0
for sub in push fetch ls-remote pull; do eq "git $sub never ran" "$(grep -cx "$sub" "$GIT_CALLS")" 0; done

# Slug lookup: orch branch used; task+orch ambiguous; nested orch ignored; a legacy chain is refused.
O="$TMP/o4.git"; R="$TMP/r4"; mk_repo "$R" "$O"
mk_branch "$R" orch/r1/T_One a.txt o
it "$R" T_One
eq "orch branch integrates" "$RC" 0
has "orch branch reported" "$OUT" "INTEGRATE_TASK_BRANCH=orch/r1/T_One"
mk_branch "$R" task/T_Two a.txt t1; git -C "$R" branch orch/r2/T_Two task/T_Two; B="$(snap "$R" "$O")"
it "$R" T_Two
eq "ambiguous exit 3" "$RC" 3
has "ambiguous message" "$ERR" "ambiguous"
eq "ambiguous unchanged" "$(snap "$R" "$O")" "$B"
git -C "$R" switch -q staging; git -C "$R" branch -D task/T_Two orch/r2/T_Two >/dev/null
git -C "$R" branch orch/a/b/T_Two staging
it "$R" T_Two
eq "nested orch not matched exit 3" "$RC" 3
has "no task branch" "$ERR" "no task branch"
git -C "$R" branch -D orch/a/b/T_Two >/dev/null
mk_branch "$R" orch/r3/T_Four c.txt first
git -C "$R" switch -q --no-track -c orch/r3/T_Two orch/r3/T_Four
printf 'second\n' > "$R/a.txt"; git -C "$R" add a.txt; git -C "$R" commit -q -m second
B="$(snap "$R" "$O")"
it "$R" T_Two
eq "stacked orch branch exit 3" "$RC" 3
has "names the chain member and the tool" "$ERR" "orch/r3/T_Four"
has "names migrate_run_chain.sh" "$ERR" "migrate_run_chain.sh"
eq "stacked orch branch: unchanged" "$(snap "$R" "$O")" "$B"

# --allow-missing-branch.
git -C "$R" switch -q staging
it "$R" T_Three --allow-missing-branch
eq "skipped-no-branch exit 0" "$RC" 0
has "skipped state" "$OUT" "INTEGRATE_STATE=skipped-no-branch"
has "sha none" "$OUT" "INTEGRATE_SHA=none"

# Persona.
B="$(snap "$R" "$O")"
(cd "$R" && /bin/bash "$S/integrate_task.sh" --task-path "$V/02_Tasks/P/T_One.md" --source-persona Architect) >"$TMP/o" 2>"$TMP/e"; RC=$?
eq "non-Executioner exit 4" "$RC" 4
eq "persona unchanged" "$(snap "$R" "$O")" "$B"

# Telemetry present (no E5 any more).
T="$(cat "$V"/04_Logs/Telemetry/*.jsonl 2>/dev/null)"
has "telemetry success" "$T" '"status":"success"'
has "telemetry error E2" "$T" '"error_class":"E2"'
has "telemetry macro" "$T" '"macro":"integrate_task"'

# DoD4 static checks (integrate_task.sh and the shared library).
NC="$(grep -hv '^[[:space:]]*#' "$SC" "$LIB")"
for w in 'git push' 'git fetch' 'ls-remote' 'pr merge' '--force' '--no-verify' '--detach' 'git merge ' 'merge-tree' 'git reset' 'git stash' 'git clean' 'git rebase' 'git pull'; do
  eq "absent: $w" "$(printf '%s\n' "$NC" | grep -Fc -- "$w")" 0
done
eq "gh never invoked in code" "$(printf '%s\n' "$NC" | grep -cE '(^|[^A-Za-z])gh ')" 0
NS="$(grep -v '^[[:space:]]*#' "$SC")"
eq "SCRIPT_DIR atom refs exact" "$(printf '%s\n' "$NS" | grep -oE 'SCRIPT_DIR/[a-z_]+\.sh' | grep -v lib_ | sort -u | paste -sd, -)" 'SCRIPT_DIR/emit_telemetry.sh,SCRIPT_DIR/persona_check.sh'
eq "sourced files exact" "$(printf '%s\n' "$NS" | grep -E '^[[:space:]]*(source |\. )' | grep -oE 'lib_[a-z_]+\.sh' | sort -u | paste -sd, -)" 'lib_epic.sh,lib_git_flow.sh'
eq "shebang" "$(head -1 "$SC")" '#!/usr/bin/env bash'
/bin/bash -n "$SC" && pass "bash -n" || fail "bash -n"

# DoD5 header: markers named, exit 5 retired.
HDR="$(sed -n '1,/^set -euo pipefail/p' "$SC")"
for k in 'INTEGRATE_SHA=' 'INTEGRATE_STATE=' 'INTEGRATE_TASK_BRANCH=' 'RELEASE_PR=' 'WARN:' 'never exits 5'; do has "header: $k" "$HDR" "$k"; done
case "$HDR" in *'5  transient'*) fail "header still documents exit 5 transient";; *) pass "header: no exit 5 transient";; esac
finish
