#!/usr/bin/env bash
# test_integrate_task.sh
#
# Gateway tests for .scripts/integrate_task.sh (PRD Staging_Integration_PRD crit 11-34,
# plus crit 42 at atom level), updated for Git flow B: the atom is local-only and
# idempotent (no push, fetch, ls-remote, gh or Release PR). Self-contained and
# network-free: temp repos, local bare origins and a fake gh on an isolated PATH that
# must never be called. No skip env: it is fast and needs only git and jq.
# Green means exit 0, no FAIL: line, last line SMOKE: OK.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="$REPO_ROOT/.scripts"

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR TITAN_SESSION_ID TELEMETRY_DIR \
      FAKE_GH_FAIL FAKE_GH_PR FAKE_GH_AUTH_RC FAKE_GIT_FAIL GH_REPO
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
eq()   { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }
pass() { echo "ok: $1"; }

REAL_GIT="$(command -v git)"
REAL_JQ="$(command -v jq || true)"
[[ -n "$REAL_JQ" ]] || fail "jq is required"

V="$TMP/vault"
S="$V/.scripts"
mkdir -p "$S" "$V/04_Logs/Telemetry" "$V/02_Tasks/Proj" "$TMP/bin" "$TMP/fake"
for f in integrate_task.sh commit_task.sh lib_section.sh lib_epic.sh lib_git_flow.sh persona_check.sh emit_telemetry.sh panel_guard.sh; do
  cp "$SCRIPTS/$f" "$S/"
done
write_persona() {
  printf '{\n  "persona": "%s",\n  "session_id": "smoke",\n  "started_at": "2026-06-14T00:00:00Z",\n  "agent_surface": "test"\n}\n' "$1" > "$V/.session_state.json"
}
write_persona Executioner

export GIT_CALLS="$TMP/git_calls.log"
: > "$GIT_CALLS"
cat > "$TMP/bin/git" <<EOF
#!/bin/bash
printf '%s\\n' "\${1:-}" >> "\${GIT_CALLS:-/dev/null}"
if [ -n "\${FAKE_GIT_FAIL:-}" ] && [ "\${1:-}" = "\$FAKE_GIT_FAIL" ]; then
  echo "fatal: simulated \$1 failure" >&2
  exit 128
fi
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$TMP/bin/git"
ln -s "$REAL_JQ" "$TMP/bin/jq"

cat > "$TMP/fake/gh" <<'EOF'
#!/bin/bash
echo "$*" >> "$GH_LOG"
prev=""
for a in "$@"; do
  if [ "$prev" = "--body-file" ]; then cp "$a" "$GH_LOG.body"; fi
  prev="$a"
done
if [ "${1:-}" = auth ]; then exit "${FAKE_GH_AUTH_RC:-0}"; fi
if [ "${1:-}" = pr ]; then
  if [ "${FAKE_GH_FAIL:-}" = "${2:-}" ]; then echo "simulated gh pr $2 failure" >&2; exit 1; fi
  if [ "${2:-}" = list ] && [ -n "${FAKE_GH_PR:-}" ]; then echo "$FAKE_GH_PR"; fi
fi
exit 0
EOF
chmod +x "$TMP/fake/gh"

BASE_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
NOGH_PATH="$TMP/bin:$BASE_PATH"
export PATH="$TMP/fake:$NOGH_PATH"
export GH_LOG="$TMP/gh.log"
: > "$GH_LOG"
eq "$(command -v gh)" "$TMP/fake/gh" "gh resolves to the fake"
if PATH="$NOGH_PATH" command -v gh >/dev/null 2>&1; then
  fail "a real gh is reachable without the fake dir; the gh-missing case is impossible on this machine"
fi

# --- harness ---------------------------------------------------------------
RC=0
run_it() { # run_it <repo> <args...> ; sets RC, $TMP/out, $TMP/err
  local repo="$1"; shift
  : > "$GH_LOG"; rm -f "$GH_LOG.body"
  RC=0
  (cd "$repo" && /bin/bash "$S/integrate_task.sh" "$@") > "$TMP/out" 2> "$TMP/err" || RC=$?
  cat "$GH_LOG" >> "$TMP/gh_all.log"
}
TP() { printf '%s' "$V/02_Tasks/Proj/$1.md"; }
run_ok() { run_it "$1" --task-path "$(TP "$2")" --source-persona Executioner "${@:3}"; }
has()     { grep -qxF -- "$1" "$TMP/out" || fail "stdout lacks line '$1' ($(tr '\n' '|' < "$TMP/out"); stderr: $(cat "$TMP/err"))"; }
err_has() { grep -qF -- "$1" "$TMP/err" || fail "stderr lacks '$1' ($(cat "$TMP/err"))"; }
log_has() { grep -qF -- "$1" "$GH_LOG" || fail "gh log lacks '$1' ($(cat "$GH_LOG"))"; }
one_err() { # one_err <rc> <label>
  eq "$RC" "$1" "$2: exit code"
  eq "$(wc -l < "$TMP/err" | tr -d ' ')" "1" "$2: exactly one stderr line"
  grep -q "^E$1:" "$TMP/err" || fail "$2: stderr not E$1: ($(cat "$TMP/err"))"
  [[ ! -s "$TMP/out" ]] || fail "$2: stdout must be empty on failure"
}
ok0() { eq "$RC" "0" "$1: exit code ($(cat "$TMP/err"))"; }

