#!/usr/bin/env bash
# test_git_flow_integration_branch.sh
#
# Gateway suite of Git flow B (commit and integrate onto the integration branch).
# Drives commit_task.sh, integrate_task.sh, migrate_run_chain.sh and audit_run_chains.sh
# in sandbox repos (bare origin, local pre-push hook, git shim that logs and injects
# failures, fake gh). Every repo lives under mktemp; the only access to the real vault
# repository is read-only (git log / git show for the RED case, static greps).
# Cases G1..G19 follow the task spec. Exit 0, last line `SMOKE: OK`.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="$REPO_ROOT/.scripts"

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR TITAN_SESSION_ID TELEMETRY_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C GIT_TERMINAL_PROMPT=0

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
eq()   { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }
has()  { case "$1" in *"$2"*) ;; *) fail "$3 (missing '$2' in '$1')" ;; esac; }
hasnt() { case "$1" in *"$2"*) fail "$3 (unexpected '$2' in '$1')" ;; *) ;; esac; }
ok()   { echo "ok: $1"; }

REAL_GIT="$(command -v git)"
V="$TMP/vault"
VV="$V"
mkdir -p "$V/.scripts" "$V/04_Logs/Telemetry" "$V/02_Tasks/Proj" "$TMP/shim"
for f in commit_task integrate_task lib_epic lib_git_flow lib_section persona_check emit_telemetry \
         set_task_status migrate_run_chain audit_run_chains; do
  cp "$SCRIPTS/$f.sh" "$V/.scripts/"
done
chmod +x "$V/.scripts/"*.sh
write_state() {
  printf '{\n  "persona": "%s",\n  "session_id": "gf",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' "$1" > "$2/.session_state.tmp"
  mv "$2/.session_state.tmp" "$2/.session_state.json"
}
write_state Executioner "$V"

# git shim: logs every invocation (full argument list) and fails exactly once the first
# invocation whose full argument list matches FAKE_GIT_FAIL_MATCH (a glob), leaving a marker.
GITLOG="$TMP/git.log"; GITALL="$TMP/git_all.log"; GHLOG="$TMP/gh.log"; MARK="$TMP/inject.mark"
: > "$GITLOG"; : > "$GITALL"; : > "$GHLOG"
cat > "$TMP/shim/git" <<SHIM
#!/bin/bash
printf '%s\n' "\$*" >> "\$GITLOG"
if [ -n "\${FAKE_GIT_FAIL_MATCH:-}" ] && [ ! -e "\$FAKE_GIT_MARK" ]; then
  case "\$*" in
    \$FAKE_GIT_FAIL_MATCH) : > "\$FAKE_GIT_MARK"; echo "fatal: injected failure" >&2; exit 128 ;;
  esac
fi
exec "$REAL_GIT" "\$@"
SHIM
printf '#!/bin/bash\necho "$*" >> "%s"\nexit 0\n' "$GHLOG" > "$TMP/shim/gh"
chmod +x "$TMP/shim/git" "$TMP/shim/gh"

RC=0; OUT=""; ERR=""
INJECT=""
run_in() { # run_in <cwd> <script> args...  -> RC OUT ERR; per-run git log in $GITLOG
  local cwd="$1" sc="$2"; shift 2
  RC=0; : > "$GITLOG"; rm -f "$MARK"
  (cd "$cwd" && env PATH="$TMP/shim:$PATH" GITLOG="$GITLOG" FAKE_GIT_FAIL_MATCH="$INJECT" FAKE_GIT_MARK="$MARK" \
      /bin/bash "$VV/.scripts/$sc" "$@") >"$TMP/out" 2>"$TMP/err" || RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
  cat "$GITLOG" >> "$GITALL"
  [[ "$RC" -ne 5 ]] || fail "$sc exited 5 (retired)"
  return 0
}
ct() { local r="$1" t="$2"; shift 2; run_in "$r" commit_task.sh --task-path "$VV/02_Tasks/Proj/$t.md" --source-persona Executioner "$@"; }
it() { local r="$1" t="$2"; shift 2; run_in "$r" integrate_task.sh --task-path "$VV/02_Tasks/Proj/$t.md" --source-persona Executioner "$@"; }

# mk_task <Name> <epic value> <file...>
mk_task() {
  local name="$1" epic="$2" f; shift 2
  {
    printf -- '---\nproject: [[Proj]]\nepic: %s\nstatus: in_progress\n---\n\n# Task: %s\n\n## Spec: %s\n\n### Files touched\n' "$epic" "$name" "$name"
    for f in "$@"; do printf -- '- [EDIT] `%s`\n' "$f"; done
  } > "$VV/02_Tasks/Proj/$name.md"
}
EPIC_S='[[Epic - Sandbox]]'
EPIC_O='[[Epic - Other]]'

g() { "$REAL_GIT" -C "$R" "$@"; }
ident() { "$REAL_GIT" -C "$1" config user.name Test; "$REAL_GIT" -C "$1" config user.email test@example.com; }
origin_state() { { "$REAL_GIT" --git-dir="$1" for-each-ref; find "$1/objects" -type f | wc -l; } | cksum; }
PUSHMARK="$TMP/PUSH_HOOK_RAN"
: > "$TMP/origins"

# new_repo <name> <staging yes|no> -> R, O. HEAD on staging when it exists, else on main.
new_repo() {
  local name="$1" st="$2" f
  R="$TMP/$name/repo"; O="$TMP/$name/origin.git"
  mkdir -p "$R"
  "$REAL_GIT" init -q -b main "$R"; ident "$R"
  for f in a.txt b.txt x.txt y.txt z.txt; do printf '%s0\n' "$f" > "$R/$f"; done
  g add -A; g commit -q -m init
  "$REAL_GIT" init -q --bare -b main "$O"
  g remote add origin "$O"; g push -q -u origin main; g remote set-head origin main >/dev/null
  if [[ "$st" == yes ]]; then
    g switch -q -c staging; printf 'stg\n' > "$R/stg.txt"; g add -A; g commit -q -m stg-base
    g push -q -u origin staging
  fi
  printf '#!/bin/sh\ntouch "%s"\n' "$PUSHMARK" > "$R/.git/hooks/pre-push"; chmod +x "$R/.git/hooks/pre-push"
  printf '%s %s\n' "$O" "$(origin_state "$O")" >> "$TMP/origins"
}
commit_local() { # commit_local <file> <content> <msg>: commit on the current branch
  printf '%s\n' "$2" > "$R/$1"; g add -A; g commit -q -m "$3"
}
dirty() { local f; for f in "$@"; do printf 'dirty-%s\n' "$RANDOM" >> "$R/$f"; done; }
head_br() { g symbolic-ref --short HEAD; }
rp() { g rev-parse "$1"; }
parents_of() { g rev-list --parents -n 1 "$1" | cut -d' ' -f2-; }
exists() { g show-ref --verify --quiet "refs/heads/$1"; }
snap() { { g for-each-ref --format='%(refname) %(objectname)'; g symbolic-ref -q HEAD || echo detached
           g ls-files -s | cksum; g status --porcelain
           (cd "$R" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 cksum); } | cksum; }

