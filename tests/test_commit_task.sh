#!/usr/bin/env bash
# test_commit_task.sh
#
# Verification Gateway for Close_Task_Commit_Step.
# Builds throwaway git repos (default branch main and master, a bare origin, a
# feature branch) and drives .scripts/commit_task.sh against a task file whose
# Spec lists the files touched. Asserts: only listed files are committed, a
# task/<slug> branch is created on the default branch, nothing is pushed, the
# Orchestrator reports (not commits) out-of-list tracked changes, and the refusal paths.
# Git flow B: every task lands as one squash commit on its integration branch.
#
# Runs against TEMP COPIES of the atom in an isolated temp vault; every git
# repo lives under mktemp. Never touches the live vault or kit repos.
#
# Exit 0 = all assertions pass; last line `SMOKE: OK`.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="$REPO_ROOT/.scripts"

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

V="$TMP/vault"
S="$V/.scripts"
mkdir -p "$S" "$V/04_Logs/Telemetry" "$V/02_Tasks/Proj" "$TMP/outside"
cp "${COMMIT_TASK_SRC:-$SCRIPTS/commit_task.sh}" "$S/commit_task.sh"
cp "$SCRIPTS/lib_section.sh" "$SCRIPTS/lib_epic.sh" "$SCRIPTS/lib_git_flow.sh" "$SCRIPTS/persona_check.sh" "$SCRIPTS/emit_telemetry.sh" "$SCRIPTS/set_task_status.sh" "$S/"
chmod +x "$S/commit_task.sh"
printf '{\n  "persona": "Executioner",\n  "session_id": "smoke",\n  "started_at": "2026-06-14T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$V/.session_state.json"

fail() { echo "FAIL: $1" >&2; exit 1; }
eq()   { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }

TASK="$V/02_Tasks/Proj/Fix_Thing.md"
echo "outside" > "$TMP/outside/z.txt"

# Spec mirrors the real format: nested `## Spec: <Task>` header, owns-suffix
# naming an out-of-list file, an outside-repo absolute path, a not-found path,
# and marked lines in Risks / a later section that must NOT be parsed.
cat > "$TASK" <<EOF
---
project: [[Proj]]
epic: none
status: in_progress
---

# Task: Fix_Thing

## 📐 Spec
> Populated by invoke_spec_writer.
<!-- write_task_section section=spec -->

## Spec: Fix_Thing

### Summary
Touches a few files.