: > "$TMP/gh_all.log"
: > "$TMP/mains"

for t in Task_A Task_B Task_C Task_X; do
  f="a.txt"; [[ "$t" == "Task_B" ]] && f="b.txt"; [[ "$t" == "Task_X" ]] && f="new.txt"
  printf -- '---\nproject: [[Proj]]\nepic: none\nstatus: in_progress\n---\n\n# Task: %s\n\n## Spec: %s\n\n### Files touched\n- [EDIT] `%s`\n' "$t" "$t" "$f" > "$V/02_Tasks/Proj/$t.md"
done

ident() { git -C "$1" config user.name Test; git -C "$1" config user.email test@example.com; }

mk_origin_repo() { # <dir> <origin>
  local d="$1" o="$2"
  mkdir -p "$d"
  git init -q -b main "$d"; ident "$d"
  printf 'l1\nl2\nl3\n' > "$d/a.txt"; printf 'b0\n' > "$d/b.txt"
  git -C "$d" add -A; git -C "$d" commit -q -m init
  git init -q --bare -b main "$o"
  printf '#!/bin/sh\n[ -e reject ] && exit 1\nexit 0\n' > "$o/hooks/pre-receive"
  chmod +x "$o/hooks/pre-receive"
  git -C "$d" remote add origin "$o"
  git -C "$d" push -q -u origin main
  git -C "$d" remote set-head origin main >/dev/null
  git -C "$d" switch -q -c staging
  printf 's\n' > "$d/stg.txt"; git -C "$d" add -A; git -C "$d" commit -q -m "stg base"
  git -C "$d" push -q -u origin staging
  git -C "$d" switch -q main
  printf '%s %s\n' "$o" "$(git --git-dir="$o" rev-parse refs/heads/main)" >> "$TMP/mains"
}
setup() { # setup <name> -> D, O
  D="$TMP/$1/repo"; O="$TMP/$1/origin.git"; mkdir -p "$TMP/$1"
  mk_origin_repo "$D" "$O"
}
mk_task_branch() { # <repo> <branch> <file> <content> [2]
  local d="$1"
  git -C "$d" switch -q --no-track -c "$2" staging
  printf '%b' "$4" > "$d/$3"; git -C "$d" add -A; git -C "$d" commit -q -m "work 1"
  if [[ "${5:-1}" == "2" ]]; then printf 'more\n' >> "$d/$3"; git -C "$d" add -A; git -C "$d" commit -q -m "work 2"; fi
}
mk_clone() { # <origin> <dir>
  git clone -q "$1" "$2"; ident "$2"; git -C "$2" switch -q staging
}
clone_push() { # <origin> <dir> <file> <content> ; commits on staging and pushes
  mk_clone "$1" "$2"
  printf '%b' "$4" > "$2/$3"; git -C "$2" add -A; git -C "$2" commit -q -m "x change"
  git -C "$2" push -q origin staging
}
snap() { # <repo> <origin>
  git -C "$1" for-each-ref --format='%(refname) %(objectname)' refs/heads
  git -C "$1" rev-parse HEAD
  git -C "$1" symbolic-ref -q HEAD || echo detached
  git -C "$1" ls-files -s | cksum
  git -C "$1" status --porcelain
  git --git-dir="$2" for-each-ref
}
ostg() { git --git-dir="$O" rev-parse refs/heads/staging; }