# assert_landed <integ> <expected-parent> <slug> <label>: one single-parent squash, trailers, clean state
LAND_T=""
assert_landed() {
  local integ="$1" parent="$2" slug="$3" label="$4" body t
  eq "$(parents_of "$integ")" "$parent" "$label: single parent is the previous tip"
  body="$(g log -1 --format=%B "$integ")"
  printf '%s\n' "$body" | grep -qx "Task-Branch: task/$slug" || fail "$label: Task-Branch trailer"
  t="$(printf '%s\n' "$body" | sed -n 's/^Task-Commit: //p')"
  [[ "$t" =~ ^[0-9a-f]{40}$ ]] || fail "$label: Task-Commit trailer ($t)"
  eq "$(g rev-parse "$t^{tree}")" "$(g rev-parse "$integ^{tree}")" "$label: tree equals the task tip tree"
  LAND_T="$t"
  if exists "task/$slug"; then fail "$label: temporary branch not deleted"; fi
  eq "$(head_br)" "$integ" "$label: HEAD on the integration branch"
  g diff --cached --quiet || fail "$label: index not clean"
}
expect_e3() { # expect_e3 <label> <needle>...: exit 3, one stderr line, empty stdout
  local label="$1" n; shift
  eq "$RC" 3 "$label: exit code (stderr: $ERR)"
  eq "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1 "$label: one stderr line"
  [[ -z "$OUT" ]] || fail "$label: stdout must be empty"
  for n in "$@"; do has "$ERR" "$n" "$label: stderr"; done
}

BASH4='declare -A|local -A|typeset -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^|,|\^)\}|\|&|&>>|coproc|\$\{[A-Za-z_]+@[UuLlQEPAa]\}|;;&|;&|\[\[ -v |printf -v|wait -n|\$EPOCHSECONDS|\$EPOCHREALTIME|\$SRANDOM|\$BASH_ARGV0'

# subcmd_of <logged argument list>: first non-option word (skipping -C <path> and -c <k=v>)
subcmd_of() {
  local w skip=0
  set -f
  for w in $1; do
    if [[ "$skip" -eq 1 ]]; then skip=0; continue; fi
    case "$w" in -C|-c|--git-dir|--work-tree) skip=1 ;; -*) ;; *) printf '%s' "$w"; set +f; return 0 ;; esac
  done
  set +f
}
# check_window <log> <start-subcmd or ->: no switch/checkout from the start call to the end; never empty
check_window() {
  local log="$1" start="$2" started=0 n=0 line sc
  [[ "$start" == "-" ]] && started=1
  while IFS= read -r line; do
    sc="$(subcmd_of "$line")"
    if [[ "$started" -eq 0 && "$sc" == "$start" ]]; then started=1; fi
    if [[ "$started" -eq 1 ]]; then
      n=$((n + 1))
      case "$sc" in switch|checkout) fail "window of $log holds a '$sc' invocation: $line" ;; esac
    fi
  done < "$log"
  [[ "$n" -ge 1 ]] || fail "window of $log is empty (start '$start')"
}

# ===========================================================================
# G1 (DoD 1, epic, staging)
# ===========================================================================
new_repo g1 yes
commit_local local.txt local "local-only staging commit"
L0="$(rp staging)"; ORIGIN_STG="$(g rev-parse origin/staging)"; MAIN0="$(rp main)"
[[ "$L0" != "$ORIGIN_STG" ]] || fail "G1 fixture: local staging must be ahead of origin"
mk_task G1_E1 "$EPIC_S" x.txt; mk_task G1_E2 "$EPIC_S" y.txt
dirty x.txt
ct "$R" G1_E1
eq "$RC" 0 "G1 exit code (stderr: $ERR)"
eq "$(rp epic/sandbox)" "$(rp HEAD)" "G1 epic branch is HEAD"
assert_landed epic/sandbox "$L0" G1_E1 "G1"
has "$OUT" "COMMIT_BRANCH=epic/sandbox" "G1 COMMIT_BRANCH"
eq "$(printf '%s\n' "$OUT" | head -n 1)" "COMMIT_BRANCH=epic/sandbox" "G1 COMMIT_BRANCH is the first line"
has "$OUT" "NOTE: created epic/sandbox from staging" "G1 NOTE created"
eq "$(rp staging)" "$L0" "G1 staging unchanged"
eq "$(rp main)" "$MAIN0" "G1 main unchanged"
S1="$(rp epic/sandbox)"
dirty y.txt
ct "$R" G1_E2
eq "$RC" 0 "G1 second epic task exit code (stderr: $ERR)"
assert_landed epic/sandbox "$S1" G1_E2 "G1 second"
ok "G1"

# ===========================================================================
# G2 (DoD 1, epic, no staging)
# ===========================================================================
new_repo g2 no
M0="$(rp main)"
mk_task G2_E1 "$EPIC_S" x.txt; mk_task G2_E2 "$EPIC_S" y.txt
dirty x.txt
ct "$R" G2_E1
eq "$RC" 0 "G2 exit code (stderr: $ERR)"
assert_landed epic/sandbox "$M0" G2_E1 "G2"
eq "$(rp main)" "$M0" "G2 main unchanged"
S1="$(rp epic/sandbox)"
dirty y.txt
ct "$R" G2_E2
eq "$RC" 0 "G2 second exit code (stderr: $ERR)"
assert_landed epic/sandbox "$S1" G2_E2 "G2 second"
ok "G2"

# ===========================================================================
# G3 (DoD 1, epic none, staging)
# ===========================================================================
new_repo g3 yes
commit_local local.txt local "local-only staging commit"
L0="$(rp staging)"; mk_task G3_N1 none x.txt
dirty x.txt
ct "$R" G3_N1
eq "$RC" 0 "G3 exit code (stderr: $ERR)"
assert_landed staging "$L0" G3_N1 "G3"
[[ "$(rp staging)" != "$(g rev-parse origin/staging)" ]] || fail "G3 local staging must be ahead of origin afterwards"
has "$OUT" "COMMIT_BRANCH=staging" "G3 COMMIT_BRANCH"
# variant: only origin/staging, HEAD on a no-track branch at its tip
new_repo g3b yes
g switch -q --no-track -c nt refs/remotes/origin/staging
g branch -D staging -q
O_STG="$(g rev-parse refs/remotes/origin/staging)"
mk_task G3_N2 none x.txt
dirty x.txt
ct "$R" G3_N2
eq "$RC" 0 "G3 variant exit code (stderr: $ERR)"
assert_landed staging "$O_STG" G3_N2 "G3 variant"
eq "$(g config --get branch.staging.remote || true)" "" "G3 variant: no upstream remote"
eq "$(g config --get branch.staging.merge || true)" "" "G3 variant: no upstream merge"
ok "G3"

# ===========================================================================
# G4 (DoD 1, epic none, no staging)
# ===========================================================================
new_repo g4 no
M0="$(rp main)"; mk_task G4_N1 none x.txt
dirty x.txt
ct "$R" G4_N1
eq "$RC" 0 "G4 exit code (stderr: $ERR)"
eq "$(head_br)" "task/G4_N1" "G4 HEAD on the task's own branch"
eq "$(parents_of task/G4_N1)" "$M0" "G4 parent is the main tip"
eq "$(rp main)" "$M0" "G4 main unchanged"
has "$OUT" "COMMIT_BRANCH=task/G4_N1" "G4 COMMIT_BRANCH"
ok "G4"

# ===========================================================================
# G5 (DoD 2): the 2026-11-29 case, RED then green
# ===========================================================================
new_repo g5 yes
commit_local local.txt local "unpublished staging commit"
L0="$(rp staging)"; ORIGIN_G5="$O"
mk_task G5_T4 "$EPIC_S" x.txt; mk_task G5_T5 "$EPIC_S" y.txt
for t in T1 T2 T3; do
  g switch -q -c "orch/run-1/$t"; printf '%s\n' "$t" >> "$R/x.txt"; g add -A; g commit -q -m "chain $t"