### Files touched
Executioner-buildable:
- [EDIT] \`a.txt\` (repo)
- [NEW] \`b.txt\` — owns: new thing; existing owner: \`d.txt\`
- [DELETE] \`c.txt\`
- [EDIT] \`$TMP/outside/z.txt\` (elsewhere)
- [EDIT] \`ghost.txt\`
- [EDIT] \`sub\` (a directory)

Note: other text.

### Risks
- [EDIT] \`d.txt\` is mentioned here but is not part of the file list.

## ✅ Validator Report
- [NEW] \`late.txt\` must not be parsed
EOF

TASK_NOBLOCK="$V/02_Tasks/Proj/No_Block.md"
printf -- '---\nproject: [[Proj]]\nepic: none\n---\n\n## 📐 Spec\n\n## Spec: No_Block\n\n### Summary\nnothing listed\n\n## Other\n' > "$TASK_NOBLOCK"

# mk_repo <dir> <default-branch> [remote]  -> clean repo with a.txt c.txt d.txt sub/s.txt
mk_repo() {
  local d="$1" br="$2" remote="${3:-}"
  mkdir -p "$d/sub"
  git init -q -b "$br" "$d"
  git -C "$d" config user.name "Test"
  git -C "$d" config user.email "test@example.com"
  printf 'a0\n' > "$d/a.txt"; printf 'c0\n' > "$d/c.txt"; printf 'd0\n' > "$d/d.txt"; printf 's0\n' > "$d/sub/s.txt"
  git -C "$d" add -A
  git -C "$d" commit -q -m init
  if [[ -n "$remote" ]]; then
    git init -q --bare -b "$br" "$remote"
    git -C "$d" remote add origin "$remote"
    git -C "$d" push -q -u origin "$br"
    git -C "$d" remote set-head origin "$br" >/dev/null
  fi
}

# dirty_listed: modify a, create b, delete c (the three listed changes)
dirty_listed() { printf 'a1\n' > "$1/a.txt"; printf 'b1\n' > "$1/b.txt"; rm -f "$1/c.txt"; }

RC=0
run_ct() { # run_ct <repo> <args...> ; sets RC, $TMP/out, $TMP/err
  local repo="$1"; shift
  RC=0
  (cd "$repo" && "$S/commit_task.sh" "$@") > "$TMP/out" 2> "$TMP/err" || RC=$?
}
CT=(--task-path "$TASK" --source-persona Executioner)

committed_files() { git -C "$1" show --name-only --format= HEAD | sort | paste -sd, -; }

# --- 1. Interactive on main with origin: task branch, only listed files, no push
R1="$TMP/r1"; O1="$TMP/o1.git"
mk_repo "$R1" main "$O1"
dirty_listed "$R1"
printf 'd1\n' > "$R1/d.txt"
printf 'junk\n' > "$R1/junk.txt"
MAIN_BEFORE="$(git -C "$R1" rev-parse main)"
REMOTE_BEFORE="$(git -C "$R1" ls-remote origin)"
run_ct "$R1" "${CT[@]}"
eq "$RC" 0 "case1 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R1" symbolic-ref --short HEAD)" "task/Fix_Thing" "case1 branch"
eq "$(committed_files "$R1")" "a.txt,b.txt,c.txt" "case1 committed files"
eq "$(git -C "$R1" diff --name-only)" "d.txt" "case1 d.txt remains modified and unstaged"
git -C "$R1" diff --cached --quiet || fail "case1 index not clean after commit"
eq "$(git -C "$R1" rev-parse main)" "$MAIN_BEFORE" "case1 main ref unchanged"
eq "$(git -C "$R1" ls-remote origin)" "$REMOTE_BEFORE" "case1 nothing pushed"
grep -qx 'COMMIT_BRANCH=task/Fix_Thing' "$TMP/out" || fail "case1 COMMIT_BRANCH marker"
grep -qx 'COMMIT_STAGED=3' "$TMP/out" || fail "case1 COMMIT_STAGED marker"
grep -qE '^COMMIT_SHA=[0-9a-f]{7,}$' "$TMP/out" || fail "case1 COMMIT_SHA marker"
grep -qx 'WARN_OUT_OF_LIST: d.txt' "$TMP/out" || fail "case1 warn for tracked d.txt"
grep -qx 'WARN_OUT_OF_LIST: junk.txt' "$TMP/out" || fail "case1 warn for untracked junk.txt"
grep -qF 'z.txt (outside-repo)' "$TMP/out" || fail "case1 outside-repo skip"
grep -qx 'SKIPPED: ghost.txt (not-found)' "$TMP/out" || fail "case1 not-found skip"
grep -qx 'SKIPPED: sub (directory)' "$TMP/out" || fail "case1 directory skip"
if grep -q 'late.txt' "$TMP/out"; then fail "case1 parsed an entry outside the Spec section"; fi
eq "$(git -C "$R1" log -1 --format=%s)" "task(Proj): Fix_Thing" "case1 commit subject"
git -C "$R1" log -1 --format=%b | grep -qF 'Closes [[Fix_Thing]] via /close_task.' || fail "case1 commit body"

# --- 2. master default, no remote: task branch created from master
R2="$TMP/r2"
mk_repo "$R2" master
dirty_listed "$R2"
MASTER_BEFORE="$(git -C "$R2" rev-parse master)"
run_ct "$R2" "${CT[@]}"
eq "$RC" 0 "case2 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R2" symbolic-ref --short HEAD)" "task/Fix_Thing" "case2 branch"
eq "$(git -C "$R2" rev-parse master)" "$MASTER_BEFORE" "case2 master unchanged"
eq "$(git -C "$R2" rev-parse 'task/Fix_Thing~1')" "$MASTER_BEFORE" "case2 branched from master"

# --- 3. non-default branch at the default tip: cut from main, feature branch untouched
R3="$TMP/r3"
mk_repo "$R3" main
git -C "$R3" switch -q -c feature/x
dirty_listed "$R3"
HEAD3="$(git -C "$R3" rev-parse HEAD)"
run_ct "$R3" "${CT[@]}"
eq "$RC" 0 "case3 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R3" symbolic-ref --short HEAD)" "task/Fix_Thing" "case3 task branch"
eq "$(git -C "$R3" rev-parse feature/x)" "$HEAD3" "case3 feature branch unchanged"
eq "$(git -C "$R3" rev-parse 'HEAD~1')" "$HEAD3" "case3 cut from main"
eq "$(committed_files "$R3")" "a.txt,b.txt,c.txt" "case3 committed files"

# --- 4. Orchestrator + out-of-list TRACKED change: not refused, left dirty, reported
R4="$TMP/r4"
mk_repo "$R4" main
dirty_listed "$R4"
printf 'd1\n' > "$R4/d.txt"
run_ct "$R4" "${CT[@]}" --run-id run-123
eq "$RC" 0 "case4 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R4" symbolic-ref --short HEAD)" "task/Fix_Thing" "case4 run id never names the branch"
eq "$(git -C "$R4" for-each-ref refs/heads/orch | wc -l | tr -d ' ')" 0 "case4 no orch branch"
eq "$(committed_files "$R4")" "a.txt,b.txt,c.txt" "case4 only the list committed"
eq "$(git -C "$R4" diff --name-only)" "d.txt" "case4 d.txt still modified and unstaged"
git -C "$R4" diff --cached --quiet || fail "case4 index not clean"
grep -qx 'IGNORED: d.txt (out-of-list, not committed)' "$TMP/out" || fail "case4 IGNORED line ($(cat "$TMP/out"))"
grep -qx 'COMMIT_BRANCH=task/Fix_Thing' "$TMP/out" || fail "case4 COMMIT_BRANCH marker"
grep -qx 'COMMIT_STAGED=3' "$TMP/out" || fail "case4 COMMIT_STAGED marker"
eq "$(git -C "$R4" rev-parse 'HEAD~1')" "$(git -C "$R4" rev-parse main)" "case4 task branch cut from main"
git -C "$R4" log -1 --format=%b | grep -qF 'Orchestrator run: run-123' || fail "case4 commit body run id"

# --- 4b. A legacy orch/<run>/<slug> branch for this task plus listed dirty files: E3, nothing changed
R4B="$TMP/r4b"
mk_repo "$R4B" main
git -C "$R4B" switch -q -c orch/run-9/Fix_Thing
printf 'c-orch\n' > "$R4B/c.txt"; git -C "$R4B" commit -q -am orch-work
git -C "$R4B" switch -q main
printf 'a1\n' > "$R4B/a.txt"
SNAP4B="$(git -C "$R4B" for-each-ref --format='%(refname) %(objectname)'; git -C "$R4B" status --porcelain)"
run_ct "$R4B" "${CT[@]}" --run-id run-9
eq "$RC" 3 "case4b exit code"
grep -q '^E3: legacy run branch orch/run-9/Fix_Thing exists for this task' "$TMP/err" || fail "case4b message ($(cat "$TMP/err"))"
eq "$(git -C "$R4B" for-each-ref --format='%(refname) %(objectname)'; git -C "$R4B" status --porcelain)" "$SNAP4B" "case4b nothing changed"

# --- 4c. Same refusal for an interactive run
run_ct "$R4B" "${CT[@]}"
eq "$RC" 3 "case4c exit code"
eq "$(git -C "$R4B" for-each-ref --format='%(refname) %(objectname)'; git -C "$R4B" status --porcelain)" "$SNAP4B" "case4c nothing changed"

# --- 4d. Pre-existing own task/<slug> with a commit while HEAD is on main: base guard E3
R4D="$TMP/r4d"
mk_repo "$R4D" main
git -C "$R4D" switch -q -c task/Fix_Thing
printf 'e-own\n' > "$R4D/e.txt"; git -C "$R4D" add -A; git -C "$R4D" commit -q -m own-work
git -C "$R4D" switch -q main
printf 'a1\n' > "$R4D/a.txt"
SNAP4D="$(git -C "$R4D" for-each-ref --format='%(refname) %(objectname)'; git -C "$R4D" status --porcelain)"
run_ct "$R4D" "${CT[@]}"
eq "$RC" 3 "case4d exit code"
grep -q 'not on the tip of its integration branch task/Fix_Thing' "$TMP/err" || fail "case4d message ($(cat "$TMP/err"))"
eq "$(git -C "$R4D" for-each-ref --format='%(refname) %(objectname)'; git -C "$R4D" status --porcelain)" "$SNAP4D" "case4d nothing changed"

# --- 4e. A hook that sweeps others' edits into the commit: reported, not hidden as IGNORED
R4E="$TMP/r4e"
mk_repo "$R4E" main
printf '#!/bin/sh\ngit add -u\n' > "$R4E/.git/hooks/pre-commit"; chmod +x "$R4E/.git/hooks/pre-commit"
printf 'a1\n' > "$R4E/a.txt"; printf 'd1\n' > "$R4E/d.txt"
run_ct "$R4E" "${CT[@]}" --run-id run-5
eq "$RC" 0 "case4e exit code (stderr: $(cat "$TMP/err"))"
eq "$(committed_files "$R4E")" "a.txt,d.txt" "case4e hook swept d.txt"
grep -qx 'WARN: swept into commit: d.txt' "$TMP/out" || fail "case4e swept warning ($(cat "$TMP/out"))"
if grep -q '^IGNORED: d.txt' "$TMP/out"; then fail "case4e swept file wrongly reported IGNORED"; fi
grep -qx 'COMMIT_STAGED=2' "$TMP/out" || fail "case4e COMMIT_STAGED counts the real commit"

# --- 5. Orchestrator + only UNTRACKED out-of-list: commits on task/<slug>
R5="$TMP/r5"
mk_repo "$R5" main
dirty_listed "$R5"
printf 'junk\n' > "$R5/junk.txt"
run_ct "$R5" "${CT[@]}" --run-id run-123
eq "$RC" 0 "case5 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R5" symbolic-ref --short HEAD)" "task/Fix_Thing" "case5 branch"
eq "$(committed_files "$R5")" "a.txt,b.txt,c.txt" "case5 committed files"
git -C "$R5" log -1 --format=%b | grep -qF 'Orchestrator run: run-123' || fail "case5 commit body run id"
[[ -f "$R5/junk.txt" ]] && git -C "$R5" ls-files --error-unmatch junk.txt >/dev/null 2>&1 && fail "case5 junk committed"
if grep -q 'WARN_OUT_OF_LIST' "$TMP/out"; then fail "case5 orchestrator mode must not print warnings"; fi

# --- 6. Re-run after case 1: no-op
HEAD1="$(git -C "$R1" rev-parse HEAD)"
run_ct "$R1" "${CT[@]}"
eq "$RC" 0 "case6 exit code (stderr: $(cat "$TMP/err"))"
grep -qx 'COMMIT_SHA=none' "$TMP/out" || fail "case6 expected COMMIT_SHA=none"
eq "$(git -C "$R1" rev-parse HEAD)" "$HEAD1" "case6 HEAD unchanged"

# --- 6b. Only an out-of-list file dirty on the default branch: no-op, no branch switch
R6="$TMP/r6"
mk_repo "$R6" main
printf 'd1\n' > "$R6/d.txt"
run_ct "$R6" "${CT[@]}"
eq "$RC" 0 "case6b exit code (stderr: $(cat "$TMP/err"))"
grep -qx 'COMMIT_BRANCH=none' "$TMP/out" || fail "case6b expected COMMIT_BRANCH=none"
eq "$(git -C "$R6" symbolic-ref --short HEAD)" "main" "case6b stayed on main"

# --- 7. Failing pre-commit hook: E2, task file untouched
R7="$TMP/r7"
mk_repo "$R7" main
dirty_listed "$R7"
printf '#!/bin/sh\necho hook-says-no >&2\nexit 1\n' > "$R7/.git/hooks/pre-commit"
chmod +x "$R7/.git/hooks/pre-commit"
SUM_BEFORE="$(cksum < "$TASK")"
run_ct "$R7" "${CT[@]}"
eq "$RC" 2 "case7 exit code"
grep -q '^E2:' "$TMP/err" || fail "case7 stderr E2 prefix"
eq "$(cksum < "$TASK")" "$SUM_BEFORE" "case7 task file checksum unchanged"

# --- 8. Out-of-list path pre-staged: refused in both modes
R8="$TMP/r8"
mk_repo "$R8" main
dirty_listed "$R8"
printf 'd1\n' > "$R8/d.txt"
git -C "$R8" add d.txt
HEAD8="$(git -C "$R8" rev-parse HEAD)"
run_ct "$R8" "${CT[@]}"
eq "$RC" 3 "case8 exit code interactive"
grep -q 'staged paths outside the spec list: d.txt' "$TMP/err" || fail "case8 stderr message ($(cat "$TMP/err"))"
run_ct "$R8" "${CT[@]}" --run-id run-9
eq "$RC" 3 "case8 exit code orchestrator"
eq "$(git -C "$R8" rev-parse HEAD)" "$HEAD8" "case8 HEAD unchanged"
eq "$(git -C "$R8" symbolic-ref --short HEAD)" "main" "case8 branch unchanged"

# --- 9. Spec without a Files touched block: E3
R9="$TMP/r9"
mk_repo "$R9" main
dirty_listed "$R9"
run_ct "$R9" --task-path "$TASK_NOBLOCK" --source-persona Executioner
eq "$RC" 3 "case9 exit code"

# --- 10. Wrong persona: E4
run_ct "$R9" --task-path "$TASK" --source-persona Architect
eq "$RC" 4 "case10 exit code"

# --- 10b. Other refusals: unknown arg, missing arg, missing task, non-repo, detached HEAD
run_ct "$R9" "${CT[@]}" --bogus
eq "$RC" 3 "case10b unknown arg"
run_ct "$R9" --task-path "$TASK"
eq "$RC" 3 "case10b missing persona arg"
run_ct "$R9" --task-path "$TMP/nope.md" --source-persona Executioner
eq "$RC" 1 "case10b missing task file"
run_ct "$TMP/outside" "${CT[@]}"
eq "$RC" 1 "case10b not a git work tree"
git -C "$R9" checkout -q --detach
run_ct "$R9" "${CT[@]}"
eq "$RC" 3 "case10b detached HEAD"

# --- 10c. Telemetry written for success and error
TELE="$V/04_Logs/Telemetry"
cat "$TELE"/*.jsonl | grep -q '"commit_task"' || fail "case10c no commit_task telemetry"
cat "$TELE"/*.jsonl | grep '"commit_task"' | grep -q '"success"' || fail "case10c no success telemetry"
cat "$TELE"/*.jsonl | grep '"commit_task"' | grep -q '"error"' || fail "case10c no error telemetry"

# --- 12. Regressions: gitignored listed file reported (ignored); `git rm` deletion committed
TASK_REG="$V/02_Tasks/Proj/Reg_Case.md"
cat > "$TASK_REG" <<EOF
---
project: [[Proj]]
epic: none
---

## Spec: Reg_Case

### Files touched
- [EDIT] \`a.txt\`
- [NEW] \`ignored.log\`
- [DELETE] \`c.txt\`
EOF
R12="$TMP/r12"
mk_repo "$R12" main
printf 'ignored.log\n' > "$R12/.gitignore"
git -C "$R12" add .gitignore
git -C "$R12" commit -q -m ignore
printf 'a1\n' > "$R12/a.txt"
printf 'log\n' > "$R12/ignored.log"
git -C "$R12" rm -q c.txt
run_ct "$R12" --task-path "$TASK_REG" --source-persona Executioner
eq "$RC" 0 "case12 exit code ($(cat "$TMP/err"))"
grep -Fxq 'SKIPPED: ignored.log (ignored)' "$TMP/out" || fail "case12 ignored not reported ($(cat "$TMP/out"))"
if grep -q 'ignored.log (clean)' "$TMP/out"; then fail "case12 ignored reported as clean"; fi
eq "$(committed_files "$R12")" "a.txt,c.txt" "case12 committed files (staged delete included)"
eq "$(git -C "$R12" status --porcelain --untracked-files=no)" "" "case12 no staged leftovers"

# --- 13. Default branch: both main and master with no origin/HEAD is ambiguous -> E3
R13="$TMP/r13"
mk_repo "$R13" master
git -C "$R13" branch main
dirty_listed "$R13"
HEAD13="$(git -C "$R13" rev-parse HEAD)"
REFS13="$(git -C "$R13" for-each-ref | paste -sd, -)"
run_ct "$R13" "${CT[@]}"
eq "$RC" 3 "case13 exit code (stderr: $(cat "$TMP/err"))"
eq "$(wc -l < "$TMP/err" | tr -d ' ')" 1 "case13 stderr is exactly one line"
grep -q '^E3: default branch ambiguous' "$TMP/err" || fail "case13 stderr message ($(cat "$TMP/err"))"
eq "$(git -C "$R13" symbolic-ref --short HEAD)" "master" "case13 still on master"
eq "$(git -C "$R13" rev-parse HEAD)" "$HEAD13" "case13 HEAD unchanged"
eq "$(git -C "$R13" for-each-ref | paste -sd, -)" "$REFS13" "case13 no ref moved or created"
git -C "$R13" diff --cached --quiet || fail "case13 index touched"

# --- 13b. Same two branches but origin/HEAD present: it decides, task branch created
R13B="$TMP/r13b"; O13B="$TMP/o13b.git"
mk_repo "$R13B" master "$O13B"
git -C "$R13B" branch main
dirty_listed "$R13B"
run_ct "$R13B" "${CT[@]}"
eq "$RC" 0 "case13b exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R13B" symbolic-ref --short HEAD)" "task/Fix_Thing" "case13b branch"
eq "$(git -C "$R13B" rev-parse 'task/Fix_Thing~1')" "$(git -C "$R13B" rev-parse master)" "case13b cut from origin/HEAD branch"

# --- 14. In-progress merge touching only listed paths: refused, not concluded as a merge commit
R14="$TMP/r14"
mk_repo "$R14" main
git -C "$R14" switch -q -c other
printf 'a-other\n' > "$R14/a.txt"
git -C "$R14" commit -q -am other
git -C "$R14" switch -q main
git -C "$R14" switch -q -c feature
printf 'd-feature\n' > "$R14/d.txt"
git -C "$R14" commit -q -am feature
git -C "$R14" merge -q --no-commit other >/dev/null 2>&1 || true
git -C "$R14" rev-parse -q --verify MERGE_HEAD >/dev/null || fail "case14 fixture: merge not in progress"
HEAD14="$(git -C "$R14" rev-parse HEAD)"
INDEX14="$(git -C "$R14" ls-files -s | cksum)"
run_ct "$R14" "${CT[@]}"
eq "$RC" 3 "case14 exit code (stderr: $(cat "$TMP/err"))"
eq "$(wc -l < "$TMP/err" | tr -d ' ')" 1 "case14 stderr is exactly one line"
grep -q '^E3: MERGE_HEAD present' "$TMP/err" || fail "case14 stderr message ($(cat "$TMP/err"))"
eq "$(git -C "$R14" rev-parse HEAD)" "$HEAD14" "case14 HEAD unchanged"
eq "$(git -C "$R14" ls-files -s | cksum)" "$INDEX14" "case14 index unchanged"
eq "$(git -C "$R14" rev-list --merges --count HEAD)" 0 "case14 no merge commit created"
git -C "$R14" rev-parse -q --verify MERGE_HEAD >/dev/null || fail "case14 MERGE_HEAD was disturbed"

# --- 14b. Other in-progress markers: each refuses before any git change
R14B="$TMP/r14b"
mk_repo "$R14B" main
dirty_listed "$R14B"
HEAD14B="$(git -C "$R14B" rev-parse HEAD)"
for m in CHERRY_PICK_HEAD REVERT_HEAD; do
  git -C "$R14B" rev-parse HEAD > "$R14B/.git/$m"
  run_ct "$R14B" "${CT[@]}"
  eq "$RC" 3 "case14b $m exit code"
  grep -q "^E3: $m present" "$TMP/err" || fail "case14b $m stderr ($(cat "$TMP/err"))"
  rm -f "$R14B/.git/$m"
done
for m in rebase-merge rebase-apply sequencer; do
  mkdir "$R14B/.git/$m"
  run_ct "$R14B" "${CT[@]}"
  eq "$RC" 3 "case14b $m exit code"
  grep -q "^E3: $m present" "$TMP/err" || fail "case14b $m stderr ($(cat "$TMP/err"))"
  rmdir "$R14B/.git/$m"
done
eq "$(git -C "$R14B" rev-parse HEAD)" "$HEAD14B" "case14b HEAD unchanged"
eq "$(git -C "$R14B" symbolic-ref --short HEAD)" "main" "case14b branch unchanged"
git -C "$R14B" diff --cached --quiet || fail "case14b index touched"
run_ct "$R14B" "${CT[@]}"
eq "$RC" 0 "case14b clean again after markers removed (stderr: $(cat "$TMP/err"))"

# ===========================================================================
# Staging integration branch + per-task Orchestrator branches (PRD crit 1-10)
# ===========================================================================
# mk_staging <dir> [remote]: repo whose `staging` is one commit ahead of main (adds
# stg.txt, no listed file); pushed with -u when a remote is given; HEAD back on main.
mk_staging() {
  local d="$1" remote="${2:-}"
  mk_repo "$d" main "$remote"
  git -C "$d" switch -q -c staging
  printf 'stg\n' > "$d/stg.txt"
  git -C "$d" add -A; git -C "$d" commit -q -m staging-work
  if [[ -n "$remote" ]]; then git -C "$d" push -q -u origin staging; fi
  git -C "$d" switch -q main
}

TASK_OTHER="$V/02_Tasks/Proj/Other_Run.md"
cat > "$TASK_OTHER" <<EOF
---
project: [[Proj]]
epic: none
---

## Spec: Other_Run

### Files touched
- [EDIT] \`d.txt\`
EOF

# snap <repo>: everything a refused run must leave identical
snap() {
  git -C "$1" for-each-ref --format='%(refname) %(objectname)'
  git -C "$1" rev-parse HEAD
  git -C "$1" symbolic-ref HEAD
  git -C "$1" ls-files -s | cksum
  git -C "$1" status --porcelain
}

# parents_of <repo> <ref>: parent shas of the commit, space separated
parents_of() { git -C "$1" rev-list --parents -n 1 "$2" | cut -d' ' -f2-; }
# assert_landed <repo> <integ> <parent> <label> [slug]: one single-parent squash with trailers, clean state
assert_landed() {
  local slug="${5:-Fix_Thing}"
  eq "$(parents_of "$1" "$2")" "$3" "$4 single parent is the previous tip"
  git -C "$1" log -1 --format=%B "$2" | grep -Eq '^Task-Commit: [0-9a-f]{40}$' || fail "$4 Task-Commit trailer"
  git -C "$1" log -1 --format=%B "$2" | grep -qx "Task-Branch: task/$slug" || fail "$4 Task-Branch trailer"
  eq "$(git -C "$1" symbolic-ref --short HEAD)" "$2" "$4 HEAD on the integration branch"
  if git -C "$1" show-ref --verify --quiet "refs/heads/task/$slug"; then fail "$4 task branch not deleted"; fi
  git -C "$1" diff --cached --quiet || fail "$4 index not clean"
}
# expect_guard <repo> <label> <ct args...>: E3 base guard, one stderr line, empty stdout, nothing changed
expect_guard() {
  local repo="$1" label="$2" before; shift 2
  before="$(snap "$repo")"
  run_ct "$repo" "$@"
  eq "$RC" 3 "$label exit code (stderr: $(cat "$TMP/err"))"
  eq "$(wc -l < "$TMP/err" | tr -d ' ')" 1 "$label one stderr line"
  grep -q '^E3: work is not on the tip of its integration branch' "$TMP/err" || fail "$label base guard message ($(cat "$TMP/err"))"
  grep -q 'git switch' "$TMP/err" || fail "$label names the remedy"
  [[ ! -s "$TMP/out" ]] || fail "$label stdout must be empty"
  eq "$(snap "$repo")" "$before" "$label nothing changed"
}

# --- crit 2a. Staging project (local staging), HEAD on main: refused; from staging: lands on staging
R2A="$TMP/n_r2a"
mk_staging "$R2A"
STG2A="$(git -C "$R2A" rev-parse staging)"; MAIN2A="$(git -C "$R2A" rev-parse main)"
dirty_listed "$R2A"
expect_guard "$R2A" "crit2a from main" "${CT[@]}"
git -C "$R2A" switch -q staging
run_ct "$R2A" "${CT[@]}"
eq "$RC" 0 "crit2a exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R2A" staging "$STG2A" "crit2a"
eq "$(git -C "$R2A" rev-parse main)" "$MAIN2A" "crit2a main unchanged"
grep -qx 'COMMIT_BRANCH=staging' "$TMP/out" || fail "crit2a COMMIT_BRANCH marker"
eq "$(committed_files "$R2A")" "a.txt,b.txt,c.txt" "crit2a committed files"

# --- crit 10a. Re-run in the crit-2a repo: no-op, nothing changes
SNAP10A="$(snap "$R2A")"
run_ct "$R2A" "${CT[@]}"
eq "$RC" 0 "crit10a exit code"
grep -qx 'COMMIT_BRANCH=none' "$TMP/out" || fail "crit10a COMMIT_BRANCH none"
grep -qx 'COMMIT_SHA=none' "$TMP/out" || fail "crit10a COMMIT_SHA none"
grep -qx 'COMMIT_STAGED=0' "$TMP/out" || fail "crit10a COMMIT_STAGED 0"
eq "$(snap "$R2A")" "$SNAP10A" "crit10a state unchanged"

# --- crit 2b. Only origin/staging exists: refused from main; from a no-track branch at it, local staging is created
R2B="$TMP/n_r2b"; O2B="$TMP/n_o2b.git"
mk_staging "$R2B" "$O2B"
git -C "$R2B" branch -D staging -q
STG2B="$(git -C "$R2B" rev-parse refs/remotes/origin/staging)"
REMOTE2B="$(git -C "$R2B" ls-remote origin)"
dirty_listed "$R2B"
expect_guard "$R2B" "crit2b from main" "${CT[@]}"
git -C "$R2B" switch -q --no-track -c nt refs/remotes/origin/staging
run_ct "$R2B" "${CT[@]}"
eq "$RC" 0 "crit2b exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R2B" staging "$STG2B" "crit2b"
eq "$(git -C "$R2B" config --get branch.staging.remote || true)" "" "crit2b no upstream remote config"
eq "$(git -C "$R2B" config --get branch.staging.merge || true)" "" "crit2b no upstream merge config"
eq "$(git -C "$R2B" ls-remote origin)" "$REMOTE2B" "crit2b remote unchanged"
grep -q '^NOTE: created staging from staging ' "$TMP/out" || fail "crit2b NOTE ($(cat "$TMP/out"))"

# --- D1 precedence. Local staging ahead of origin/staging wins
R2C="$TMP/n_r2c"; O2C="$TMP/n_o2c.git"
mk_staging "$R2C" "$O2C"
git -C "$R2C" switch -q staging
printf 'more\n' > "$R2C/stg2.txt"; git -C "$R2C" add -A; git -C "$R2C" commit -q -m staging-ahead
git -C "$R2C" switch -q main
dirty_listed "$R2C"
expect_guard "$R2C" "D1 precedence from main" "${CT[@]}"
git -C "$R2C" switch -q staging
LOCAL2C="$(git -C "$R2C" rev-parse staging)"
[[ "$LOCAL2C" != "$(git -C "$R2C" rev-parse origin/staging)" ]] || fail "D1 precedence fixture"
run_ct "$R2C" "${CT[@]}"
eq "$RC" 0 "D1 precedence exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R2C" staging "$LOCAL2C" "D1 precedence"
eq "$(git -C "$R2C" rev-parse origin/staging)" "$(git -C "$O2C" rev-parse staging)" "D1 precedence origin untouched"

# --- D1 default branch not resolved in a staging project (main and master, no origin/HEAD)
R2D="$TMP/n_r2d"
mk_staging "$R2D"
git -C "$R2D" branch master main
git -C "$R2D" switch -q master
dirty_listed "$R2D"
expect_guard "$R2D" "D1 default-not-resolved from master" "${CT[@]}"
git -C "$R2D" switch -q staging
STG2D="$(git -C "$R2D" rev-parse staging)"
run_ct "$R2D" "${CT[@]}"
eq "$RC" 0 "D1 default-not-resolved exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R2D" staging "$STG2D" "D1 default-not-resolved"

# --- crit 3. HEAD on staging lands directly
R3S="$TMP/n_r3s"
mk_staging "$R3S"
git -C "$R3S" switch -q staging
STG3="$(git -C "$R3S" rev-parse staging)"
dirty_listed "$R3S"
run_ct "$R3S" "${CT[@]}"
eq "$RC" 0 "crit3 exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R3S" staging "$STG3" "crit3"

# --- crit 4. HEAD on a feature branch in a staging project: refused; from staging it lands, feature untouched
R4S="$TMP/n_r4s"
mk_staging "$R4S"
git -C "$R4S" switch -q -c feature/x
printf 'd-feat\n' > "$R4S/d.txt"; git -C "$R4S" commit -q -am feat-work
FEAT4="$(git -C "$R4S" rev-parse feature/x)"
dirty_listed "$R4S"
expect_guard "$R4S" "crit4 from feature" "${CT[@]}"
git -C "$R4S" switch -q staging
STG4="$(git -C "$R4S" rev-parse staging)"
run_ct "$R4S" "${CT[@]}"
eq "$RC" 0 "crit4 exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R4S" staging "$STG4" "crit4"
eq "$(git -C "$R4S" rev-parse feature/x)" "$FEAT4" "crit4 feature branch unchanged"

# --- crit 5. Non-staging feature branch at the default tip: covered by case 3 above

# --- crit 6. Retired same-run stacking. No staging, a standalone task while HEAD is on task/Fix_Thing: refused
dirty_one() { printf 'a2\n' > "$1/a.txt"; }
expect_guard "$R4" "crit6 on task branch" --task-path "$TASK_OTHER" --source-persona Executioner --run-id run-123
git -C "$R4" switch -q main
run_ct "$R4" --task-path "$TASK_OTHER" --source-persona Executioner --run-id run-123
eq "$RC" 0 "crit6 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$R4" symbolic-ref --short HEAD)" "task/Other_Run" "crit6 second task branch"
eq "$(git -C "$R4" rev-parse 'task/Other_Run~1')" "$(git -C "$R4" rev-parse main)" "crit6 cut from main, not stacked"
eq "$(git -C "$R4" for-each-ref refs/heads/orch | wc -l | tr -d ' ')" 0 "crit6 no orch branch"

# --- crit 7. Ref-name conflicts: E3, one line, nothing mutated
sed 's/^epic: none$/epic: [[Epic - Sandbox]]/' "$TASK" > "$V/02_Tasks/Proj/Fix_Thing_E.md"
TASK_E="$V/02_Tasks/Proj/Fix_Thing_E.md"
R7="$TMP/n_r7"
mk_repo "$R7" main
git -C "$R7" branch epic
dirty_listed "$R7"
SNAP7="$(snap "$R7")"
run_ct "$R7" --task-path "$TASK_E" --source-persona Executioner
eq "$RC" 3 "crit7 exit code"
eq "$(wc -l < "$TMP/err" | tr -d ' ')" "1" "crit7 one stderr line ($(cat "$TMP/err"))"
grep -Eq "^E3: branch 'epic' exists and blocks 'epic/sandbox'" "$TMP/err" || fail "crit7 stderr names the blocker ($(cat "$TMP/err"))"
[[ ! -s "$TMP/out" ]] || fail "crit7 stdout must be empty"
eq "$(snap "$R7")" "$SNAP7" "crit7 nothing mutated"

R7B="$TMP/n_r7b"
mk_repo "$R7B" main
git -C "$R7B" branch task/Fix_Thing/old
dirty_listed "$R7B"
SNAP7B="$(snap "$R7B")"
run_ct "$R7B" "${CT[@]}" --run-id run-8
eq "$RC" 3 "crit7 nested exit code"
eq "$(wc -l < "$TMP/err" | tr -d ' ')" "1" "crit7 nested one stderr line"
grep -Eq '^E3:.*task/Fix_Thing/old' "$TMP/err" || fail "crit7 nested names the nested branch ($(cat "$TMP/err"))"
eq "$(snap "$R7B")" "$SNAP7B" "crit7 nested nothing mutated"

R7C="$TMP/n_r7c"
mk_repo "$R7C" main
git -C "$R7C" branch task
dirty_listed "$R7C"
SNAP7C="$(snap "$R7C")"
run_ct "$R7C" "${CT[@]}"
eq "$RC" 3 "crit7 task-prefix exit code"
grep -Eq "^E3: branch 'task' exists" "$TMP/err" || fail "crit7 task-prefix names 'task' ($(cat "$TMP/err"))"
eq "$(snap "$R7C")" "$SNAP7C" "crit7 task-prefix nothing mutated"

# --- crit 8. Staging project, --run-id: lands on staging, nothing pushed, run id never names a branch
R8="$TMP/n_r8"; O8="$TMP/n_o8.git"
mk_staging "$R8" "$O8"
STG8="$(git -C "$R8" rev-parse staging)"
REMOTE8="$(git -C "$R8" ls-remote origin)"
dirty_listed "$R8"
expect_guard "$R8" "crit8 from main" "${CT[@]}" --run-id run-s
git -C "$R8" switch -q staging
run_ct "$R8" "${CT[@]}" --run-id run-s
eq "$RC" 0 "crit8 exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R8" staging "$STG8" "crit8"
eq "$(git -C "$R8" ls-remote origin)" "$REMOTE8" "crit8 remote unchanged"
eq "$(git -C "$R8" for-each-ref refs/heads/orch | wc -l | tr -d ' ')" 0 "crit8 no orch branch"

# --- amendment 5. Same run again: lands on the previous squash
STG8B="$(git -C "$R8" rev-parse staging)"
dirty_one "$R8"
run_ct "$R8" --task-path "$TASK_REG" --source-persona Executioner --run-id run-s
eq "$RC" 0 "stack exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R8" staging "$STG8B" "stack" Reg_Case

# --- crit 10b. Orchestrator re-run with nothing dirty: no-op, no branch created
SNAP10B="$(snap "$R8")"
run_ct "$R8" "${CT[@]}" --run-id run-s2
eq "$RC" 0 "crit10b exit code"
grep -qx 'COMMIT_BRANCH=none' "$TMP/out" || fail "crit10b COMMIT_BRANCH none"
grep -qx 'COMMIT_STAGED=0' "$TMP/out" || fail "crit10b COMMIT_STAGED 0"
eq "$(snap "$R8")" "$SNAP10B" "crit10b state unchanged"

# --- amendment 5 guard. A different run id lands on the same branch, on top of the previous squash
STG8C="$(git -C "$R8" rev-parse staging)"
printf 'd2\n' > "$R8/d.txt"
run_ct "$R8" --task-path "$TASK_OTHER" --source-persona Executioner --run-id run
eq "$RC" 0 "cross-run exit code (stderr: $(cat "$TMP/err"))"
assert_landed "$R8" staging "$STG8C" "cross-run" Other_Run

# --- D1 fallback retired: others' edits no longer produce a no-switch commit; both callers get the base guard
mk_overlap() { # mk_overlap <dir>: staging also changes d.txt; main has d.txt (out-of-list) and a.txt dirty
  mk_repo "$1" main
  git -C "$1" switch -q -c staging
  printf 'd-stg\n' > "$1/d.txt"; printf 'stg\n' > "$1/stg.txt"
  git -C "$1" add -A; git -C "$1" commit -q -m staging-work
  git -C "$1" switch -q main
  printf 'd-human\n' > "$1/d.txt"; printf 'a1\n' > "$1/a.txt"
}
R9="$TMP/n_r9"
mk_overlap "$R9"
expect_guard "$R9" "fallback orchestrator" "${CT[@]}" --run-id run-f
eq "$(cat "$R9/d.txt")" "d-human" "fallback worktree d.txt intact"
eq "$(cat "$R9/a.txt")" "a1" "fallback worktree a.txt intact"

R9B="$TMP/n_r9b"
mk_overlap "$R9B"
expect_guard "$R9B" "fallback interactive" "${CT[@]}"
eq "$(cat "$R9B/d.txt")" "d-human" "fallback interactive worktree d.txt intact"

# --- Acceptance tests ride along (in_progress_at stamp + test tree)
mk_todo_task() { # mk_todo_task <Name>: status todo, no stamp, spec lists src/one.sh (EDIT) + src/two.sh (NEW)
  cat > "$V/02_Tasks/Proj/$1.md" <<EOF
---
project: [[Proj]]
epic: none
status: todo
---

# Task: $1

## Spec: $1

### Files touched
- [EDIT] \`src/one.sh\`
- [NEW] \`src/two.sh\`

### Risks
- none
EOF
}
mk_src_repo() { # mk_src_repo <dir> <branch>: mk_repo plus tracked src/one.sh
  mk_repo "$1" "$2"
  mkdir -p "$1/src"; printf 'one0\n' > "$1/src/one.sh"
  git -C "$1" add -A; git -C "$1" commit -q -m src
}
flip() { # flip <Name> <from> <to>
  (cd "$TMP" && "$S/set_task_status.sh" --task-path "$V/02_Tasks/Proj/$1.md" --from-status "$2" --to-status "$3" --source-persona Executioner) \
    || fail "flip $1 $2 -> $3"
}
fm_stamp_count() { awk '/^---$/ { c++; if (c == 2) exit; next } c == 1 && /^in_progress_at:/ { n++ } END { print n + 0 }' "$1"; }
body_of() { awk '/^---$/ { c++; next } c >= 2 { print }' "$1"; }

# S1 stamp is written once, body untouched; other transitions add none
mk_todo_task Acc_Stamp
AS="$V/02_Tasks/Proj/Acc_Stamp.md"
BODY_BEFORE="$(body_of "$AS")"
flip Acc_Stamp todo in_progress
eq "$(fm_stamp_count "$AS")" 1 "S1 exactly one in_progress_at line"
grep -Eq '^in_progress_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' "$AS" || fail "S1 stamp format"
eq "$(body_of "$AS")" "$BODY_BEFORE" "S1 body unchanged"
STAMP1="$(grep '^in_progress_at:' "$AS")"
sleep 1
flip Acc_Stamp in_progress blocked
flip Acc_Stamp blocked in_progress
eq "$(fm_stamp_count "$AS")" 1 "S1 still one stamp after re-flip"
eq "$(grep '^in_progress_at:' "$AS")" "$STAMP1" "S1 stamp unchanged by re-flip"
mk_todo_task Acc_Nostamp
flip Acc_Nostamp todo blocked
eq "$(fm_stamp_count "$V/02_Tasks/Proj/Acc_Nostamp.md")" 0 "S1 todo->blocked adds no stamp"

# T1 regression: test folder created after the flip rides along; unrelated and old files do not
mk_todo_task Acc_Tests
RT1="$TMP/t1"
mk_src_repo "$RT1" main
mkdir -p "$RT1/tests/acceptance/Old_Task"; printf 'old\n' > "$RT1/tests/acceptance/Old_Task/test_old.sh"
sleep 1
flip Acc_Tests todo in_progress
printf 'one1\n' > "$RT1/src/one.sh"; printf 'two\n' > "$RT1/src/two.sh"
mkdir -p "$RT1/tests/acceptance/Acc_Folder/fixtures"
printf 't\n' > "$RT1/tests/acceptance/Acc_Folder/test_a.sh"; printf '{}\n' > "$RT1/tests/acceptance/Acc_Folder/fixtures/f.json"
printf 'n\n' > "$RT1/notes.txt"; printf 's\n' > "$RT1/src/scratch.txt"
MAIN_T1="$(git -C "$RT1" rev-parse main)"
run_ct "$RT1" --task-path "$V/02_Tasks/Proj/Acc_Tests.md" --source-persona Executioner
eq "$RC" 0 "T1 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$RT1" symbolic-ref --short HEAD)" "task/Acc_Tests" "T1 branch"
eq "$(committed_files "$RT1")" "src/one.sh,src/two.sh,tests/acceptance/Acc_Folder/fixtures/f.json,tests/acceptance/Acc_Folder/test_a.sh" "T1 committed files"
eq "$(git -C "$RT1" rev-parse 'HEAD~1')" "$MAIN_T1" "T1 one commit"
UNTR="$(git -C "$RT1" ls-files --others --exclude-standard)"
for f in notes.txt src/scratch.txt tests/acceptance/Old_Task/test_old.sh; do
  printf '%s\n' "$UNTR" | grep -qx "$f" || fail "T1 $f must stay untracked"
done
grep -qx 'COMMIT_TESTS=2' "$TMP/out" || fail "T1 COMMIT_TESTS"
grep -q '^TESTS: 2 test file(s) added to the commit' "$TMP/out" || fail "T1 TESTS line"
grep -qx 'TEST_ADDED: tests/acceptance/Acc_Folder/test_a.sh' "$TMP/out" || fail "T1 TEST_ADDED test_a"
grep -qx 'TEST_ADDED: tests/acceptance/Acc_Folder/fixtures/f.json' "$TMP/out" || fail "T1 TEST_ADDED f.json"
for f in notes.txt src/scratch.txt tests/acceptance/Old_Task/test_old.sh; do
  grep -qx "WARN_OUT_OF_LIST: $f" "$TMP/out" || fail "T1 WARN_OUT_OF_LIST $f"
done
if grep -q 'WARN_OUT_OF_LIST: tests/acceptance/Acc_Folder' "$TMP/out"; then fail "T1 Acc_Folder reported out-of-list"; fi
eq "$(git -C "$RT1" log -1 --format=%b | grep -c 'Acceptance tests: 2 file(s)')" 1 "T1 body Acceptance tests line"

# T2 Orchestrator
mk_todo_task Acc_Orch
RT2="$TMP/t2"
mk_src_repo "$RT2" main
mkdir -p "$RT2/tests/acceptance/Old_Task"; printf 'old\n' > "$RT2/tests/acceptance/Old_Task/test_old.sh"
sleep 1
flip Acc_Orch todo in_progress
printf 'one1\n' > "$RT2/src/one.sh"; printf 'two\n' > "$RT2/src/two.sh"
mkdir -p "$RT2/tests/acceptance/Acc_Folder"; printf 't\n' > "$RT2/tests/acceptance/Acc_Folder/test_a.sh"
printf 'n\n' > "$RT2/notes.txt"
run_ct "$RT2" --task-path "$V/02_Tasks/Proj/Acc_Orch.md" --source-persona Executioner --run-id run-t
eq "$RC" 0 "T2 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$RT2" show --name-only --format= task/Acc_Orch | sort | paste -sd, -)" "src/one.sh,src/two.sh,tests/acceptance/Acc_Folder/test_a.sh" "T2 commit files"
UNTR="$(git -C "$RT2" ls-files --others --exclude-standard)"
printf '%s\n' "$UNTR" | grep -qx 'notes.txt' || fail "T2 notes.txt untracked"
printf '%s\n' "$UNTR" | grep -qx 'tests/acceptance/Old_Task/test_old.sh' || fail "T2 Old_Task untracked"

# T3 ride-along close in a staging repo, HEAD on staging: the test file lands in the squash on staging
mk_todo_task Acc_Staging
RT3="$TMP/t3"
mk_staging "$RT3"
git -C "$RT3" switch -q staging
flip Acc_Staging todo in_progress
mkdir -p "$RT3/src"; printf 'two\n' > "$RT3/src/two.sh"
mkdir -p "$RT3/tests/acceptance/Acc_Folder"; printf 't\n' > "$RT3/tests/acceptance/Acc_Folder/test_a.sh"
run_ct "$RT3" --task-path "$V/02_Tasks/Proj/Acc_Staging.md" --source-persona Executioner --run-id run-tf
eq "$RC" 0 "T3 exit code (stderr: $(cat "$TMP/err"))"
eq "$(git -C "$RT3" symbolic-ref --short HEAD)" "staging" "T3 HEAD on staging"
T3_FILES="$(git -C "$RT3" show --name-only --format= staging)"
printf '%s\n' "$T3_FILES" | grep -qx 'tests/acceptance/Acc_Folder/test_a.sh' || fail "T3 test file in landed commit"
printf '%s\n' "$T3_FILES" | grep -qx 'src/two.sh' || fail "T3 src/two.sh in landed commit"
grep -qx 'COMMIT_TESTS=1' "$TMP/out" || fail "T3 COMMIT_TESTS"

# T4 fail-safe: no stamp, nothing extra is committed and the output says why
RT4="$TMP/t4"
mk_repo "$RT4" main
dirty_listed "$RT4"
mkdir -p "$RT4/tests"; printf 'x\n' > "$RT4/tests/new_case.sh"
run_ct "$RT4" "${CT[@]}"
eq "$RC" 0 "T4 exit code (stderr: $(cat "$TMP/err"))"
if git -C "$RT4" show --name-only --format= HEAD | grep -q 'new_case.sh'; then fail "T4 new_case.sh must not be committed"; fi
grep -qx 'COMMIT_TESTS=0' "$TMP/out" || fail "T4 COMMIT_TESTS"
grep -qx 'TESTS: none added (start instant unavailable: no in_progress_at in task frontmatter)' "$TMP/out" || fail "T4 TESTS line"
git -C "$RT4" log -1 --format=%b | grep -qxF 'Acceptance tests: none added (start instant unavailable: no in_progress_at in task frontmatter).' || fail "T4 body line"

# --- 11. Static: no network/integration/history-rewriting git use in the atom
# The in-progress guard must name the rebase-merge git path; that literal is not a git verb.
CODE="$(grep -hv '^[[:space:]]*#' "$SCRIPTS/commit_task.sh" "$SCRIPTS/lib_git_flow.sh" | sed -e 's/rebase-merge//g' -e 's/merge-base//g')"
if printf '%s\n' "$CODE" | grep -Ew 'push|stash|reset|fetch'; then fail "case11 forbidden git verb in commit_task.sh or lib_git_flow.sh"; fi
if printf '%s\n' "$CODE" | grep -F 'git merge '; then fail "case11 git merge porcelain in commit_task.sh or lib_git_flow.sh"; fi
if printf '%s\n' "$CODE" | grep -F -e '--no-verify' -e 'add -A "'; then fail "case11 forbidden git flag in commit_task.sh"; fi

echo "SMOKE: OK"