# --- crit 11-13 (local land of a leftover task branch, HEAD on it) ----------------
setup c11
mk_task_branch "$D" task/Task_A a.txt 'l1\nA1\nl3\n' 2
OLD="$(git -C "$D" rev-parse staging)"; TIP_A="$(git -C "$D" rev-parse task/Task_A)"
ORIGIN_STG="$(ostg)"
run_ok "$D" Task_A
ok0 "crit 11"
eq "$(git -C "$D" rev-list --count "$OLD..staging")" "1" "crit 11: one new commit"
eq "$(git -C "$D" rev-list --parents -n1 staging | wc -w | tr -d ' ')" "2" "crit 11: single parent"
eq "$(git -C "$D" rev-parse "staging^{tree}")" "$(git -C "$D" rev-parse "$TIP_A^{tree}")" "crit 11: staging tree = task tip tree"
[[ "$(git -C "$D" rev-parse staging)" != "$OLD" ]] || fail "crit 11: staging did not move"
eq "$(git -C "$D" rev-list --merges --count staging)" "0" "crit 11: no merge commits"
pass "crit 11"

eq "$(git -C "$D" log -1 --format=%s staging)" "task(Proj): Task_A" "crit 12: subject"
git -C "$D" log -1 --format=%B staging | grep -qxF "Closes [[Task_A]]" || fail "crit 12: Closes line"
TRL="$(git -C "$D" log -1 --format=%B staging | git interpret-trailers --parse)"
grep -qxF "Task-Branch: task/Task_A" <<< "$TRL" || fail "crit 12: Task-Branch trailer"
grep -qxF "Task-Commit: $TIP_A" <<< "$TRL" || fail "crit 12: Task-Commit trailer"
pass "crit 12"

NEW="$(git -C "$D" rev-parse staging)"
eq "$(ostg)" "$ORIGIN_STG" "crit 13: origin staging unchanged (nothing pushed)"
eq "$(git -C "$D" rev-parse refs/remotes/origin/staging)" "$ORIGIN_STG" "crit 13: tracking ref unchanged"
git -C "$D" rev-parse -q --verify refs/heads/task/Task_A >/dev/null 2>&1 && fail "crit 13: task branch not deleted"
eq "$(git -C "$D" symbolic-ref --short HEAD)" "staging" "crit 13: HEAD on staging"
has "INTEGRATE_STATE=integrated"; has "INTEGRATE_TASK_BRANCH=task/Task_A"
has "INTEGRATE_SHA=$(git -C "$D" rev-parse --short staging)"
eq "$(head -n 1 "$TMP/out" | cut -c1-14)" "INTEGRATE_SHA=" "crit 13: marker order (first)"
eq "$(sed -n 2p "$TMP/out")" "INTEGRATE_STATE=integrated" "crit 13: marker order (second)"
eq "$(sed -n 3p "$TMP/out")" "INTEGRATE_TASK_BRANCH=task/Task_A" "crit 13: marker order (third)"
eq "$(sed -n 4p "$TMP/out")" "RELEASE_PR=skipped" "crit 13: marker order (fourth)"
has "WARN: nothing pushed (local integration only; publication is a separate command)"
pass "crit 13"

# --- crit 14 (revert in a copy of the local repo) ---------------------------------
A_SHA="$NEW"
mk_task_branch "$D" task/Task_B b.txt 'b-new\n'
run_ok "$D" Task_B
ok0 "crit 14 integrate B"
cp -R "$D" "$TMP/c14copy"
git -C "$TMP/c14copy" revert --no-edit "$A_SHA" >/dev/null 2>&1 || fail "crit 14: revert of A needs no -m / conflicts"
eq "$(git -C "$TMP/c14copy" diff --name-only HEAD~1 HEAD)" "a.txt" "crit 14: revert touches only a.txt"
eq "$(cat "$TMP/c14copy/a.txt")" "$(printf 'l1\nl2\nl3')" "crit 14: a.txt back to pre-A"
eq "$(cat "$TMP/c14copy/b.txt")" "b-new" "crit 14: b.txt keeps B"
pass "crit 14"

# --- crit 15: origin ahead is irrelevant; the land is local ------------------------
setup c15
clone_push "$O" "$TMP/c15clone" x.txt 'x\n'
ORIGIN_BEFORE="$(git --git-dir="$O" for-each-ref)"
LOCAL_STG="$(git -C "$D" rev-parse staging)"
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
run_ok "$D" Task_A
ok0 "crit 15"
eq "$(git -C "$D" rev-parse staging~1)" "$LOCAL_STG" "crit 15: parent is the local staging tip"
eq "$(git -C "$D" rev-list --merges --count staging)" "0" "crit 15: no merges"
eq "$(git --git-dir="$O" for-each-ref)" "$ORIGIN_BEFORE" "crit 15: origin untouched"
pass "crit 15"