done
T3_SHA="$(rp HEAD)"; CHAIN_SHAS="$(g rev-parse orch/run-1/T1 orch/run-1/T2 orch/run-1/T3)"
printf 'work\n' >> "$R/x.txt"
# (i) RED: the newest commit of commit_task.sh that does not reference lib_git_flow.sh
PRE=""
while IFS= read -r c; do
  # No pipe into grep -q: under pipefail git show takes SIGPIPE (141) when grep exits on its first
  # match, which made the newest (post-B) commit look like a pre-B one.
  src="$("$REAL_GIT" -C "$REPO_ROOT" show "$c:.scripts/commit_task.sh")"
  if [[ "$src" != *lib_git_flow.sh* ]]; then PRE="$c"; break; fi
done < <("$REAL_GIT" -C "$REPO_ROOT" log --format=%H -- .scripts/commit_task.sh)
[[ -n "$PRE" ]] || fail "G5 RED: no pre-B commit of commit_task.sh found in the vault history"
PREV="$TMP/prevault"; mkdir -p "$PREV/.scripts" "$PREV/04_Logs/Telemetry" "$PREV/02_Tasks/Proj"
for f in commit_task lib_section persona_check emit_telemetry; do
  "$REAL_GIT" -C "$REPO_ROOT" show "$PRE:.scripts/$f.sh" > "$PREV/.scripts/$f.sh" 2>/dev/null || fail "G5 RED: $f.sh missing at $PRE"
done
chmod +x "$PREV/.scripts/"*.sh; write_state Executioner "$PREV"; cp "$V/02_Tasks/Proj/G5_T4.md" "$PREV/02_Tasks/Proj/"
cp -R "$R" "$TMP/g5/repo_red"
VV="$PREV"; R_SAVE="$R"; R="$TMP/g5/repo_red"
ct "$R" G5_T4 --run-id run-2
VV="$V"; R="$R_SAVE"
eq "$RC" 2 "G5 RED: pre-B commit_task exit code"
has "$ERR" "git switch -c failed" "G5 RED: pre-B failure text"
# (ii) new commit_task before migration
B4="$(snap)"
ct "$R" G5_T4 --run-id run-2
expect_e3 "G5 pre-migration" "migrate_run_chain.sh" "leftover run-branch chain"
eq "$(snap)" "$B4" "G5 pre-migration: snapshot unchanged"
# (iii) audit
run_in "$R" audit_run_chains.sh --repo "$R"
eq "$RC" 1 "G5 audit exit code"
eq "$(printf '%s\n' "$OUT" | grep -c '^CHAIN: ')" 1 "G5 audit: one CHAIN line"
has "$OUT" "branches=3" "G5 audit: branches=3"
has "$OUT" "tip=orch/run-1/T3" "G5 audit: tip"
# (iv) dry-run
run_in "$R" migrate_run_chain.sh --repo "$R" --epic "Epic - Sandbox"
eq "$RC" 0 "G5 migrate dry-run exit code (stderr: $ERR)"
has "$OUT" "MODE: dry-run" "G5 migrate dry-run mode"
has "$OUT" "PLAN: create epic/sandbox at" "G5 migrate dry-run plan"
eq "$(snap)" "$B4" "G5 migrate dry-run: snapshot unchanged"
# (v) migrate --write
REVS_BEFORE="$(g rev-list --all | sort)"
run_in "$R" migrate_run_chain.sh --repo "$R" --epic "Epic - Sandbox" --write --source-persona Executioner
eq "$RC" 0 "G5 migrate write exit code (stderr: $ERR)"
eq "$(rp epic/sandbox)" "$T3_SHA" "G5 epic branch at the old T3 sha"
for t in T1 T2 T3; do if exists "orch/run-1/$t"; then fail "G5 run branch orch/run-1/$t not deleted"; fi; done
eq "$(head_br)" "epic/sandbox" "G5 HEAD on the epic branch"
eq "$(g rev-list --all | sort)" "$REVS_BEFORE" "G5 rev-list --all identical (no commit rewritten)"
for s in $CHAIN_SHAS; do g merge-base --is-ancestor "$s" epic/sandbox || fail "G5 chain sha $s not reachable from the epic branch"; done
# (vi) audit clean
run_in "$R" audit_run_chains.sh --repo "$R"
eq "$RC" 0 "G5 audit after migration"
# (vii) close T4, (viii) close T5 with a fresh run id
ct "$R" G5_T4 --run-id run-2
eq "$RC" 0 "G5 close T4 (stderr: $ERR)"
assert_landed epic/sandbox "$T3_SHA" G5_T4 "G5 T4"
S4="$(rp epic/sandbox)"
dirty y.txt
ct "$R" G5_T5 --run-id run-3
eq "$RC" 0 "G5 close T5 (stderr: $ERR)"
assert_landed epic/sandbox "$S4" G5_T5 "G5 T5"
# (ix) staging and origin untouched, old Step 4.7 replay is already-integrated
eq "$(rp staging)" "$L0" "G5 local staging unchanged"
eq "$(origin_state "$ORIGIN_G5")" "$(grep "^$ORIGIN_G5 " "$TMP/origins" | cut -d' ' -f2-)" "G5 origin unchanged"
it "$R" G5_T4
eq "$RC" 0 "G5 integrate replay (stderr: $ERR)"
has "$OUT" "INTEGRATE_STATE=already-integrated" "G5 integrate replay state"
ok "G5"

# ===========================================================================
# G6 (DoD 3): human and Orchestrator closes produce the same refs
# ===========================================================================
refsig() { # refsig <repo> <integ>
  R="$1"
  { g for-each-ref --format='%(refname)'; g symbolic-ref HEAD; g rev-parse "$2^{tree}"; g rev-parse "$2~1"
    g log -1 --format=%s "$2"; g diff-tree --no-commit-id --name-only -r "$2"; } | cksum
}
g6_variant() { # g6_variant <label> <staging> <epic value> <expected integ>
  local label="$1" st="$2" epic="$3" integ="$4" base i sig="" s2
  new_repo "g6_$label" "$st"
  base="$TMP/g6_$label"
  mkdir -p "$base/vault/02_Tasks/Proj"; cp -R "$V/.scripts" "$V/.session_state.json" "$V/04_Logs" "$base/vault/"
  VV="$base/vault"; mk_task G6_Task "$epic" x.txt y.txt; VV="$V"
  dirty x.txt y.txt; printf 'junk\n' > "$R/junk.txt"
  for i in 1 2 3 4; do cp -R "$base" "$TMP/g6c_${label}_$i"; done
  for i in 1 2 3 4; do
    R="$TMP/g6c_${label}_$i/repo"; VV="$TMP/g6c_${label}_$i/vault"
    case "$i" in 1|2) printf 'auto_integrate_projects: [Proj]\n' > "$VV/Orchestrator_Config.yaml" ;; *) printf 'auto_integrate_projects: []\n' > "$VV/Orchestrator_Config.yaml" ;; esac
    case "$i" in
      1) ct "$R" G6_Task; eq "$RC" 0 "G6 $label c1 close (stderr: $ERR)"; it "$R" G6_Task; eq "$RC" 0 "G6 $label c1 integrate (stderr: $ERR)" ;;
      2) ct "$R" G6_Task; eq "$RC" 0 "G6 $label c2 close (stderr: $ERR)" ;;
      3) ct "$R" G6_Task --run-id run-x; eq "$RC" 0 "G6 $label c3 close (stderr: $ERR)"; it "$R" G6_Task; eq "$RC" 0 "G6 $label c3 integrate (stderr: $ERR)" ;;
      4) ct "$R" G6_Task --run-id run-x; eq "$RC" 0 "G6 $label c4 close (stderr: $ERR)" ;;
    esac
    s2="$(refsig "$R" "$integ")"
    if [[ -z "$sig" ]]; then sig="$s2"; else eq "$s2" "$sig" "G6 $label: copy $i has the same refs as copy 1"; fi
  done
  VV="$V"
}
g6_variant epic yes "$EPIC_S" epic/sandbox
g6_variant none no none task/G6_Task
ok "G6"