# --- crit 16: base checks (Landing P4) ---------------------------------------------
setup c16
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
git -C "$D" switch -q staging; printf 'l\n' > "$D/l.txt"; git -C "$D" add -A; git -C "$D" commit -q -m "local only"
git -C "$D" switch -q task/Task_A
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
one_err 3 "crit 16 cut before a local-only staging commit"; err_has "is not based on the tip of staging"
eq "$(snap "$D" "$O")" "$B4" "crit 16 behind: snap"
setup c16b
git -C "$D" switch -q staging; printf 'l\n' > "$D/l.txt"; git -C "$D" add -A; git -C "$D" commit -q -m "local only"
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
LOCAL_ONLY="$(git -C "$D" rev-parse staging)"
run_ok "$D" Task_A
ok0 "crit 16 cut after a local-only staging commit"; has "INTEGRATE_STATE=integrated"
eq "$(git -C "$D" rev-parse staging~1)" "$LOCAL_ONLY" "crit 16: lands on the local-only commit"
[[ "$(git -C "$D" rev-parse staging)" != "$(ostg)" ]] || fail "crit 16: local staging must be ahead of origin"
pass "crit 16"

# --- crit 17: staging moved after the cut (was a squash conflict, now Landing P4) ---
setup c17
mk_task_branch "$D" task/Task_A a.txt 'T1\nl2\nl3\n'
git -C "$D" switch -q staging; printf 'C1\nl2\nl3\n' > "$D/a.txt"; git -C "$D" commit -q -am "moved"
git -C "$D" switch -q task/Task_A
TIP_BEFORE="$(git -C "$D" rev-parse task/Task_A)"
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
one_err 3 "crit 17"; err_has "not based on the tip of staging"
eq "$(snap "$D" "$O")" "$B4" "crit 17: snap"
eq "$(git -C "$D" rev-parse task/Task_A)" "$TIP_BEFORE" "crit 17: task tip unchanged"
pass "crit 17"

# --- crit 18 + preconditions -----------------------------------------------------
setup c18a
git -C "$D" switch -q -c task/Task_A main
printf 'l1\nA\nl3\n' > "$D/a.txt"; git -C "$D" add -A; git -C "$D" commit -q -m w
git -C "$D" branch -D staging >/dev/null; git -C "$D" update-ref -d refs/remotes/origin/staging
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
ok0 "crit 18 no staging: own branch"
has "INTEGRATE_STATE=already-integrated"; has "INTEGRATE_TASK_BRANCH=task/Task_A"
has "INTEGRATE_SHA=$(git -C "$D" rev-parse --short task/Task_A)"
eq "$(snap "$D" "$O")" "$B4" "crit 18 no staging: snap"

setup c18b
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
one_err 3 "crit 18 missing branch"; err_has "no task branch for Task_A"
eq "$(snap "$D" "$O")" "$B4" "crit 18 missing branch: snap"
git -C "$D" remote set-url origin "$TMP/nope.git"
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A --allow-missing-branch
ok0 "crit 18 allow-missing"
has "INTEGRATE_SHA=none"; has "INTEGRATE_STATE=skipped-no-branch"; has "INTEGRATE_TASK_BRANCH=none"
has "RELEASE_PR=skipped"; has "WARN: no task branch for Task_A; nothing to integrate"
eq "$(snap "$D" "$O")" "$B4" "crit 18 allow-missing: snap"

setup c18e
printf -- '---\nproject: [[Proj]]\nstatus: in_progress\n---\n\n# Task: No_Epic\n' > "$V/02_Tasks/Proj/No_Epic.md"
run_ok "$D" No_Epic
one_err 3 "crit 18 epic field missing"; err_has "epic field missing"
pass "crit 18"

setup pre
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
git -C "$D" switch -q --detach
B4="$(snap "$D" "$O")"; run_ok "$D" Task_A
one_err 3 "detached HEAD"; err_has "detached"; eq "$(snap "$D" "$O")" "$B4" "detached: snap"
git -C "$D" switch -q task/Task_A
git -C "$D" rev-parse HEAD > "$D/.git/MERGE_HEAD"
B4="$(snap "$D" "$O")"; run_ok "$D" Task_A
one_err 3 "MERGE_HEAD"; err_has "MERGE_HEAD"; eq "$(snap "$D" "$O")" "$B4" "MERGE_HEAD: snap"
rm -f "$D/.git/MERGE_HEAD"
git -C "$D" worktree add -q "$TMP/wt" staging
B4="$(snap "$D" "$O")"; run_ok "$D" Task_A
one_err 3 "staging worktree"; err_has "$TMP/wt"; eq "$(snap "$D" "$O")" "$B4" "worktree: snap"
git -C "$D" worktree remove --force "$TMP/wt"
B4="$(snap "$D" "$O")"
run_it "$D" --task-path "$(TP Task_A)" --source-persona Executioner --bogus
one_err 3 "unknown arg"
run_it "$D" --task-path "$(TP Task_A)"
one_err 3 "missing persona"
run_it "$D" --task-path
one_err 3 "value flag without value"
run_it "$D" --task-path "$V/02_Tasks/Proj/Nope.md" --source-persona Executioner
one_err 1 "missing task file"
mkdir -p "$TMP/nonrepo"
run_ok "$TMP/nonrepo" Task_A
one_err 1 "non-repo cwd"
eq "$(snap "$D" "$O")" "$B4" "preconditions: snap"
pass "preconditions"

# --- crit 19 ---------------------------------------------------------------------
B4="$(snap "$D" "$O")"
run_it "$D" --task-path "$(TP Task_A)" --source-persona Architect
one_err 4 "crit 19 arg"
write_persona Architect
run_ok "$D" Task_A
one_err 4 "crit 19 session"; err_has "mismatch"
write_persona Executioner
eq "$(snap "$D" "$O")" "$B4" "crit 19: snap"
pass "crit 19"

# --- crit 20-22: ref-only landing, no dirty-tree check, worktree untouched ----------
setup c20
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
printf 'dirty\n' >> "$D/b.txt"
printf 'n\n' > "$D/new.txt"; git -C "$D" add new.txt
printf 'codemap\n' > "$D/CODEMAP.md"; printf 'junk\n' > "$D/junk.txt"
CK1="$(cksum "$D/b.txt" "$D/new.txt" "$D/CODEMAP.md" "$D/junk.txt")"
ST1="$(git -C "$D" status --porcelain)"; IDX1="$(git -C "$D" ls-files -s | cksum)"
run_ok "$D" Task_A
ok0 "modified and staged tracked files, HEAD on the candidate"
has "INTEGRATE_STATE=integrated"
eq "$(cksum "$D/b.txt" "$D/new.txt" "$D/CODEMAP.md" "$D/junk.txt")" "$CK1" "crit 20-22: files byte-identical"
eq "$(git -C "$D" status --porcelain)" "$ST1" "crit 20-22: status unchanged by the landing"
eq "$(git -C "$D" ls-files -s | cksum)" "$IDX1" "crit 20-22: index untouched"
eq "$(git -C "$D" symbolic-ref --short HEAD)" "staging" "crit 20-22: HEAD on staging"

setup c20b
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
git -C "$D" switch -q main
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
one_err 3 "HEAD on main (Landing P3)"; err_has "HEAD is not on task/Task_A"; err_has "git switch task/Task_A"
eq "$(snap "$D" "$O")" "$B4" "crit 20-22 P3: snap"
pass "crit 20-22"

# --- crit 23 / 24 / 26: no network, whatever the origin looks like -----------------
origin_never_used() { # <setup-name> <prepare-cmd...>: integrate exits 0, origin refs unchanged
  local name="$1"; shift
  setup "$name"
  mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
  "$@"
  local ob; ob="$(git --git-dir="$O" for-each-ref)"
  run_ok "$D" Task_A
  ok0 "$name"; has "INTEGRATE_STATE=integrated"
  eq "$(git --git-dir="$O" for-each-ref)" "$ob" "$name: origin refs unchanged"
  git -C "$D" rev-parse -q --verify refs/heads/task/Task_A >/dev/null 2>&1 && fail "$name: branch kept"
  return 0
}
prep_reject() { touch "$O/reject"; }
prep_url() { git -C "$D" remote set-url origin "$TMP/nope.git"; }
prep_noorigin() { git -C "$D" remote remove origin; }
prep_nostaging() { git --git-dir="$O" update-ref -d refs/heads/staging; }
origin_never_used c23 prep_reject
origin_never_used c24a prep_url
origin_never_used c24b prep_noorigin
origin_never_used c24c prep_nostaging
for sub in fetch ls-remote push pull; do
  FAKE_GIT_FAIL=$sub origin_never_used "c24-$sub" true
done
pass "crit 23 / 24"

setup c26
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
TIP_A="$(git -C "$D" rev-parse task/Task_A)"
run_ok "$D" Task_A
ok0 "crit 26 first run"
run_ok "$D" Task_A
ok0 "crit 26 re-run"; has "INTEGRATE_STATE=already-integrated"
eq "$(git -C "$D" log --first-parent --fixed-strings --grep="Task-Commit: $TIP_A" --format=%H staging | wc -l | tr -d ' ')" "1" "crit 26: exactly one squash"
git -C "$D" rev-parse -q --verify refs/heads/task/Task_A >/dev/null 2>&1 && fail "crit 26: branch not deleted"
pass "crit 26"