# ===========================================================================
# G8 (DoD 3): auto_integrate_projects is not read by any script
# ===========================================================================
if grep -l 'auto_integrate_projects' "$SCRIPTS"/*.sh 2>/dev/null | grep -q .; then fail "G8 a .scripts file mentions auto_integrate_projects"; fi
ok "G8"

# ===========================================================================
# G9: integrate idempotency and legacy branches
# ===========================================================================
new_repo g9a yes
mk_task G9_A none x.txt
dirty x.txt
ct "$R" G9_A; eq "$RC" 0 "G9 close for the idempotency case"
dirty y.txt
B4="$(snap)"
it "$R" G9_A
eq "$RC" 0 "G9 idempotent integrate (stderr: $ERR)"
has "$OUT" "INTEGRATE_STATE=already-integrated" "G9 already-integrated"
has "$OUT" "INTEGRATE_TASK_BRANCH=task/G9_A" "G9 trailer branch"
eq "$(snap)" "$B4" "G9 integrate made no git change despite tracked edits"
# no branch, nothing landed
mk_task G9_B none z.txt
it "$R" G9_B
expect_e3 "G9 no branch" "no task branch for G9_B"
it "$R" G9_B --allow-missing-branch
eq "$RC" 0 "G9 allow-missing"
has "$OUT" "INTEGRATE_STATE=skipped-no-branch" "G9 skipped-no-branch"
# a lone legacy orch branch on the staging tip with HEAD on it
new_repo g9b yes
mk_task G9_C none z.txt
g switch -q -c orch/r1/G9_C; commit_local z.txt legacy "legacy work"
it "$R" G9_C
eq "$RC" 0 "G9 legacy land (stderr: $ERR)"
has "$OUT" "INTEGRATE_STATE=integrated" "G9 legacy integrated"
if exists orch/r1/G9_C; then fail "G9 legacy branch not deleted"; fi
eq "$(head_br)" "staging" "G9 HEAD on the integration branch"
g log -1 --format=%B staging | grep -qx "Task-Branch: orch/r1/G9_C" || fail "G9 legacy trailer"
# same candidate with HEAD on main
new_repo g9c yes
g switch -q -c orch/r1/G9_C; commit_local z.txt legacy "legacy work"; g switch -q main
B4="$(snap)"
it "$R" G9_C
expect_e3 "G9 legacy HEAD on main" "git switch orch/r1/G9_C"
eq "$(snap)" "$B4" "G9 legacy HEAD on main: snapshot unchanged"
# legacy candidate stacked on another orch branch
new_repo g9d yes
g switch -q -c orch/r1/G9_Other; commit_local y.txt other "other"
g switch -q -c orch/r1/G9_C; commit_local z.txt legacy "legacy work"
B4="$(snap)"
it "$R" G9_C
expect_e3 "G9 legacy chain" "orch/r1/G9_Other" "migrate_run_chain.sh"
eq "$(snap)" "$B4" "G9 legacy chain: snapshot unchanged"
# candidate whose base is behind the integration tip
new_repo g9e yes
g switch -q -c task/G9_C; commit_local z.txt late "late work"
g switch -q staging; commit_local y.txt moved "staging moved"; g switch -q task/G9_C
B4="$(snap)"
it "$R" G9_C
expect_e3 "G9 base behind" "is not based on the tip of staging"
eq "$(snap)" "$B4" "G9 base behind: snapshot unchanged"
ok "G9"

# ===========================================================================
# G10: base guard
# ===========================================================================
new_repo g10a no
mk_task G10_E "$EPIC_S" x.txt
g switch -q -c feat; commit_local y.txt extra "extra commit"; dirty x.txt
B4="$(snap)"
ct "$R" G10_E
expect_e3 "G10 extra commit, epic absent" "work is not on the tip of its integration branch epic/sandbox" "git switch main"
hasnt "$ERR" "migrate_run_chain.sh" "G10 extra commit: migration tool not suggested"
eq "$(snap)" "$B4" "G10 extra commit: snapshot unchanged"
new_repo g10b no
g switch -q -c orch/run-1/Prev; commit_local y.txt chain "chain"; dirty x.txt
B4="$(snap)"
ct "$R" G10_E
expect_e3 "G10 leftover chain tip" "migrate_run_chain.sh"
eq "$(snap)" "$B4" "G10 leftover chain: snapshot unchanged"
new_repo g10c no
g switch -q -c epic/sandbox; commit_local y.txt sb "sandbox work"; dirty x.txt
mk_task G10_O "$EPIC_O" x.txt
B4="$(snap)"
ct "$R" G10_O
expect_e3 "G10 other epic from epic/sandbox" "git switch main"
hasnt "$ERR" "migrate_run_chain" "G10 other epic: migration tool not suggested"
eq "$(snap)" "$B4" "G10 other epic: snapshot unchanged"
new_repo g10d no
M0="$(rp main)"
g switch -q -c task/G10_E; commit_local y.txt own "own commit"; dirty x.txt
ct "$R" G10_E
eq "$RC" 0 "G10 pending own branch lands (stderr: $ERR)"
assert_landed epic/sandbox "$M0" G10_E "G10 pending"
ok "G10"

# ===========================================================================
# G11: legacy run branch for this task plus listed dirty files
# ===========================================================================
new_repo g11 no
mk_task G11_E "$EPIC_S" x.txt
g branch orch/run-9/G11_E
dirty x.txt
B4="$(snap)"
ct "$R" G11_E --run-id run-9
expect_e3 "G11" "legacy run branch orch/run-9/G11_E"
eq "$(snap)" "$B4" "G11 snapshot unchanged"
ok "G11"

# ===========================================================================
# G12: one behaviour on a failed switch
# ===========================================================================
for mode in human orch; do
  new_repo "g12$mode" no
  mk_task G12_E "$EPIC_S" x.txt
  g switch -q -c task/G12_E; commit_local x.txt "branch-version" "branch work"; g switch -q main
  dirty x.txt
  B4="$(snap)"
  if [[ "$mode" == human ]]; then ct "$R" G12_E; else ct "$R" G12_E --run-id run-9; fi
  eq "$RC" 2 "G12 $mode exit code (stderr: $ERR)"
  has "$ERR" "E2: git switch failed: x.txt" "G12 $mode message"
  [[ -z "$OUT" ]] || fail "G12 $mode stdout must be empty"
  eq "$(snap)" "$B4" "G12 $mode snapshot unchanged"
  eq "$ERR" "$(printf '%s' "${G12_PREV:-$ERR}")" "G12 $mode same message as the other caller"
  G12_PREV="$ERR"
done
ok "G12"

# ===========================================================================
# G12b: listed file staged with the content of a pending task branch, HEAD elsewhere at the cut point
# ===========================================================================
new_repo g12b no
mk_task G12B_E "$EPIC_S" x.txt
M0="$(rp main)"
g switch -q -c task/G12B_E; commit_local x.txt "pending-version" "pending work"; g switch -q main
printf 'pending-version\n' > "$R/x.txt"; g add x.txt
ct "$R" G12B_E
eq "$RC" 0 "G12b pending exit code (stderr: $ERR)"
assert_landed epic/sandbox "$M0" G12B_E "G12b pending"
has "$OUT" "COMMIT_BRANCH=epic/sandbox" "G12b pending COMMIT_BRANCH"
hasnt "$OUT" "COMMIT_SHA=none" "G12b pending is not reported as nothing done"
has "$OUT" "NOTE: landed pending task/G12B_E onto epic/sandbox" "G12b pending NOTE"
ok "G12b"

# ===========================================================================
# G13: migration tool
# ===========================================================================
mk_chain() { # mk_chain <run> <slug>...: stack branches from HEAD; HEAD ends on the last tip
  local run="$1" s; shift
  for s in "$@"; do g switch -q -c "orch/$run/$s"; printf '%s\n' "$s" > "$R/c_$s.txt"; g add -A; g commit -q -m "chain $s"; done
}
mig() { run_in "$R" migrate_run_chain.sh --repo "$R" "$@"; }
new_repo g13a no
mk_chain r1 A1 A2
B4="$(snap)"
mig --epic "Epic - Sandbox"
eq "$RC" 0 "G13 dry-run default"; has "$OUT" "MODE: dry-run (pass --write to apply)" "G13 dry-run mode line"
eq "$(snap)" "$B4" "G13 dry-run changes nothing"
mig --epic "Epic - Sandbox" --write
eq "$RC" 4 "G13 --write without persona"
mig --epic "Epic - Sandbox" --write --source-persona Executioner --caller-role builder
eq "$RC" 4 "G13 worker caller role"
has "$ERR" "coordinator-only; caller role 'builder' is worker-class" "G13 worker wording"
eq "$(snap)" "$B4" "G13 refusals change nothing"
mig --epic none; eq "$RC" 3 "G13 --epic none"
mig --epic "Epic - Sandbox" --branch epic/sandbox; eq "$RC" 3 "G13 --epic and --branch"
mig --branch feature/x; eq "$RC" 3 "G13 --branch feature/x"
mig --epic "[[Epic - Sandbox|alias]]"
has "$OUT" "create epic/sandbox at" "G13 alias resolves to epic/sandbox"
eq "$(snap)" "$B4" "G13 bad arguments and alias dry-run change nothing"
# HEAD on a non-tip member
g switch -q orch/r1/A1
B5="$(snap)"
mig --epic "Epic - Sandbox" --write --source-persona Executioner
eq "$RC" 3 "G13 HEAD on a non-tip member"; has "$ERR" "HEAD is on orch/r1/A1, not on the chain tip" "G13 non-tip message"
eq "$(snap)" "$B5" "G13 non-tip: nothing changed"
g switch -q orch/r1/A2
# write, then re-run
mig --epic "Epic - Sandbox" --write --source-persona Executioner
eq "$RC" 0 "G13 write (stderr: $ERR)"
has "$OUT" "DONE: move HEAD orch/r1/A2 -> epic/sandbox" "G13 HEAD move line"
mig --epic "Epic - Sandbox"; eq "$RC" 0 "G13 re-run exit"; has "$OUT" "NOTHING: no leftover run-branch chain" "G13 re-run NOTHING"
# an epic/ branch alone is not a chain
mig --branch epic/other; has "$OUT" "NOTHING:" "G13 epic branch alone is not a chain"
# two chain tips
new_repo g13b no
mk_chain r1 A1 A2; g switch -q main; mk_chain r2 B1; g switch -q orch/r2/B1
B4="$(snap)"
mig --epic "Epic - Sandbox" --write --source-persona Executioner
eq "$RC" 3 "G13 two tips"; has "$ERR" "orch/r1/A2" "G13 two tips lists A2"; has "$ERR" "orch/r2/B1" "G13 two tips lists B1"
eq "$(snap)" "$B4" "G13 two tips: nothing changed"
mig --epic "Epic - Sandbox" --tip orch/r2/B1 --write --source-persona Executioner
eq "$RC" 0 "G13 --tip (stderr: $ERR)"
if exists orch/r2/B1; then fail "G13 --tip member not deleted"; fi
exists orch/r1/A1 && exists orch/r1/A2 || fail "G13 --tip deleted the other chain"
eq "$(head_br)" "epic/sandbox" "G13 --tip moved HEAD"
# diverged epic branch
new_repo g13c no
g switch -q -c epic/sandbox; commit_local y.txt div "diverged"; g switch -q main; mk_chain r1 A1
B4="$(snap)"
mig --epic "Epic - Sandbox" --write --source-persona Executioner
eq "$RC" 3 "G13 diverged epic branch"; has "$ERR" "diverged" "G13 diverged message"
eq "$(snap)" "$B4" "G13 diverged: nothing changed"
# epic branch already containing the tip: deletions only
new_repo g13d no
mk_chain r1 A1; g branch epic/sandbox orch/r1/A1; g switch -q epic/sandbox
mig --epic "Epic - Sandbox" --write --source-persona Executioner
eq "$RC" 0 "G13 containing epic branch (stderr: $ERR)"; has "$OUT" "DONE: keep epic/sandbox" "G13 keep line"
if exists orch/r1/A1; then fail "G13 keep: member not deleted"; fi
eq "$(head_br)" "epic/sandbox" "G13 keep: HEAD untouched"
ok "G13"

# ===========================================================================
# G14: audit
# ===========================================================================
ROOT="$TMP/g14root"; mkdir -p "$ROOT"
mk_proj() { # mk_proj <dir name> <linked yes|no> <chain yes|no>
  local d="$ROOT/$1"
  mkdir -p "$d"; "$REAL_GIT" init -q -b main "$d"; ident "$d"
  printf 'a\n' > "$d/a.txt"; "$REAL_GIT" -C "$d" add -A; "$REAL_GIT" -C "$d" commit -q -m init
  "$REAL_GIT" -C "$d" branch orch/old/OnBase
  if [[ "$3" == yes ]]; then
    "$REAL_GIT" -C "$d" switch -q -c orch/r1/One; printf '1\n' > "$d/one.txt"; "$REAL_GIT" -C "$d" add -A; "$REAL_GIT" -C "$d" commit -q -m one
    "$REAL_GIT" -C "$d" switch -q -c orch/r1/Two; printf '2\n' > "$d/two.txt"; "$REAL_GIT" -C "$d" add -A; "$REAL_GIT" -C "$d" commit -q -m two
    "$REAL_GIT" -C "$d" switch -q main
  fi
  if [[ "$2" == yes ]]; then ln -s "$V" "$d/.vault_link"; fi
}
mk_proj with_chain yes yes; mk_proj clean yes no; mk_proj unlinked no yes
"$REAL_GIT" init -q -b main "$V"; ident "$V"; printf 'v\n' > "$V/README.txt"; "$REAL_GIT" -C "$V" add README.txt; "$REAL_GIT" -C "$V" commit -q -m init
SNAPS=""
for d in with_chain clean unlinked; do SNAPS="$SNAPS$("$REAL_GIT" -C "$ROOT/$d" for-each-ref --format='%(refname) %(objectname)' | cksum)"; done
run_in "$TMP" audit_run_chains.sh --search-root "$ROOT"
eq "$RC" 1 "G14 audit exit code (stderr: $ERR)"
has "$OUT" "REPO: $ROOT/with_chain base=main chains=1" "G14 REPO line with chain"
has "$OUT" "REPO: $ROOT/clean base=main chains=0" "G14 clean REPO line (run branch on base not reported)"
has "$OUT" "REPO: $V base=main chains=0" "G14 vault repo audited"
hasnt "$OUT" "unlinked" "G14 repo without .vault_link not audited"
printf '%s\n' "$OUT" | grep -Eq "^CHAIN: $ROOT/with_chain tip=orch/r1/Two sha=[0-9a-f]+ branches=2 ahead=2$" || fail "G14 CHAIN line format ($OUT)"
has "$OUT" "AUDIT: repos=3 chains=1 errors=0" "G14 AUDIT line"
S2=""
for d in with_chain clean unlinked; do S2="$S2$("$REAL_GIT" -C "$ROOT/$d" for-each-ref --format='%(refname) %(objectname)' | cksum)"; done
eq "$S2" "$SNAPS" "G14 audit changed no ref"
bad=""
while IFS= read -r line; do
  case "$(subcmd_of "$line")" in rev-parse|show-ref|for-each-ref|merge-base|rev-list|symbolic-ref) ;; *) bad="$bad|$line" ;; esac
done < "$GITLOG"
[[ -z "$bad" ]] || fail "G14 audit ran a non-read git subcommand: $bad"
[[ -s "$GITLOG" ]] || fail "G14 git shim saw no audit call"
run_in "$TMP" audit_run_chains.sh --repo "$TMP/not_a_repo"
eq "$RC" 2 "G14 non-repo exit code"; has "$OUT" "ERROR: $TMP/not_a_repo" "G14 non-repo ERROR line"
run_in "$TMP" audit_run_chains.sh --bogus
eq "$RC" 2 "G14 unknown flag"
run_in "$TMP" audit_run_chains.sh --repo "$ROOT/clean"
eq "$RC" 0 "G14 clean repo exit code"
# dangling origin/HEAD: the base does not resolve, so the audit reports ERROR and the migration refuses
DG="$ROOT/dangling"; mkdir -p "$DG"; "$REAL_GIT" init -q -b main "$DG"; ident "$DG"
printf 'a\n' > "$DG/a.txt"; "$REAL_GIT" -C "$DG" add -A; "$REAL_GIT" -C "$DG" commit -q -m init
"$REAL_GIT" -C "$DG" branch orch/r1/T1
"$REAL_GIT" -C "$DG" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
run_in "$TMP" audit_run_chains.sh --repo "$DG"
has "$OUT" "ERROR: $DG" "G14 dangling base ERROR line"
has "$OUT" "refs/heads/master" "G14 dangling base names the ref"
has "$OUT" "errors=1" "G14 dangling base counted in errors"
hasnt "$OUT" "CHAIN:" "G14 dangling base lists no chain"
DGS="$("$REAL_GIT" -C "$DG" for-each-ref --format='%(refname) %(objectname)' | cksum)"
run_in "$TMP" migrate_run_chain.sh --repo "$DG" --epic "Epic - Sandbox"
eq "$RC" 3 "G14 dangling base migrate exit code (stderr: $ERR)"
has "$ERR" "refs/heads/master" "G14 dangling base migrate message"
eq "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1 "G14 dangling base migrate one line"
eq "$("$REAL_GIT" -C "$DG" for-each-ref --format='%(refname) %(objectname)' | cksum)" "$DGS" "G14 dangling base changed no ref"
ok "G14"

# ===========================================================================
# G15: epic_slug table and commit_task refusals
# ===========================================================================
slug_of() { ( source "$SCRIPTS/lib_epic.sh"; epic_slug "$1" ) || true; }
eq "$(slug_of 'Epic - Git flow on epic branches')" "git-flow-on-epic-branches" "G15 slug of the epic name"
eq "$(slug_of Epicure)" "epicure" "G15 Epicure"
eq "$(slug_of Epic)" "epic" "G15 Epic"
eq "$(slug_of "$( ( source "$SCRIPTS/lib_epic.sh"; epic_norm '[[Epic - Git flow on epic branches|x]]' ) )")" "git-flow-on-epic-branches" "G15 alias through epic_norm"
eq "$(slug_of 'Epic: A_b.c')" "a-b-c" "G15 separators collapse"
eq "$(slug_of '日本語')" "" "G15 non-ASCII-only name is empty"
new_repo g15 no
mk_task G15_U '[[日本語]]' x.txt; mk_task G15_S '[[A/B]]' x.txt
dirty x.txt
B4="$(snap)"
ct "$R" G15_U; expect_e3 "G15 non-ASCII epic" "empty branch slug"
eq "$(snap)" "$B4" "G15 non-ASCII: nothing changed"
ct "$R" G15_S; expect_e3 "G15 epic with slash" "epic field invalid"
eq "$(snap)" "$B4" "G15 slash: nothing changed"
ok "G15"


# ===========================================================================
# G18: back-to-back sequences through the old call order (no checkout between closes)
# ===========================================================================
close_old() { # the old Step 4.5 then (staging repos) Step 4.7, no --allow-missing-branch
  local t="$1"; shift
  ct "$R" "$t" "$@"; [[ "$RC" -eq 0 ]] || fail "G18 close of $t failed (stderr: $ERR)"
  if g show-ref --verify --quiet refs/heads/staging || g show-ref --verify --quiet refs/remotes/origin/staging; then
    it "$R" "$t"; eq "$RC" 0 "G18 Step 4.7 replay for $t (stderr: $ERR)"
    has "$OUT" "INTEGRATE_STATE=already-integrated" "G18 Step 4.7 replay state for $t"
  fi
}
row_e3() { # row_e3 <label> <task> <needle>...: refused, one line, nothing changed
  local label="$1" t="$2" b; shift 2
  b="$(snap)"; ct "$R" "$t"
  expect_e3 "G18 $label" "$@"
  eq "$(snap)" "$b" "G18 $label: nothing changed"
}
row_lands() { # row_lands <label> <task> <integ> <parent>
  close_old "$2"
  assert_landed "$3" "$4" "$2" "G18 $1"
}
mk_task X1 "[[Epic - X]]" x.txt; mk_task Y1 "[[Epic - Y]]" y.txt; mk_task Y2 "[[Epic - Y]]" a.txt; mk_task Y3 "[[Epic - Y]]" w.txt
mk_task N1 none b.txt; mk_task N2 none z.txt; mk_task N3 none a.txt; mk_task X2 "[[Epic - X]]" a.txt

new_repo g18a yes
dirty b.txt; close_old N1
S1="$(rp staging)"; eq "$(head_br)" staging "G18 staging close leaves HEAD on staging"
dirty y.txt; close_old Y1                       # staging -> epic Y absent: clean
assert_landed epic/y "$S1" Y1 "G18 staging -> epic Y absent"
dirty z.txt                                    # epic/Y -> epic: none
row_e3 "epic/Y -> epic none" N2 "integration branch staging" "git switch staging"
g switch -q staging; row_lands "epic/Y -> epic none" N2 staging "$S1"
S2="$(rp staging)"
dirty a.txt                                    # staging -> epic Y whose branch exists
row_e3 "staging -> epic Y exists" Y2 "integration branch epic/y" "git switch epic/y"
EY="$(rp epic/y)"; g switch -q epic/y; row_lands "staging -> epic Y exists" Y2 epic/y "$EY"
dirty x.txt                                    # epic/Y -> epic X, branch absent: base, not the migration tool
row_e3 "epic/Y -> epic X absent" X1 "integration branch epic/x" "git switch staging"
hasnt "$ERR" "migrate_run_chain" "G18 epic/Y -> epic X: migration tool not suggested"
g switch -q staging; row_lands "epic/Y -> epic X absent" X1 epic/x "$S2"
dirty w.txt                                    # epic/X -> epic Y exists
row_e3 "epic/X -> epic Y exists" Y3 "git switch epic/y"
EY="$(rp epic/y)"; g switch -q epic/y; row_lands "epic/X -> epic Y exists" Y3 epic/y "$EY"

new_repo g18b no                                # no staging
M0="$(rp main)"; dirty b.txt; close_old N1
eq "$(head_br)" task/N1 "G18 no staging: HEAD on the own branch"
dirty z.txt
row_e3 "task/X -> epic none" N2 "integration branch task/N2" "git switch main"
g switch -q main; close_old N2
eq "$(head_br)" task/N2 "G18 no staging: second standalone task lands on its own branch"
eq "$(parents_of task/N2)" "$M0" "G18 no staging: second standalone task is cut from main"
dirty y.txt
row_e3 "task/X -> epic Y" Y1 "integration branch epic/y" "git switch main"
g switch -q main; row_lands "task/X -> epic Y" Y1 epic/y "$M0"
dirty a.txt
row_e3 "epic/Y (no staging) -> epic none" N3 "integration branch task/N3" "git switch main"

new_repo g18c yes                               # a leftover chain, epic Y absent
S1="$(rp staging)"; mk_chain run-1 T1 T2; CHAIN_TIP="$(rp HEAD)"; dirty y.txt
row_e3 "chain -> epic Y absent" Y1 "migrate_run_chain.sh" "Epic - Y"
run_in "$R" audit_run_chains.sh --repo "$R"; eq "$RC" 1 "G18 audit flags the chain"
mig --epic "Epic - Y"; eq "$RC" 0 "G18 migrate dry-run"
mig --epic "Epic - Y" --write --source-persona Executioner; eq "$RC" 0 "G18 migrate write (stderr: $ERR)"
row_lands "chain -> epic Y after migration" Y1 epic/y "$CHAIN_TIP"

new_repo g18d yes                               # a leftover chain, any other task
S1="$(rp staging)"; mk_chain run-1 T1; dirty b.txt
row_e3 "chain -> epic none" N1 "integration branch staging" "git switch staging"
hasnt "$ERR" "migrate_run_chain" "G18 chain -> epic none: migration tool not suggested"
g switch -q staging; row_lands "chain -> epic none" N1 staging "$S1"

new_repo g18e yes                               # overlap: N touches a file L changed
dirty a.txt; close_old X2
S1="$(rp staging)"; dirty a.txt
row_e3 "overlap" N3 "git switch staging"
B4="$(snap)"
if g switch -q staging 2>/dev/null; then fail "G18 overlap: git switch should refuse"; fi
eq "$(snap)" "$B4" "G18 overlap: nothing else changed after the refused switch"
ok "G18"

# ===========================================================================
# G19: landing recoverability, one case per landing failure point and atom
# ===========================================================================
LFN=0
lf_setup() { # lf_setup <ct|it>
  LFN=$((LFN + 1)); LF_ATOM="$1"
  new_repo "g19_$LFN" yes
  if [[ "$LF_ATOM" == ct ]]; then
    LF_TASK="LF_C$LFN"; mk_task "$LF_TASK" "$EPIC_S" x.txt; dirty x.txt
    LF_INTEG="epic/sandbox"
  else
    LF_TASK="LF_I$LFN"; mk_task "$LF_TASK" none x.txt
    g switch -q -c "task/$LF_TASK"; commit_local x.txt leftover "leftover work"
    LF_INTEG="staging"
  fi
  LF_B="task/$LF_TASK"
  LF_START="$(rp staging)"
}
lf_cmd() { if [[ "$LF_ATOM" == ct ]]; then ct "$R" "$LF_TASK"; else it "$R" "$LF_TASK"; fi; }
lf_pattern() { # lf_pattern <0..3>
  case "$1" in
    0) printf 'commit-tree*-p*' ;;
    1) printf 'update-ref refs/heads/%s *' "$LF_INTEG" ;;
    2) printf 'symbolic-ref HEAD refs/heads/%s' "$LF_INTEG" ;;
    3) printf 'branch -D %s' "$LF_B" ;;
  esac
}
trailer_on() { g log --first-parent --format=%B "$LF_INTEG" 2>/dev/null | grep -cx "Task-Commit: $1" || true; }
for atom in ct it; do
  for lf in 0 1 2 3; do
    lf_setup "$atom"
    I0="absent"; exists "$LF_INTEG" && I0="$(rp "$LF_INTEG")"
    INJECT="$(lf_pattern "$lf")" lf_cmd
    [[ -e "$MARK" ]] || fail "G19 $atom LF$lf: the injection did not fire"
    eq "$RC" 2 "G19 $atom LF$lf: exit code (stderr: $ERR)"
    has "$ERR" "E2: landing step $lf failed" "G19 $atom LF$lf: message"
    [[ -z "$OUT" ]] || fail "G19 $atom LF$lf: stdout must be empty"
    exists "$LF_B" || fail "G19 $atom LF$lf: the task branch must survive"
    T="$(rp "$LF_B")"
    case "$lf" in
      0|1)
        if [[ "$I0" == absent ]]; then if exists "$LF_INTEG"; then fail "G19 $atom LF$lf: integration branch must not exist"; fi
        else eq "$(rp "$LF_INTEG")" "$I0" "G19 $atom LF$lf: integration branch unchanged"; fi
        eq "$(head_br)" "$LF_B" "G19 $atom LF$lf: HEAD on the task branch" ;;
      2)
        eq "$(trailer_on "$T")" 1 "G19 $atom LF2: integration branch holds the squash"
        eq "$(head_br)" "$LF_B" "G19 $atom LF2: HEAD still on the task branch" ;;
      3)
        eq "$(trailer_on "$T")" 1 "G19 $atom LF3: integration branch holds the squash"
        eq "$(head_br)" "$LF_INTEG" "G19 $atom LF3: HEAD on the integration branch" ;;
    esac
    if [[ "$lf" == 1 ]]; then
      # variant: the integration branch moves before the re-run -> exit 3 by rule, nothing changed
      n="$(g commit-tree "$(g rev-parse "$LF_START^{tree}")" -p "$LF_START" -m moved)"
      g update-ref "refs/heads/$LF_INTEG" "$n"
      B4="$(snap)"
      INJECT="" lf_cmd
      expect_e3 "G19 $atom LF1 moved integration branch" "is not based on the tip of $LF_INTEG"
      eq "$(snap)" "$B4" "G19 $atom LF1 variant: nothing changed"
      g update-ref -d "refs/heads/$LF_INTEG"
      [[ "$I0" == absent ]] || g update-ref "refs/heads/$LF_INTEG" "$I0"
    fi
    INJECT="" lf_cmd
    eq "$RC" 0 "G19 $atom LF$lf: identical re-run (stderr: $ERR)"
    check_window "$GITLOG" "-"
    eq "$(trailer_on "$T")" 1 "G19 $atom LF$lf: exactly one squash carries Task-Commit"
    if exists "$LF_B"; then fail "G19 $atom LF$lf: task branch not deleted by the re-run"; fi
    eq "$(head_br)" "$LF_INTEG" "G19 $atom LF$lf: HEAD on the integration branch"
    eq "$(g rev-list --first-parent --count "$LF_INTEG..$LF_INTEG")" 0 "G19 $atom LF$lf: sanity"
    eq "$(g rev-parse "$LF_INTEG^{tree}")" "$(g rev-parse "$T^{tree}")" "G19 $atom LF$lf: tree equals the task tip tree"
  done
done
# P2 refusal: task already landed, integration branch moved on, HEAD on a recreated task branch
lf_setup ct
lf_cmd; eq "$RC" 0 "G19 P2 first close (stderr: $ERR)"
assert_landed "$LF_INTEG" "$LF_START" "$LF_TASK" "G19 P2"
T="$LAND_T"; S1="$(rp "$LF_INTEG")"
commit_local moved.txt moved "integration branch moved on"
g branch "$LF_B" "$T"
g switch -q "$LF_B"
B4="$(snap)"
lf_cmd
expect_e3 "G19 P2" "has moved on" "git switch $LF_INTEG"
eq "$(snap)" "$B4" "G19 P2: nothing changed"
g switch -q "$LF_INTEG"
lf_cmd; eq "$RC" 0 "G19 P2 re-run after the switch (stderr: $ERR)"
if exists "$LF_B"; then fail "G19 P2: branch not deleted by the re-run"; fi
ok "G19"

# ===========================================================================
# G17: statics and a ref-only landing
# ===========================================================================
for f in commit_task integrate_task lib_git_flow lib_epic migrate_run_chain audit_run_chains; do
  p="$SCRIPTS/$f.sh"
  RC=0; /bin/bash -n "$p" 2>"$TMP/syn" || RC=$?; eq "$RC" 0 "G17 /bin/bash -n $f.sh"
  hits="$(grep -nE "$BASH4" "$p" | grep -vE '^[0-9]+:[[:space:]]*#' || true)"; eq "$hits" "" "G17 no bash-4 constructs in $f.sh"
done
for f in commit_task integrate_task migrate_run_chain audit_run_chains; do
  eq "$(head -n 1 "$SCRIPTS/$f.sh")" "#!/usr/bin/env bash" "G17 shebang of $f.sh"
done
for f in commit_task integrate_task lib_git_flow migrate_run_chain audit_run_chains; do
  code="$(grep -v '^[[:space:]]*#' "$SCRIPTS/$f.sh" | sed -e 's/--force-remove//g')"
  for bad in 'git push' 'fetch' 'ls-remote' 'git reset' 'git stash' 'git clean' 'git rebase' 'git pull' 'git merge ' 'merge-tree' '--no-verify' '--detach' '--force'; do
    case "$code" in *"$bad"*) fail "G17 forbidden '$bad' in $f.sh" ;; esac
  done
  printf '%s\n' "$code" | grep -qE '(^|[^A-Za-z])gh ' && fail "G17 'gh ' invoked in $f.sh"
done
# (a) first-run lands: the window runs from the call that creates the task commit to the end
new_repo g17a yes
mk_task G17_E "$EPIC_S" x.txt; dirty x.txt; ct "$R" G17_E; eq "$RC" 0 "G17 epic close"; check_window "$GITLOG" commit
mk_task G17_S none y.txt; dirty y.txt; g switch -q staging; ct "$R" G17_S; eq "$RC" 0 "G17 staging close (stderr: $ERR)"; check_window "$GITLOG" commit
new_repo g17b yes
mk_task G17_I none x.txt; g switch -q -c task/G17_I; commit_local x.txt leftover "leftover"
it "$R" G17_I; eq "$RC" 0 "G17 integrate land (stderr: $ERR)"; check_window "$GITLOG" commit-tree
ok "G17"

# ===========================================================================
# G16 (DoD 6): no project name, deploy command or hosting provider in any file of this task
# ===========================================================================
# BEGIN-FIXTURE denylist
DENY="stagepass road-assist TiTan_LLM_OS claude-agent-kit nearest-address-codes Intuiscale intuiscale-landings couriers-notes couriers-social titan-proxy-bot titan-proxy-landings voice-bot mashov-tracker memcyco-scheduling Assistants vercel netlify heroku railway cloudflare deploy"
# END-FIXTURE denylist
if [[ -f "$REPO_ROOT/Orchestrator_Config.yaml" ]]; then
  LIVE_SCOPE="$(awk '/^scope:/ { s = 1; next } s && /^[[:space:]]+-/ { sub(/^[[:space:]]+-[[:space:]]*/, ""); sub(/[[:space:]]*#.*$/, ""); print; next } s { exit }' "$REPO_ROOT/Orchestrator_Config.yaml")"
  DENY="$DENY $(printf '%s' "$LIVE_SCOPE" | tr '\n' ' ')"
fi
# BEGIN-FIXTURE allowlist
ALLOW_LINES="tests/acceptance_commit_task.sh|KIT=\"\${KIT:-\$HOME/AI_Workflow/claude-agent-kit}\"
tests/test_worker_role_boundary.sh|KIT_ROOT_DIR=\"\${KIT_ROOT:-\$HOME/AI_Workflow/claude-agent-kit}\"
tests/test_worker_role_boundary.sh|  grep -qF 'claude-agent-kit' \"\$REPO_ROOT/.scripts/\$f.sh\" && fail \"\$f mentions claude-agent-kit\" || pass \"\$f does not mention claude-agent-kit\""
# END-FIXTURE allowlist
TOUCHED=".scripts/commit_task.sh .scripts/integrate_task.sh .scripts/lib_epic.sh .scripts/lib_git_flow.sh .scripts/migrate_run_chain.sh .scripts/audit_run_chains.sh tests/test_git_flow_integration_branch.sh tests/test_commit_task.sh tests/acceptance_commit_task.sh tests/test_integrate_task.sh tests/test_worker_role_boundary.sh tests/test_section_extent.sh tests/acceptance/Close_Commit_Task_Tests/_lib.sh tests/acceptance/Close_Commit_Task_Tests/test_dod1_same_commit.sh tests/acceptance/Close_Commit_Task_Tests/test_dod5_output_and_message.sh tests/acceptance/Commit_Task_Staging_Base_And_Per_Task_Branch/_lib.sh tests/acceptance/Commit_Task_Staging_Base_And_Per_Task_Branch/test_staging_and_orch_branches.sh tests/acceptance/Commit_Task_Staging_Base_And_Per_Task_Branch/test_static_guard_and_scope.sh tests/acceptance/Integrate_Task_Squash_Atom/_lib.sh tests/acceptance/Integrate_Task_Squash_Atom/test_acceptance.sh tests/acceptance/Commit_Task_Code_Fence_Awareness/_lib.sh tests/acceptance/Worker_Role_Boundary/_lib.sh"
PATTERN="$(printf '%s' "$DENY" | tr -s ' ' '\n' | grep . | sed 's/[][\.*^$]/\\&/g' | paste -sd'|' -)"
for rel in $TOUCHED; do
  file="$REPO_ROOT/$rel"
  [[ -f "$file" ]] || fail "G16 file of the task is missing: $rel"
  scan="$(awk -v self="$rel" '
    self == "tests/test_git_flow_integration_branch.sh" && /^# BEGIN-FIXTURE/ { skip = 1 }
    !skip { print }
    self == "tests/test_git_flow_integration_branch.sh" && /^# END-FIXTURE/ { skip = 0 }
  ' "$file" | grep -inwE "$PATTERN" || true)"
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    text="${hit#*:}"
    first="${text#"${text%%[![:space:]]*}"}"
    case "$first" in \#*) continue ;; esac
    allowed=0
    while IFS= read -r al; do
      [[ "${al%%|*}" == "$rel" && "${al#*|}" == "$text" ]] && allowed=1
    done <<< "$ALLOW_LINES"
    [[ "$allowed" -eq 1 ]] || fail "G16 $rel contains a denylisted word: $hit"
  done <<< "$scan"
done
eq "$("$REAL_GIT" -C "$REPO_ROOT" status --porcelain -- 03_Brain 01_Projects)" "" "G16 03_Brain and 01_Projects untouched"
ok "G16"

# ===========================================================================
# G7 (DoD 3): nothing pushed, nothing fetched, gh never called
# ===========================================================================
while read -r o st; do
  [[ -n "$o" ]] || continue
  eq "$(origin_state "$o")" "$st" "G7 origin $o unchanged"
done < "$TMP/origins"
[[ ! -e "$PUSHMARK" ]] || fail "G7 the pre-push hook ran"
while IFS= read -r line; do
  case "$(subcmd_of "$line")" in push|fetch|ls-remote|pull) fail "G7 git shim saw a network subcommand: $line" ;; esac
done < "$GITALL"
[[ -s "$GITALL" ]] || fail "G7 git shim log is empty (harness broken)"
[[ ! -s "$GHLOG" ]] || fail "G7 gh was invoked: $(cat "$GHLOG")"
ok "G7"

echo "SMOKE: OK"