# --- crit 25 / 33 / DoD 3: gh is never invoked; idempotency without a branch ----------
setup c25
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
TIP_A="$(git -C "$D" rev-parse task/Task_A)"
run_ok "$D" Task_A
ok0 "crit 25a"
has "RELEASE_PR=skipped"; has "INTEGRATE_STATE=integrated"
[[ ! -s "$GH_LOG" ]] || fail "crit 25a: gh must not run"
POST="$(git -C "$D" rev-parse staging)"; CNT="$(git -C "$D" rev-list --count staging)"
pass "crit 25a"

git -C "$D" branch task/Task_A "$TIP_A"; git -C "$D" switch -q main
run_ok "$D" Task_A
ok0 "crit 25b"
has "INTEGRATE_STATE=already-integrated"
has "INTEGRATE_SHA=$(git -C "$D" rev-parse --short "$POST")"
eq "$(git -C "$D" rev-list --count staging)" "$CNT" "crit 25b: no new commit"
eq "$(git -C "$D" rev-parse staging)" "$POST" "crit 25b: staging unchanged"
eq "$(git -C "$D" symbolic-ref --short HEAD)" "main" "crit 25b: HEAD still on main"
git -C "$D" rev-parse -q --verify refs/heads/task/Task_A >/dev/null 2>&1 && fail "crit 25b: branch kept"
[[ ! -s "$GH_LOG" ]] || fail "crit 25b: gh must not run"
pass "crit 25b"

git -C "$D" switch -q staging
git -C "$D" switch -q --no-track -c task/Task_A staging
printf 'l1\nA2\nl3\n' > "$D/a.txt"; git -C "$D" add -A; git -C "$D" commit -q -m "again"
run_ok "$D" Task_A
ok0 "crit 25c"; has "INTEGRATE_STATE=integrated"
eq "$(git -C "$D" rev-list --count staging)" "$((CNT + 1))" "crit 25c: reused slug integrates as a new commit"
pass "crit 25c"

setup c25b2
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
TIP_A="$(git -C "$D" rev-parse task/Task_A)"
run_ok "$D" Task_A; ok0 "25b2 integrate A"
A_NEW="$(git -C "$D" rev-parse staging)"
mk_task_branch "$D" task/Task_B b.txt 'b-new\n'
run_ok "$D" Task_B; ok0 "25b2 integrate B"
B_NEW="$(git -C "$D" rev-parse staging)"
eq "$(git -C "$D" rev-parse staging~1)" "$A_NEW" "25b2: A' is B'~1"
git -C "$D" log -1 --format=%B staging | grep -qF "Task-Commit: $TIP_A" && fail "25b2: B message must not carry A trailer"
CNT="$(git -C "$D" rev-list --count staging)"
git -C "$D" branch task/Task_A "$TIP_A"; git -C "$D" switch -q main
run_ok "$D" Task_A
ok0 "crit 25b2"
has "INTEGRATE_STATE=already-integrated"; has "INTEGRATE_SHA=$(git -C "$D" rev-parse --short "$A_NEW")"
eq "$(git -C "$D" rev-list --count staging)" "$CNT" "25b2: no new commit"
eq "$(git -C "$D" rev-parse staging)" "$B_NEW" "25b2: staging unchanged"
eq "$(git -C "$D" symbolic-ref --short HEAD)" "main" "25b2: HEAD still on main"
git -C "$D" rev-parse -q --verify refs/heads/task/Task_A >/dev/null 2>&1 && fail "25b2: branch kept"
pass "crit 25 / 33"

# --- gh never invoked, with or without gh on PATH (crit 30 / 31 / 32 retired) ---------
setup c32a
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
FAKE_GH_PR=7 run_ok "$D" Task_A
ok0 "crit 32 gh on PATH"; has "RELEASE_PR=skipped"
[[ ! -s "$GH_LOG" ]] || fail "crit 32: gh must not run"
setup c32b
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
PATH="$NOGH_PATH" run_ok "$D" Task_A
ok0 "crit 32 no gh"; has "RELEASE_PR=skipped"
if grep -q 'gh' "$TMP/out"; then fail "crit 32: no gh warning expected ($(cat "$TMP/out"))"; fi
pass "crit 32"

# --- D3 (landing precondition P3) -> switch -> integrates ------------------------------
setup d3
mk_task_branch "$D" task/Task_X new.txt 'task\n'
git -C "$D" switch -q main
B4="$(snap "$D" "$O")"
run_ok "$D" Task_X
one_err 3 "D3 HEAD on main"; err_has "git switch task/Task_X"
eq "$(snap "$D" "$O")" "$B4" "D3: snap"
git -C "$D" switch -q task/Task_X
run_ok "$D" Task_X
ok0 "D3 after the switch"; has "INTEGRATE_STATE=integrated"
git -C "$D" rev-parse -q --verify refs/heads/task/Task_X >/dev/null 2>&1 && fail "D3: branch kept"
pass "D3"

# --- landing failure LF0 -> exit 2, identical re-run finishes (E2 telemetry) -------------
setup lf0
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
B4="$(snap "$D" "$O")"
FAKE_GIT_FAIL=commit-tree run_ok "$D" Task_A
one_err 2 "LF0 landing failure"; err_has "landing step 0 failed"
eq "$(snap "$D" "$O")" "$B4" "LF0: nothing changed"
run_ok "$D" Task_A
ok0 "LF0 re-run"; has "INTEGRATE_STATE=integrated"
pass "LF0"

# --- crit 29 / 42 ------------------------------------------------------------------
setup c29a
git -C "$D" switch -q --no-track -c orch/r1/Task_A staging
printf 'l1\nA\nl3\n' > "$D/a.txt"; git -C "$D" add -A; git -C "$D" commit -q -m w
run_ok "$D" Task_A
ok0 "crit 29 orch only"; has "INTEGRATE_TASK_BRANCH=orch/r1/Task_A"
git -C "$D" log -1 --format=%B staging | grep -qxF "Task-Branch: orch/r1/Task_A" || fail "crit 29: legacy Task-Branch trailer"

setup c29b
mk_task_branch "$D" task/Task_A a.txt 'l1\nA\nl3\n'
git -C "$D" branch orch/r2/Task_A task/Task_A
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
one_err 3 "crit 29 ambiguous"; err_has "ambiguous"; err_has "task/Task_A"; err_has "orch/r2/Task_A"
eq "$(snap "$D" "$O")" "$B4" "crit 29 ambiguous: snap"

setup c29c
git -C "$D" branch orch/a/b/Task_A staging
run_ok "$D" Task_A
one_err 3 "crit 29 nested"; err_has "no task branch"

setup c29e
git -C "$D" switch -q --no-track -c orch/r1/Task_B staging
printf 'b1\n' > "$D/b.txt"; git -C "$D" add -A; git -C "$D" commit -q -m b
git -C "$D" switch -q --no-track -c orch/r1/Task_A
printf 'l1\nA\nl3\n' > "$D/a.txt"; git -C "$D" add -A; git -C "$D" commit -q -m a
B4="$(snap "$D" "$O")"
run_ok "$D" Task_A
one_err 3 "crit 29 chain guard"; err_has "orch/r1/Task_B"; err_has "migrate_run_chain.sh"
eq "$(snap "$D" "$O")" "$B4" "crit 29 chain guard: snap"

setup c29d
git -C "$D" switch -q staging
printf 'l1\nC\nl3\n' > "$D/a.txt"
(cd "$D" && /bin/bash "$S/commit_task.sh" --task-path "$(TP Task_C)" --source-persona Executioner --run-id r1) > "$TMP/ct.out" 2>&1 \
  || fail "crit 29: commit_task r1 failed ($(cat "$TMP/ct.out"))"
eq "$(git -C "$D" symbolic-ref --short HEAD)" "staging" "crit 29: commit_task landed on staging"
git -C "$D" for-each-ref --format='%(refname)' refs/heads/orch/ refs/heads/task/ | grep -q . && fail "crit 29: no run or task branch expected"
LANDED="$(git -C "$D" rev-parse staging)"
run_ok "$D" Task_C
ok0 "crit 29 integrate after commit_task"; has "INTEGRATE_STATE=already-integrated"
has "INTEGRATE_SHA=$(git -C "$D" rev-parse --short "$LANDED")"
(cd "$D" && /bin/bash "$S/commit_task.sh" --task-path "$(TP Task_C)" --source-persona Executioner --run-id r2) > "$TMP/ct.out" 2>&1 \
  || fail "crit 29: commit_task r2 failed ($(cat "$TMP/ct.out"))"
grep -qx "COMMIT_SHA=none" "$TMP/ct.out" || fail "crit 29: r2 should commit nothing ($(cat "$TMP/ct.out"))"
eq "$(git -C "$D" for-each-ref refs/heads/orch/ refs/heads/task/)" "" "crit 29: no r2 or task branch"
pass "crit 29"

# crit 42 (panel guard, atom level)
RC42=0; /bin/bash "$S/panel_guard.sh" --task Task_C --run-id r1 --state-file "$TMP/ir" >/dev/null 2>&1 || RC42=$?
eq "$RC42" "0" "crit 42: first convene"
RC42=0; /bin/bash "$S/panel_guard.sh" --task Task_C --run-id r2 --state-file "$TMP/ir" >/dev/null 2>&1 || RC42=$?
eq "$RC42" "3" "crit 42: second convene refused"
pass "crit 42"

# --- crit 27 / 28 / telemetry ---------------------------------------------------------
TEL="$(cat "$V"/04_Logs/Telemetry/*.jsonl)"
for pat in '"status":"success"' '"status":"error"' '"error_class":"E3"' '"error_class":"E2"'; do
  printf '%s\n' "$TEL" | grep 'integrate_task' | grep -q "$pat" || fail "telemetry lacks $pat for integrate_task"
done
printf '%s\n' "$TEL" | grep -q '"macro":"integrate_task"' || fail "telemetry macro field"
pass "crit 27/28 telemetry"

# --- crit 34 / DoD 4 -------------------------------------------------------------------
[[ ! -s "$TMP/gh_all.log" ]] || fail "crit 34: gh was invoked ($(cat "$TMP/gh_all.log"))"
while read -r o sha; do
  eq "$(git --git-dir="$o" rev-parse refs/heads/main)" "$sha" "crit 34: origin main unchanged ($o)"
done < "$TMP/mains"
for sub in push fetch ls-remote pull; do
  grep -qx "$sub" "$GIT_CALLS" && fail "crit 34: the atom ran git $sub"
done
[[ -s "$GIT_CALLS" ]] || fail "crit 34: git call log empty (harness broken)"
SRC="$SCRIPTS/integrate_task.sh"
LIB="$SCRIPTS/lib_git_flow.sh"
CODE="$(grep -hvE '^[[:space:]]*#' "$SRC" "$LIB")"
for bad in 'git push' 'git fetch' 'ls-remote' '--force' '--no-verify' '--detach' 'pr merge' 'git merge ' 'merge-tree' 'git reset' 'git stash' 'git clean' 'git rebase' 'git pull'; do
  printf '%s\n' "$CODE" | grep -qF -- "$bad" && fail "crit 34: forbidden '$bad' in script"
done
printf '%s\n' "$CODE" | grep -qE '(^|[^A-Za-z])gh ' && fail "crit 34: gh invoked in script"
SRCCODE="$(grep -vE '^[[:space:]]*#' "$SRC")"
REFS="$(printf '%s\n' "$SRCCODE" | grep -oE 'SCRIPT_DIR/[A-Za-z0-9_]+\.sh' | grep -v 'lib_' | sort -u | paste -sd, -)"
eq "$REFS" "SCRIPT_DIR/emit_telemetry.sh,SCRIPT_DIR/persona_check.sh" "crit 34: called atoms"
SRCD="$(printf '%s\n' "$SRCCODE" | grep -E '^(source |\. )' | grep -oE 'lib_[a-z_]+\.sh' | sort -u | paste -sd, -)"
eq "$SRCD" "lib_epic.sh,lib_git_flow.sh" "crit 34: sourced files"
pass "crit 34"

# --- DoD 5: header ---------------------------------------------------------------------
HDR="$(sed '/^set -euo pipefail/q' "$SRC")"
for need in 'INTEGRATE_SHA=' 'INTEGRATE_STATE=' 'INTEGRATE_TASK_BRANCH=' 'RELEASE_PR=' 'WARN:' 'never exits 5'; do
  printf '%s\n' "$HDR" | grep -qF -- "$need" || fail "header lacks '$need'"
done
if printf '%s\n' "$HDR" | grep -qF '5  transient'; then fail "header still documents exit 5 transient"; fi
pass "header"

# --- bash 3.2 --------------------------------------------------------------------------
RC=0; /bin/bash -n "$SRC" 2>"$TMP/syn" || RC=$?
eq "$RC" "0" "/bin/bash -n integrate_task.sh"
RC=0; /bin/bash -n "$LIB" 2>"$TMP/syn" || RC=$?
eq "$RC" "0" "/bin/bash -n lib_git_flow.sh"
BASH4='declare -A|local -A|typeset -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^|,|\^)\}|\|&|&>>|coproc|\$\{[A-Za-z_]+@[UuLlQEPAa]\}|;;&|;&|\[\[ -v |printf -v|wait -n|\$EPOCHSECONDS|\$EPOCHREALTIME|\$SRANDOM|\$BASH_ARGV0'
HITS="$(grep -nE "$BASH4" "$SRC" "$LIB" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
eq "$HITS" "" "no bash-4+ constructs"
eq "$(head -n 1 "$SRC")" "#!/usr/bin/env bash" "shebang"
pass "bash 3.2"

echo "SMOKE: OK"
