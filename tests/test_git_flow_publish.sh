#!/usr/bin/env bash
# test_git_flow_publish.sh
#
# Gateway suite of Git flow C (publish command, drift check and cleanup).
# Drives drift_check.sh, publish.sh, epic_switch_check.sh and lib_git_flow_publish.sh in
# sandbox repos (local bare origin, git shim that logs and injects failures, fake gh driven
# by state files). Every repo lives under mktemp; no real remote and no real gh is touched.
# The only access to the real vault repository is read-only (git diff / git show, static greps).
# GFP_SKIP_SUITES=1 skips the nested regression suites (aggregators use it to avoid duplicate runs)
# Cases C1..C14 follow the task spec. Exit 0, last line `SMOKE: OK`.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="$REPO_ROOT/.scripts"

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR TITAN_SESSION_ID TELEMETRY_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C GIT_TERMINAL_PROMPT=0

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
eq()   { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }
has()  { case "$1" in *"$2"*) ;; *) fail "$3 (missing '$2' in '$1')" ;; esac; }
hasnt() { case "$1" in *"$2"*) fail "$3 (unexpected '$2' in '$1')" ;; *) ;; esac; }
ok()   { echo "ok: $1"; }

REAL_GIT="$(command -v git)"
V="$TMP/vault"
mkdir -p "$V/.scripts" "$V/04_Logs/Telemetry" "$V/02_Tasks/Proj" "$V/99_Archive/Tasks/2026/Proj" "$TMP/shim" "$TMP/q"
for f in publish drift_check epic_switch_check lib_git_flow_publish lib_git_flow lib_epic lib_section \
         persona_check emit_telemetry queue_attention panel_guard run_gateway; do
  cp "$SCRIPTS/$f.sh" "$V/.scripts/"
done
chmod +x "$V/.scripts/"*.sh
printf '{\n  "persona": "Executioner",\n  "session_id": "gfp",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$V/.session_state.json"

GITLOG="$TMP/git.log"; GITALL="$TMP/git_all.log"; GHLOG="$TMP/gh.log"; GHALL="$TMP/gh_all.log"
MARK="$TMP/inject.mark"; GHSTATE="$TMP/ghstate"; GWFLAG="$TMP/gwflag"
: > "$GITLOG"; : > "$GITALL"; : > "$GHLOG"; : > "$GHALL"; mkdir -p "$GHSTATE" "$GWFLAG"

# git shim: logs every invocation and fails exactly once the first invocation whose full
# argument list matches the glob FAKE_GIT_FAIL_MATCH.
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
# fake gh: pr list reads open_<head> / merged_<head> state files, pr create appends to the open
# list and counts, fail_create makes the next pr create fail once.
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
echo "$*" >> "$GHLOG"
head=""; state=""; prev=""
for a in "$@"; do
  case "$prev" in --head) head="$a" ;; --state) state="$a" ;; esac
  prev="$a"
done
key="$(printf '%s' "$head" | tr '/' '_')"
case "$1 $2" in
  "pr list")
    if [ "$state" = open ]; then cat "$GHSTATE/open_$key" 2>/dev/null; else cat "$GHSTATE/merged_$key" 2>/dev/null; fi
    exit 0 ;;
  "pr create")
    if [ -e "$GHSTATE/fail_create" ]; then rm -f "$GHSTATE/fail_create"; echo "gh: injected create failure" >&2; exit 1; fi
    n="$(cat "$GHSTATE/count" 2>/dev/null || echo 0)"; n=$((n + 1)); echo "$n" > "$GHSTATE/count"
    echo "https://example.test/pr/$n" >> "$GHSTATE/open_$key"
    echo "https://example.test/pr/$n"
    exit 0 ;;
esac
exit 0
SHIM
chmod +x "$TMP/shim/git" "$TMP/shim/gh"

RC=0; OUT=""; ERR=""; INJECT=""
run_in() { # run_in <cwd> <script> args... -> RC OUT ERR; per-run git and gh logs
  local cwd="$1" sc="$2"; shift 2
  RC=0; : > "$GITLOG"; : > "$GHLOG"; rm -f "$MARK"
  (cd "$cwd" && env PATH="$TMP/shim:$PATH" GITLOG="$GITLOG" GHLOG="$GHLOG" GHSTATE="$GHSTATE" GWFLAG="$GWFLAG" \
      FAKE_GIT_FAIL_MATCH="$INJECT" FAKE_GIT_MARK="$MARK" /bin/bash "$V/.scripts/$sc" "$@") >"$TMP/out" 2>"$TMP/err" || RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
  cat "$GITLOG" >> "$GITALL"; cat "$GHLOG" >> "$GHALL"
  return 0
}

EPIC_S='[[Epic - Sandbox]]'
EPIC_O='[[Epic - Other]]'
R=""; O=""; Q=""
pub()  { run_in "$R" publish.sh "$@" --source-persona Executioner --queue-file "$Q"; }
pe()   { pub --mode epic --project Proj --epic "$EPIC_S" "$@"; }
pt()   { pub --mode tail --project Proj "$@"; }
pc()   { pub --mode cleanup --project Proj --epic "$EPIC_S" "$@"; }
pb()   { pub --mode backup --task-path "$V/02_Tasks/Proj/$1.md"; }
dc()   { run_in "$R" drift_check.sh --task-path "$V/02_Tasks/Proj/$1.md" "${@:2}"; }
sc()   { run_in "$R" epic_switch_check.sh --task-path "$V/02_Tasks/Proj/$1.md"; }

g() { "$REAL_GIT" -C "$R" "$@"; }
ident() { "$REAL_GIT" -C "$1" config user.name Test; "$REAL_GIT" -C "$1" config user.email test@example.com; }
origin_state() { { "$REAL_GIT" --git-dir="$1" for-each-ref; find "$1/objects" -type f | wc -l; } | cksum; }
rp() { g rev-parse "$1"; }
parents_of() { g rev-list --parents -n 1 "$1" | cut -d' ' -f2-; }
head_br() { g symbolic-ref --short HEAD; }
exists() { g show-ref --verify --quiet "refs/heads/$1"; }
rexists() { g show-ref --verify --quiet "refs/remotes/origin/$1"; }
snap() { { g for-each-ref --format='%(refname) %(objectname)'; g symbolic-ref -q HEAD || echo detached
           g ls-files -s | cksum; g status --porcelain
           (cd "$R" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 cksum); } | cksum; }
gitfiles() { (cd "$R/.git" && find . -type f -print0 | sort -z | xargs -0 cksum | cksum; find . -type f | sort | cksum); }
nobjects() { find "$R/.git/objects" -type f | wc -l | tr -d ' '; }
entries() { if [[ -f "$Q" ]]; then grep -c "$1" "$Q" || true; else echo 0; fi; }
pr_count() { cat "$GHSTATE/count" 2>/dev/null || echo 0; }
log_has_sub() { # log_has_sub <log> <subcommand>
  local line
  while IFS= read -r line; do [[ "$(subcmd_of "$line")" == "$2" ]] && return 0; done < "$1"
  return 1
}

subcmd_of() {
  local w skip=0
  set -f
  for w in $1; do
    if [[ "$skip" -eq 1 ]]; then skip=0; continue; fi
    case "$w" in -C|-c|--git-dir|--work-tree) skip=1 ;; -*) ;; *) printf '%s' "$w"; set +f; return 0 ;; esac
  done
  set +f
}

: > "$TMP/origin_mains"
# new_repo <name> <staging yes|no> -> R, O, Q. HEAD on staging when it exists, else on main.
new_repo() {
  local name="$1" st="$2" f n
  R="$TMP/$name/repo"; O="$TMP/$name/origin.git"; Q="$TMP/q/$name.md"
  rm -f "$Q" "$V/02_Tasks/Proj/"*.md "$V/99_Archive/Tasks/2026/Proj/"*.md
  rm -rf "$V/04_Logs/Orchestrator" "$GHSTATE" "$GWFLAG"; mkdir -p "$GHSTATE" "$GWFLAG"
  mkdir -p "$R/tests"
  "$REAL_GIT" init -q -b main "$R"; ident "$R"
  for f in a.txt b.txt x.txt y.txt z.txt; do printf '%s0\n' "$f" > "$R/$f"; done
  for n in 1 2 3 4 5; do
    printf '#!/bin/bash\necho %s >> "$GWFLAG/runs.log"\nif [ -e "$GWFLAG/red_%s" ]; then echo "gateway %s is red"; exit 1; fi\necho "gateway %s green"\nexit 0\n' "$n" "$n" "$n" "$n" > "$R/tests/gw_$n.sh"
  done
  g add -A; g commit -q -m init
  "$REAL_GIT" init -q --bare -b main "$O"
  g remote add origin "$O"; g push -q -u origin main; g remote set-head origin main >/dev/null
  if [[ "$st" == yes ]]; then
    g switch -q -c staging; printf 'stg\n' > "$R/stg.txt"; g add -A; g commit -q -m stg-base
    g push -q -u origin staging
  fi
  printf '%s %s\n' "$O" "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)" >> "$TMP/origin_mains"
}

# mk_task <Name> <epic value> <status> <gateway: N | na> [archive]
mk_task() {
  local name="$1" epic="$2" status="$3" gw="$4" dir="$V/02_Tasks/Proj" cmd
  [[ "${5:-}" == archive ]] && dir="$V/99_Archive/Tasks/2026/Proj"
  if [[ "$gw" == na ]]; then cmd='n/a - no automated check'; else cmd="\`bash tests/gw_$gw.sh\`"; fi
  printf -- '---\nproject: [[Proj]]\nepic: %s\nstatus: %s\n---\n\n# Task: %s\n\n## 🧪 Verification Gateway\n- **Test Command:** %s\n\n## 📐 Spec\n\n### Files touched\n- [EDIT] `x.txt`\n' \
    "$epic" "$status" "$name" "$cmd" > "$dir/$name.md"
}
# land <branch> <task> <file> <content>: plain commit with the trailer the landing atoms write
land() {
  g switch -q "$1"; printf '%s\n' "$4" > "$R/$3"; g add -A
  g commit -q -m "task $2" -m "Task-Branch: task/$2"
}
commit_local() { printf '%s\n' "$2" > "$R/$1"; g add -A; g commit -q -m "$3"; }
dirty() { local f; for f in "$@"; do printf 'dirty-%s\n' "$RANDOM" >> "$R/$f"; done; }

# setup_epic_staging <name>: epic/sandbox with two done tasks (x.txt, y.txt), staging advanced by
# one epic: none commit (z.txt), an n/a epic task, a task of another epic. HEAD ends on the epic.
setup_epic_staging() {
  new_repo "$1" yes
  g switch -q -c epic/sandbox
  land epic/sandbox T_e1 x.txt epic-x1
  land epic/sandbox T_e2 y.txt epic-y1
  land staging T_s1 z.txt stg-z1
  g switch -q epic/sandbox
  mk_task T_e1 "$EPIC_S" done 1; mk_task T_e2 "$EPIC_S" done 2
  mk_task T_s1 none done 3 archive
  mk_task T_na "$EPIC_S" done na
  mk_task T_o "$EPIC_O" in_progress 5
}

# expect_fail <label> <rc> <needle>...: exit code, exactly one stderr line, needles in it
expect_fail() {
  local label="$1" rc="$2" n; shift 2
  eq "$RC" "$rc" "$label: exit code (stderr: $ERR)"
  eq "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1 "$label: one stderr line ($ERR)"
  for n in "$@"; do has "$ERR" "$n" "$label: stderr"; done
}
expect_ok() { eq "$RC" 0 "$1: exit code (stderr: $ERR)"; }

# assert_published <label> <E0> <S0> <T1> <T2> <MAIN0> <OMAIN0>: the finished state of C3
assert_published() {
  local label="$1" e0="$2" s0="$3" t1="$4" t2="$5" main0="$6" omain0="$7" m s
  m="$(rp refs/published/epic/sandbox)"; s="$(rp staging)"
  eq "$(parents_of staging)" "$s0 $m" "$label: staging tip is one merge of (old staging, epic tip)"
  has "$(g log -1 --format=%B staging)" "Epic-Branch: epic/sandbox" "$label: Epic-Branch trailer"
  eq "$(g rev-parse "staging^{tree}")" "$(g rev-parse "$m^{tree}")" "$label: merge tree equals the epic tip tree"
  eq "$(g rev-list --merges --first-parent "$m" "^$e0" | wc -l | tr -d ' ')" 1 "$label: exactly one back-merge on the epic branch"
  eq "$(parents_of "$(g rev-list --merges --first-parent "$m" "^$e0")")" "$e0 $s0" "$label: back-merge parents (old epic tip, staging tip)"
  g merge-base --is-ancestor "$t1" "$m" || fail "$label: task 1 commit not an ancestor (rebased?)"
  g merge-base --is-ancestor "$t2" "$m" || fail "$label: task 2 commit not an ancestor (rebased?)"
  eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)" "$s" "$label: origin staging equals local staging"
  eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)" "$omain0" "$label: origin main unchanged"
  eq "$(rp main)" "$main0" "$label: local main unchanged"
  if exists epic/sandbox; then fail "$label: epic branch still exists"; fi
  eq "$(head_br)" staging "$label: HEAD on staging"
  eq "$(pr_count)" 1 "$label: exactly one PR created"
}

BASH4='declare -A|local -A|typeset -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^|,|\^)\}|\|&|&>>|coproc|\$\{[A-Za-z_]+@[UuLlQEPAa]\}|;;&|;&|\[\[ -v |printf -v|wait -n|\$EPOCHSECONDS|\$EPOCHREALTIME|\$SRANDOM|\$BASH_ARGV0'

# ===========================================================================
# C1 drift, no conflict (DoD 1)
# ===========================================================================
new_repo c1 yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1
land staging T_s1 z.txt stg-z1
g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" in_progress 1
S_BEFORE="$(snap)"; F_BEFORE="$(gitfiles)"; N_BEFORE="$(nobjects)"
dc T_e1 --run-id r1 --queue-file "$Q"
expect_ok "C1"
eq "$OUT" "" "C1 stdout empty"; eq "$ERR" "" "C1 stderr empty"
eq "$(snap)" "$S_BEFORE" "C1 snap unchanged"
eq "$(gitfiles)" "$F_BEFORE" "C1 .git listing and contents unchanged"
eq "$(nobjects)" "$N_BEFORE" "C1 object count unchanged"
[[ ! -e "$Q" ]] || fail "C1 queue file must stay absent"
for bad in status merge switch update-ref push fetch checkout; do
  if log_has_sub "$GITLOG" "$bad"; then fail "C1 shim saw '$bad': $(cat "$GITLOG")"; fi
done
[[ -s "$GITLOG" ]] || fail "C1 shim log empty (harness broken)"
ok "C1"

# ===========================================================================
# C2 drift, real conflict (DoD 1)
# ===========================================================================
new_repo c2 yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-version
land staging T_s1 x.txt stg-version
g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" in_progress 1
S_BEFORE="$(snap)"; F_BEFORE="$(gitfiles)"
ST1="$(rp staging)"
dc T_e1 --run-id r1 --queue-file "$Q"
expect_ok "C2"
eq "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 1 "C2 one stdout line"
has "$OUT" "DRIFT: epic/sandbox conflicts with staging ${ST1:0:7} (x.txt); queued drift_conflict" "C2 DRIFT line"
eq "$(entries '^- \[ \]')" 1 "C2 one open entry"
ENTRY="$(grep '^- \[ \]' "$Q")"
has "$ENTRY" "state: drift_conflict" "C2 state"; has "$ENTRY" "[[Epic - Sandbox]]" "C2 epic name"
has "$ENTRY" "base-tip: $ST1" "C2 full base tip"
eq "$(snap)" "$S_BEFORE" "C2 snap unchanged"
eq "$(gitfiles)" "$F_BEFORE" "C2 .git listing and contents unchanged"
# C2b once per base tip
dc T_e1 --run-id r1 --queue-file "$Q"; expect_ok "C2b same run"; eq "$OUT" "" "C2b same run stdout"
dc T_e1 --run-id r2 --queue-file "$Q"; expect_ok "C2b other run"; eq "$OUT" "" "C2b other run stdout"
eq "$(entries 'state: drift_conflict')" 1 "C2b still one entry"
sed -i.bak 's/^- \[ \]/- [x]/' "$Q"; rm -f "$Q.bak"
dc T_e1 --run-id r3 --queue-file "$Q"; expect_ok "C2b resolved"; eq "$OUT" "" "C2b resolved entry is not raised again"
eq "$(entries 'state: drift_conflict')" 1 "C2b no entry after resolution"
# C2c new base tip, still conflicting
land staging T_s2 x.txt stg-version-2; g switch -q epic/sandbox
ST2="$(rp staging)"
dc T_e1 --run-id r3 --queue-file "$Q"; expect_ok "C2c"
has "$OUT" "DRIFT:" "C2c DRIFT line"
eq "$(entries 'state: drift_conflict')" 2 "C2c second entry"
eq "$(grep -c "base-tip: $ST2" "$Q")" 1 "C2c entry carries the new tip"
# C2d nothing to check
N0="$(entries 'state: drift_conflict')"
mk_task T_n none in_progress 1; mk_task T_x "$EPIC_O" in_progress 1
printf -- '---\nproject: [[Proj]]\nepic: Foo/Bar\nstatus: in_progress\n---\n# t\n' > "$V/02_Tasks/Proj/T_bad.md"
dc T_n --run-id r4 --queue-file "$Q"; expect_ok "C2d none"; eq "$OUT" "" "C2d none stdout"
dc T_x --run-id r4 --queue-file "$Q"; expect_ok "C2d absent epic branch"; eq "$OUT" "" "C2d absent branch stdout"; eq "$ERR" "" "C2d absent branch stderr"
dc T_bad --run-id r4 --queue-file "$Q"; expect_ok "C2d invalid epic"; eq "$OUT" "" "C2d invalid stdout"
has "$ERR" "WARN: drift check skipped:" "C2d invalid WARN"
eq "$(entries 'state: drift_conflict')" "$N0" "C2d no new entry"
# C2e queue write fails
mkdir -p "$TMP/ro"; chmod 555 "$TMP/ro"
dc T_e1 --run-id r5 --queue-file "$TMP/ro/Needs_Attention.md"
chmod 755 "$TMP/ro"
expect_ok "C2e"
eq "$OUT" "" "C2e stdout empty"
eq "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1 "C2e one stderr line"
has "$ERR" "WARN: drift check skipped:" "C2e WARN"
ok "C2"

# ===========================================================================
# C3 epic mode, staging (DoD 2)
# ===========================================================================
setup_epic_staging c3
E0="$(rp epic/sandbox)"; S0="$(rp staging)"; T1="$(rp "epic/sandbox~1")"; T2="$E0"
MAIN0="$(rp main)"; OMAIN0="$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)"
: > "$GWFLAG/runs.log"
pe
expect_ok "C3 (stdout: $OUT)"
has "$OUT" "PUBLISH_STATE=published" "C3 state"
eq "$(printf '%s\n' "$OUT" | head -n 1)" "PUBLISH_MODE=epic" "C3 first line"
has "$OUT" "PUBLISH_BRANCH=staging" "C3 branch"
has "$OUT" "RELEASE_PR=https://example.test/pr/1" "C3 RELEASE_PR"
for t in T_e1 T_e2 T_s1; do has "$OUT" "GATEWAY: $t exit 0" "C3 gateway $t"; done
has "$OUT" "GATEWAY_SKIPPED: T_na (n/a)" "C3 skipped n/a"
eq "$(sort "$GWFLAG/runs.log" | tr '\n' ' ')" "1 2 3 " "C3 each gateway ran exactly once"
assert_published "C3" "$E0" "$S0" "$T1" "$T2" "$MAIN0" "$OMAIN0"
eq "$(grep -c '^pr list' "$GHLOG")" 1 "C3 one pr list"
eq "$(grep -c '^pr create --head staging --base main' "$GHLOG")" 1 "C3 one pr create staging to main"
if rexists epic/sandbox; then fail "C3 no remote epic branch expected"; fi
grep -rq '"publish"' "$V/04_Logs/Telemetry" || fail "C3 telemetry record for publish"
S_AFTER="$(snap)"; PRC="$(pr_count)"
pe
expect_ok "C3 re-run"
has "$OUT" "PUBLISH_STATE=already-published" "C3 re-run state"
eq "$(snap)" "$S_AFTER" "C3 re-run changes nothing"
if log_has_sub "$GITLOG" push; then fail "C3 re-run pushed"; fi
eq "$(pr_count)" "$PRC" "C3 re-run created no PR"; eq "$(grep -c . "$GHLOG")" 0 "C3 re-run called no gh"
ok "C3"

# C3b: remote backup branch deleted, open PR reused
setup_epic_staging c3b
g push -q origin epic/sandbox; g switch -q epic/sandbox
rexists epic/sandbox || fail "C3b fixture: remote tracking ref"
echo "https://example.test/pr/existing" > "$GHSTATE/open_staging"
pe
expect_ok "C3b (stderr: $ERR)"
has "$OUT" "RELEASE_PR=https://example.test/pr/existing" "C3b reuses the open PR"
eq "$(pr_count)" 0 "C3b no pr create"
if grep -q '^pr create' "$GHLOG"; then fail "C3b pr create called"; fi
has "$(cat "$GITLOG")" "push origin --delete refs/heads/epic/sandbox" "C3b remote branch deleted by push --delete"
if "$REAL_GIT" --git-dir="$O" show-ref --verify --quiet refs/heads/epic/sandbox; then fail "C3b origin still has epic/sandbox"; fi
if exists epic/sandbox; then fail "C3b local branch remains"; fi
ok "C3b"

# C3c: cleanup guard, staging project (DoD 5)
setup_epic_staging c3c
g push -q origin epic/sandbox; g switch -q epic/sandbox
SB="$(snap)"; OB="$(origin_state "$O")"
pc
expect_fail "C3c unpublished" 3 "not published"
eq "$(snap)" "$SB" "C3c snap unchanged"; eq "$(origin_state "$O")" "$OB" "C3c origin unchanged"
exists epic/sandbox || fail "C3c local branch must remain"
"$REAL_GIT" --git-dir="$O" show-ref --verify --quiet refs/heads/epic/sandbox || fail "C3c remote branch must remain"
if log_has_sub "$GITLOG" push; then fail "C3c push in shim log"; fi
if grep -q 'branch -D' "$GITLOG"; then fail "C3c branch -D in shim log"; fi
g update-ref refs/published/epic/sandbox "$(rp epic/sandbox)"
SB="$(snap)"
pc
expect_fail "C3c HEAD on epic" 3 "git switch staging"
eq "$(snap)" "$SB" "C3c HEAD on epic changes nothing"; eq "$(origin_state "$O")" "$OB" "C3c origin unchanged (HEAD on epic)"
g switch -q staging
pc
expect_ok "C3c cleanup"
has "$OUT" "PUBLISH_STATE=cleaned" "C3c cleaned"
if exists epic/sandbox; then fail "C3c local branch remains"; fi
if "$REAL_GIT" --git-dir="$O" show-ref --verify --quiet refs/heads/epic/sandbox; then fail "C3c remote branch remains"; fi
pc; expect_ok "C3c re-run"; has "$OUT" "PUBLISH_STATE=already-cleaned" "C3c already-cleaned"
ok "C3c"

# ===========================================================================
# C4 epic mode, no staging (DoD 2)
# ===========================================================================
new_repo c4 no
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1
land main T_m1 z.txt main-z1
g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1
E0="$(rp epic/sandbox)"; MAIN0="$(rp main)"; OMAIN0="$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)"
pc
expect_fail "C4 cleanup before publication" 3 "not published"
pe
expect_ok "C4 (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C4 state"; has "$OUT" "PUBLISH_BRANCH=epic/sandbox" "C4 branch"
has "$OUT" "RELEASE_PR=https://example.test/pr/1" "C4 PR"
eq "$(parents_of epic/sandbox)" "$E0 $MAIN0" "C4 back-merge of main into the epic branch"
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/epic/sandbox)" "$(rp epic/sandbox)" "C4 origin has the epic branch"
eq "$(grep -c '^pr create --head epic/sandbox --base main' "$GHLOG")" 1 "C4 PR from epic to main"
eq "$(rp main)" "$MAIN0" "C4 local main unchanged"; eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)" "$OMAIN0" "C4 origin main unchanged"
eq "$(rp refs/published/epic/sandbox)" "$(rp epic/sandbox)" "C4 marker at the epic tip"
eq "$(head_br)" "epic/sandbox" "C4 HEAD stays on the epic branch"
pe; expect_ok "C4 re-run"; has "$OUT" "PUBLISH_STATE=already-published" "C4 re-run state"
g switch -q main
pc
expect_fail "C4 cleanup before the merge" 3 "not merged"
exists epic/sandbox || fail "C4 branch must remain (not merged)"
g switch -q epic/sandbox
echo "$(rp epic/sandbox)" > "$GHSTATE/merged_epic_sandbox"
SB="$(snap)"
pc
expect_fail "C4 cleanup with HEAD on the epic" 3 "git switch main"
eq "$(snap)" "$SB" "C4 HEAD on epic changes nothing"
g switch -q main
pc
expect_ok "C4 cleanup"; has "$OUT" "PUBLISH_STATE=cleaned" "C4 cleaned"
if exists epic/sandbox; then fail "C4 local branch remains"; fi
if "$REAL_GIT" --git-dir="$O" show-ref --verify --quiet refs/heads/epic/sandbox; then fail "C4 remote branch remains"; fi
pc; expect_ok "C4 cleanup re-run"; has "$OUT" "PUBLISH_STATE=already-cleaned" "C4 already-cleaned"
ok "C4"

# ===========================================================================
# C5 tail mode (DoD 2)
# ===========================================================================
new_repo c5 yes
land staging T_s1 x.txt s1; land staging T_s2 y.txt s2
mk_task T_s1 none done 1; mk_task T_s2 none done 2 archive
: > "$GWFLAG/runs.log"
pt
expect_ok "C5 (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C5 state"
has "$OUT" "GATEWAY: T_s1 exit 0" "C5 gateway 1"; has "$OUT" "GATEWAY: T_s2 exit 0" "C5 gateway 2"
eq "$(sort "$GWFLAG/runs.log" | tr '\n' ' ')" "1 2 " "C5 both gateways ran"
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)" "$(rp staging)" "C5 staging pushed"
eq "$(grep -c '^pr create --head staging --base main' "$GHLOG")" 1 "C5 PR created"
land staging T_s3 z.txt s3; mk_task T_s3 none done 3
: > "$GWFLAG/runs.log"
pt
expect_ok "C5 re-run with one more commit"
eq "$(sort "$GWFLAG/runs.log" | tr '\n' ' ')" "3 " "C5 only the new gateway ran"
if grep -q '^pr create' "$GHLOG"; then fail "C5 PR must be reused"; fi
eq "$(pr_count)" 1 "C5 one PR in total"
has "$OUT" "RELEASE_PR=https://example.test/pr/1" "C5 reuses the PR"
pt
expect_ok "C5 nothing ahead"; has "$OUT" "PUBLISH_STATE=nothing-to-publish" "C5 nothing-to-publish"
commit_local a.txt untrailered "no trailer here"
BAD="$(rp staging)"; OB="$(origin_state "$O")"
pt
expect_fail "C5 untrailered commit" 3 "${BAD:0:7}"
eq "$(origin_state "$O")" "$OB" "C5 nothing pushed"
new_repo c5b no
pt
expect_fail "C5 no staging" 3 "staging"
# nothing ahead, staging tip already in the default branch, no PR: nothing to publish, no PR due
new_repo c5d yes
g push -q origin staging:main; g branch -q -f main staging
sed -i.bak '$d' "$TMP/origin_mains"; rm -f "$TMP/origin_mains.bak"
printf '%s %s\n' "$O" "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)" >> "$TMP/origin_mains"
pt
expect_ok "C5 staging inside main"; has "$OUT" "PUBLISH_STATE=nothing-to-publish" "C5 staging inside main: nothing-to-publish"
if grep -q '^pr create' "$GHLOG"; then fail "C5 staging inside main: pr create called"; fi
# a two-parent merge on staging whose parents are both unreachable from origin/staging is not a sync merge
new_repo c5e yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1
g switch -q -c side; commit_local side.txt side "side work"; g switch -q staging
land staging T_s2 y.txt s2; mk_task T_s2 none done 2
g merge --no-ff -q -m "merge side, no trailer" side
BADM="$(rp staging)"; OB="$(origin_state "$O")"
pt
expect_fail "C5 true merge without trailer" 3 "${BADM:0:7}"
eq "$(origin_state "$O")" "$OB" "C5 true merge: nothing pushed"
ok "C5"

# ===========================================================================
# C5b tail-mode PR resume (DoD 2; the validator's reproduction of the critical finding)
# ===========================================================================
new_repo c5r yes
land staging T_s1 x.txt s1; land staging T_s2 y.txt s2
mk_task T_s1 none done 1; mk_task T_s2 none done 2 archive
: > "$GHSTATE/fail_create"
pt
expect_fail "C5b first run" 2 "pr create"
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)" "$(rp staging)" "C5b origin staging equals local staging"
eq "$(pr_count)" 0 "C5b no PR yet"
: > "$GWFLAG/runs.log"
pt
expect_ok "C5b identical re-run (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C5b re-run publishes"; hasnt "$OUT" "nothing-to-publish" "C5b re-run is not a no-op"
has "$OUT" "RELEASE_PR=https://example.test/pr/1" "C5b re-run prints the PR"
eq "$(grep -c '^pr create --head staging --base main' "$GHLOG")" 1 "C5b exactly one pr create"
eq "$(pr_count)" 1 "C5b one PR in total"
eq "$(grep -c . "$GWFLAG/runs.log")" 0 "C5b no gateway re-run"
if log_has_sub "$GITLOG" push; then fail "C5b re-run pushed"; fi
pt
expect_ok "C5b third run"; has "$OUT" "PUBLISH_STATE=nothing-to-publish" "C5b third run is nothing-to-publish"
eq "$(pr_count)" 1 "C5b third run created no PR"
ok "C5b"

# ===========================================================================
# C5c tail mode rejected push, then sync merge (DoD 3)
# ===========================================================================
new_repo c5c yes
land staging T_s1 x.txt s1; land staging T_s2 y.txt s2
mk_task T_s1 none done 1; mk_task T_s2 none done 2 archive
git clone -q "$O" "$TMP/clone5c" 2>/dev/null; ident "$TMP/clone5c"
"$REAL_GIT" -C "$TMP/clone5c" switch -q staging
printf 'foreign\n' > "$TMP/clone5c/foreign.txt"; "$REAL_GIT" -C "$TMP/clone5c" add -A; "$REAL_GIT" -C "$TMP/clone5c" commit -q -m foreign
"$REAL_GIT" -C "$TMP/clone5c" push -q origin staging
FOREIGN="$("$REAL_GIT" -C "$TMP/clone5c" rev-parse HEAD)"; OB="$(origin_state "$O")"
pt
expect_fail "C5c rejected push" 8 "E8:" "git fetch origin staging" "sync merge"
eq "$(entries 'state: publish_gate')" 1 "C5c one publish_gate entry"
eq "$(origin_state "$O")" "$OB" "C5c origin untouched"
g fetch -q origin staging; g merge --no-ff -q -m "sync origin/staging" origin/staging
pt
expect_ok "C5c identical re-run after the sync merge (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C5c published"
eq "$(printf '%s\n' "$OUT" | grep -c '^GATEWAY: ')" 2 "C5c the sync merge is neither mapped nor gated"
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)" "$(rp staging)" "C5c origin staging equals local staging"
g merge-base --is-ancestor "$FOREIGN" staging || fail "C5c foreign commit not an ancestor"
ok "C5c"

# ===========================================================================
# C5d sync merge is exactly the remedy merge (DoD 3; N1)
# ===========================================================================
new_repo c5dn yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1
g push -q origin staging
g switch -q -c feat; commit_local feat.txt feat "feat work, no trailer"; g switch -q staging
g merge --no-ff -q -m "merge feat, no trailer" feat
BADM="$(rp staging)"; SB="$(snap)"; OB="$(origin_state "$O")"
pt
expect_fail "C5d tail: merge of a foreign branch on the origin tip" 3 "${BADM:0:7}"
eq "$(origin_state "$O")" "$OB" "C5d tail: nothing pushed"; eq "$(snap)" "$SB" "C5d tail: nothing changed"
setup_epic_staging c5de
g push -q origin staging
g switch -q -c feat main; commit_local feat.txt feat "feat work, no trailer"; g switch -q staging
g merge --no-ff -q -m "merge feat, no trailer" feat; g switch -q epic/sandbox
BADM="$(rp staging)"; SB="$(snap)"; OB="$(origin_state "$O")"
pe
expect_fail "C5d epic: merge of a foreign branch on the origin tip" 3 "${BADM:0:7}"
eq "$(origin_state "$O")" "$OB" "C5d epic: nothing pushed"; eq "$(snap)" "$SB" "C5d epic: nothing changed"
ok "C5d"

# ===========================================================================
# C5e tail mode after a merged Release PR, stale local default branch (DoD 2; N2)
# ===========================================================================
new_repo c5em yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1
g push -q origin staging
printf '%s\n' "$(rp staging)" > "$GHSTATE/merged_staging"
pt
expect_ok "C5e merged PR with the staging tip as head (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=nothing-to-publish" "C5e nothing-to-publish"
if grep -q '^pr create' "$GHLOG"; then fail "C5e pr create called"; fi
printf '%s\n' "0000000000000000000000000000000000000000" > "$GHSTATE/merged_staging"
: > "$GHSTATE/fail_create"
pt
expect_fail "C5e merged PR with another head, create fails" 2 "pr create" "local main may be behind origin/main" "update"
ok "C5e"

# ===========================================================================
# C6 red gateway (DoD 3)
# ===========================================================================
setup_epic_staging c6
S0="$(rp staging)"; OB="$(origin_state "$O")"
: > "$GWFLAG/red_1"
pe
expect_fail "C6 first red" 5 "E5:" "T_e1"
has "$OUT" "GATEWAY: T_e1 exit 1" "C6 red gateway line"; has "$OUT" "--- GATEWAY OUTPUT T_e1 ---" "C6 output header"
has "$OUT" "gateway 1 is red" "C6 red output"
eq "$(origin_state "$O")" "$OB" "C6 nothing pushed"; eq "$(rp staging)" "$S0" "C6 staging unchanged"
eq "$(cat "$V/04_Logs/Orchestrator/.publish_repair")" "epic/sandbox@$S0" "C6 repair key"
rm -f "$GWFLAG/red_1"
mk_task T_fix "$EPIC_S" done 4; land epic/sandbox T_fix a.txt fixed
pe
expect_ok "C6 re-run after the fix (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C6 published"; has "$OUT" "GATEWAY: T_fix exit 0" "C6 fix gateway ran"
ok "C6 epic"
setup_epic_staging c6b
S0="$(rp staging)"; OB="$(origin_state "$O")"
: > "$GWFLAG/red_1"
pe; expect_fail "C6b first" 5 "E5:"
pe; expect_fail "C6b second" 8 "E8:"
eq "$(entries 'state: publish_gate')" 1 "C6b one publish_gate entry"
has "$(grep 'publish_gate' "$Q")" "[[Epic - Sandbox]]" "C6b entry names the epic"
eq "$(origin_state "$O")" "$OB" "C6b nothing pushed"; eq "$(rp staging)" "$S0" "C6b no merge into staging"
ok "C6 twice"
new_repo c6c yes
land staging T_s1 x.txt s1; mk_task T_s1 none done 1
OT="$(rp origin/staging)"; OB="$(origin_state "$O")"
: > "$GWFLAG/red_1"
pt; expect_fail "C6c first" 5 "E5:"
eq "$(cat "$V/04_Logs/Orchestrator/.publish_repair")" "staging@$OT" "C6c tail repair key"
pt; expect_fail "C6c second" 8 "E8:"
eq "$(entries 'state: publish_gate')" 1 "C6c one entry"; has "$(grep 'publish_gate' "$Q")" "[[Proj]]" "C6c entry names the project"
eq "$(origin_state "$O")" "$OB" "C6c nothing pushed"
ok "C6"

# ===========================================================================
# C7 merge conflict (DoD 3)
# ===========================================================================
new_repo c7 yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-version
land staging T_s1 x.txt stg-version
g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1; mk_task T_s1 none done 3 archive
SB="$(snap)"; NB="$(nobjects)"
pe
expect_fail "C7 first run" 6 "E6:" "git merge --no-ff staging" "x.txt"
eq "$(snap)" "$SB" "C7 snap unchanged"; eq "$(nobjects)" "$NB" "C7 object count unchanged"
if g rev-parse -q --verify MERGE_HEAD >/dev/null; then fail "C7 MERGE_HEAD present"; fi
g merge --no-ff -q staging >/dev/null 2>&1 || true
printf 'resolved\n' > "$R/x.txt"; g add x.txt; g commit -q --no-edit
ETIP="$(rp epic/sandbox)"
pe
expect_fail "C7 re-run after the attempt" 7 "E7:" "$ETIP"
has "$OUT" "GATEWAY: T_e1 exit 0" "C7 gateway ran before the validator refusal"
pe --validated 0000000000000000000000000000000000000000
expect_fail "C7 other sha" 7 "E7:"
pe --validated "$ETIP"
expect_ok "C7 validated (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C7 published"
ok "C7 resolved"
new_repo c7b yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-version
land staging T_s1 x.txt stg-version
g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1; mk_task T_s1 none done 3 archive
pe; expect_fail "C7b first" 6 "E6:"
pe; expect_fail "C7b second" 8 "E8:"
eq "$(entries 'state: publish_gate')" 1 "C7b one publish_gate entry"
ok "C7"

# C7b: the validator gate covers every first-parent merge on the epic branch, not only the newest
new_repo c7c yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-version
land staging T_s1 x.txt stg-version
g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1; mk_task T_s1 none done 3 archive
pe; expect_fail "C7b first" 6 "E6:"
g merge --no-ff -q staging >/dev/null 2>&1 || true
printf 'resolved\n' > "$R/x.txt"; g add x.txt; g commit -q --no-edit
HAND="$(rp epic/sandbox)"
pe; expect_fail "C7b hand-resolved merge" 7 "E7:" "$HAND"
land staging T_s2 z.txt stg-z2; mk_task T_s2 none done 2 archive; g switch -q epic/sandbox
pe
expect_fail "C7b clean second back-merge still needs the validator" 7 "E7:" "${HAND:0:7}"
has "$OUT" "GATEWAY: T_e1 exit 0" "C7b gateway ran before the refusal"
eq "$(g rev-list --first-parent --merges staging..epic/sandbox | wc -l | tr -d ' ')" 2 "C7b two merges on the epic branch"
pe --validated "$HAND"
expect_fail "C7b old tip as --validated" 7 "E7:"
NEWTIP="$(rp epic/sandbox)"
pe --validated "$NEWTIP"
expect_ok "C7b validated new tip (stderr: $ERR)"; has "$OUT" "PUBLISH_STATE=published" "C7b published"
ok "C7b"

# ===========================================================================
# C8 failure points (DoD 2 and 3)
# ===========================================================================
# c8_case <label> <inject glob> <stderr needle> <resume has no merge: 0|1> <start HEAD: epic|staging> <pre: remote|gh|none>
c8_case() {
  local label="$1" inj="$2" needle="$3" nomerge="$4" start="$5" pre="$6" e0 s0 t1 t2 main0 omain0 line
  setup_epic_staging "c8_$label"
  e0="$(rp epic/sandbox)"; s0="$(rp staging)"; t1="$(rp "epic/sandbox~1")"; t2="$e0"
  main0="$(rp main)"; omain0="$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)"
  [[ "$pre" == remote ]] && { g push -q origin epic/sandbox; g switch -q epic/sandbox; }
  [[ "$start" == staging ]] && g switch -q staging
  [[ "$pre" == gh ]] && : > "$GHSTATE/fail_create"
  INJECT="$inj"
  pe
  INJECT=""
  expect_fail "C8 $label first run" 2 "E2:" "$needle"
  [[ "$pre" == gh && -e "$GHSTATE/fail_create" ]] && fail "C8 $label: gh failure not consumed"
  [[ "$pre" == gh ]] || [[ -e "$MARK" ]] || fail "C8 $label: injection did not fire"
  pe
  expect_ok "C8 $label re-run (stderr: $ERR)"
  has "$OUT" "PUBLISH_STATE=published" "C8 $label state"
  if [[ "$nomerge" -eq 1 ]]; then
    if log_has_sub "$GITLOG" merge; then fail "C8 $label: re-run invoked merge"; fi
  fi
  assert_published "C8 $label" "$e0" "$s0" "$t1" "$t2" "$main0" "$omain0"
  if [[ "$pre" == remote ]] && "$REAL_GIT" --git-dir="$O" show-ref --verify --quiet refs/heads/epic/sandbox; then
    fail "C8 $label: remote epic branch remains"
  fi
}
c8_case p1  '*switch -q epic/sandbox*' "position failed" 0 staging none
c8_case p2  '*merge --no-ff*' "back-merge failed" 0 epic none
c8_case p5a '*commit-tree* -p * -p *' "P5a" 0 epic none
c8_case p5b '*update-ref refs/heads/staging*' "P5b" 0 epic none
c8_case p5c '*symbolic-ref HEAD refs/heads/staging*' "P5c" 1 epic none
c8_case p6  '*push origin refs/heads/staging:refs/heads/staging*' "push of staging failed" 1 epic none
c8_case p7  '' "pr create failed" 1 epic gh
c8_case p8  '*update-ref refs/published/*' "P8" 1 epic none
c8_case p9a '*push origin --delete*' "P9a" 1 epic remote
c8_case p9b '*branch -D epic/sandbox*' "P9b" 1 epic none
# rejected push: origin staging moved by a second clone
setup_epic_staging c8rej
git clone -q "$O" "$TMP/clone8" 2>/dev/null; ident "$TMP/clone8"
"$REAL_GIT" -C "$TMP/clone8" switch -q staging
printf 'other\n' > "$TMP/clone8/other.txt"; "$REAL_GIT" -C "$TMP/clone8" add -A; "$REAL_GIT" -C "$TMP/clone8" commit -q -m other
"$REAL_GIT" -C "$TMP/clone8" push -q origin staging
OB="$(origin_state "$O")"
pe
expect_fail "C8 rejected push" 8 "E8:" "rejected"
eq "$(entries 'state: publish_gate')" 1 "C8 rejected push queued"
eq "$(origin_state "$O")" "$OB" "C8 origin untouched"
ok "C8"

# ===========================================================================
# C8b epic mode, origin staging ahead, then sync merge (DoD 3)
# ===========================================================================
c8b_origin_moves() {
  rm -rf "$TMP/clone8b"; git clone -q "$O" "$TMP/clone8b" 2>/dev/null; ident "$TMP/clone8b"
  "$REAL_GIT" -C "$TMP/clone8b" switch -q staging
  printf 'foreign\n' > "$TMP/clone8b/foreign.txt"; "$REAL_GIT" -C "$TMP/clone8b" add -A; "$REAL_GIT" -C "$TMP/clone8b" commit -q -m foreign
  "$REAL_GIT" -C "$TMP/clone8b" push -q origin staging
  FOREIGN="$("$REAL_GIT" -C "$TMP/clone8b" rev-parse HEAD)"
}
# (i) the red demonstration: origin/staging is ahead of local staging before publication
setup_epic_staging c8bi
e0="$(rp epic/sandbox)"; t1="$(rp "epic/sandbox~1")"; main0="$(rp main)"; omain0="$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/main)"
c8b_origin_moves; g fetch -q origin staging
SB="$(snap)"; OB="$(origin_state "$O")"
pe
expect_fail "C8b first run" 3 "git fetch origin staging" "merge origin/staging"
eq "$(snap)" "$SB" "C8b refusal changes nothing"; eq "$(origin_state "$O")" "$OB" "C8b origin unchanged"
g switch -q staging; g merge --no-ff -q -m "sync origin/staging" origin/staging; g switch -q epic/sandbox
s0="$(rp staging)"
pe
expect_ok "C8b re-run after the sync merge (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C8b published"
eq "$(printf '%s\n' "$OUT" | grep -c '^GATEWAY: ')" 3 "C8b only task commits are gated"
assert_published "C8b" "$e0" "$s0" "$t1" "$e0" "$main0" "$omain0"
g merge-base --is-ancestor "$FOREIGN" "$(rp refs/published/epic/sandbox)" || fail "C8b the foreign commit reached the epic branch"
# (ii) regression only: a stale tracking ref lets P5 run, P6 is rejected, then sync merge
setup_epic_staging c8bii
e0="$(rp epic/sandbox)"
c8b_origin_moves
OB="$(origin_state "$O")"
pe
expect_fail "C8b stale ref, rejected push" 8 "E8:" "rejected"
eq "$(entries 'state: publish_gate')" 1 "C8b one publish_gate entry"; eq "$(origin_state "$O")" "$OB" "C8b origin untouched"
g fetch -q origin staging; g merge --no-ff -q -m "sync origin/staging" origin/staging
pe
expect_ok "C8b stale-ref re-run (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=published" "C8b stale-ref published"
if log_has_sub "$GITLOG" merge; then fail "C8b stale-ref re-run invoked merge"; fi
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)" "$(rp staging)" "C8b stale-ref origin staging equals local"
eq "$(g log --format=%H --grep '^Epic-Branch: epic/sandbox' staging | wc -l | tr -d ' ')" 1 "C8b no second merge into staging"
eq "$(g rev-list --merges --first-parent "$(rp refs/published/epic/sandbox)" "^$e0" | wc -l | tr -d ' ')" 1 "C8b no new back-merge on the epic branch"
if exists epic/sandbox; then fail "C8b stale-ref epic branch remains"; fi
ok "C8b"

# ===========================================================================
# C10 backup push (DoD 4)
# ===========================================================================
set_conf() { # set_conf <content>: commit .vault_project.conf on the base (staging), back to the epic
  g switch -q staging; printf '%b' "$1" > "$R/.vault_project.conf"; g add -A; g commit -q -m "conf"
  g switch -q epic/sandbox
}
new_repo c10 yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1; g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1; mk_task T_n none done 1
OB="$(origin_state "$O")"
off_case() {
  pb T_e1
  expect_ok "C10 $1 (stderr: $ERR)"
  has "$OUT" "PUBLISH_STATE=backup-off" "C10 $1 state"
  if log_has_sub "$GITLOG" push; then fail "C10 $1 pushed"; fi
  eq "$(origin_state "$O")" "$OB" "C10 $1 origin unchanged"
}
off_case "no conf"
set_conf 'backup_push: on\n'; off_case "only backup_push"
set_conf '# note\nbranch_push_starts_build: no\n'; off_case "only branch_push_starts_build"
new_repo c10b yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1; g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1; mk_task T_n none done 1
OB="$(origin_state "$O")"
set_conf 'backup_push: On\nbranch_push_starts_build: no\n'; off_case "value On"
new_repo c10c yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1; g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1
OB="$(origin_state "$O")"
printf 'backup_push: on\nbranch_push_starts_build: no\n' > "$R/.vault_project.conf"
off_case "conf only in the working tree"
rm -f "$R/.vault_project.conf"
new_repo c10d yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1; g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" done 1; mk_task T_n none done 1
set_conf '# backup\nbackup_push: on\n  branch_push_starts_build:   no  \n'
OSTG="$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)"
pb T_e1
expect_ok "C10 enabled (stderr: $ERR)"
has "$OUT" "PUBLISH_STATE=backed-up" "C10 backed-up"; has "$OUT" "PUBLISH_BRANCH=epic/sandbox" "C10 branch"
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/epic/sandbox)" "$(rp epic/sandbox)" "C10 origin epic equals local"
eq "$("$REAL_GIT" --git-dir="$O" rev-parse refs/heads/staging)" "$OSTG" "C10 staging never pushed"
pb T_n
expect_ok "C10 epic none"; has "$OUT" "PUBLISH_STATE=not-epic" "C10 not-epic"
git clone -q "$O" "$TMP/clone10" 2>/dev/null; ident "$TMP/clone10"
"$REAL_GIT" -C "$TMP/clone10" switch -q epic/sandbox
printf 'remote\n' > "$TMP/clone10/remote.txt"; "$REAL_GIT" -C "$TMP/clone10" add -A; "$REAL_GIT" -C "$TMP/clone10" commit -q -m remote
"$REAL_GIT" -C "$TMP/clone10" push -q origin epic/sandbox
land epic/sandbox T_e2 y.txt epic-y1
OB="$(origin_state "$O")"
pb T_e1
expect_fail "C10 diverged" 8 "E8:" "rejected"
eq "$(origin_state "$O")" "$OB" "C10 origin unchanged after rejection"
eq "$(entries 'state: publish_gate')" 1 "C10 one publish_gate entry"
has "$(grep 'publish_gate' "$Q")" "[[Epic - Sandbox]]" "C10 entry names the epic"
ok "C10"

# ===========================================================================
# C11 switch check and cleanup rules (DoD 5)
# ===========================================================================
new_repo c11 yes
g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt epic-x1; g switch -q epic/sandbox
mk_task T_e1 "$EPIC_S" in_progress 1; mk_task T_o "$EPIC_O" in_progress 1
dirty y.txt
sc T_e1
expect_ok "C11 same epic dirty"; has "$OUT" "SWITCH=none" "C11 same epic is none even with a dirty file"
g checkout -q -- y.txt
sc T_o
expect_ok "C11 other epic clean"; has "$OUT" "SWITCH_TARGET=staging" "C11 target is the base"; has "$OUT" "SWITCH=needed" "C11 needed"
g branch --no-track epic/other staging
sc T_o
expect_ok "C11 existing epic branch"; has "$OUT" "SWITCH_TARGET=epic/other" "C11 target is the existing epic branch"
printf 'new\n' > "$R/staged.txt"; g add staged.txt
sc T_o; expect_fail "C11 staged" 3 "staged.txt"; g reset -q staged.txt; rm -f "$R/staged.txt"
dirty y.txt
sc T_o; expect_fail "C11 unstaged" 3 "y.txt"; g checkout -q -- y.txt
printf 'u\n' > "$R/untracked.txt"
sc T_o; expect_fail "C11 untracked" 3 "untracked.txt"; rm -f "$R/untracked.txt"
printf 'ignored.log\n' > "$R/.gitignore"; g add .gitignore; g commit -q -m ignore
printf 'x\n' > "$R/ignored.log"
sc T_o; expect_ok "C11 ignored untracked passes"; has "$OUT" "SWITCH=needed" "C11 ignored passes"
rm -f "$R/ignored.log"
g update-ref refs/published/epic/sandbox "$(rp epic/sandbox)"
sc T_e1; expect_fail "C11 published epic" 3 "never reopened"
commit_local y.txt recreated "new commit after publication"
SB="$(snap)"; OB="$(origin_state "$O")"
pe
expect_fail "C11 publish of a published epic with new work" 3 "never reopened"
eq "$(snap)" "$SB" "C11 nothing changed"; eq "$(origin_state "$O")" "$OB" "C11 origin unchanged"
ok "C11"

# ===========================================================================
# C9 never the default branch, never forced, never merged (DoD 2 and 4)
# ===========================================================================
[[ -s "$GITALL" ]] || fail "C9 git log empty"
npush=0
while IFS= read -r line; do
  [[ "$(subcmd_of "$line")" == push ]] || continue
  npush=$((npush + 1))
  case "$line" in
    "push origin refs/heads/staging:refs/heads/staging") ;;
    "push origin --delete refs/heads/epic/"*) ;;
    "push origin refs/heads/epic/"*)
      rest="${line#push origin refs/heads/}"; src="${rest%%:*}"; dst="${rest#*:}"; dst="${dst#refs/heads/}"
      eq "$src" "$dst" "C9 epic push refspec is symmetric: $line" ;;
    *) fail "C9 unexpected push invocation: $line" ;;
  esac
  for bad in ' -f' '--force' '--force-with-lease' '--mirror' '--all' '+' 'main'; do
    case "$line" in *"$bad"*) fail "C9 push line contains '$bad': $line" ;; esac
  done
done < "$GITALL"
[[ "$npush" -ge 10 ]] || fail "C9 too few push invocations seen ($npush); harness broken"
if grep -q 'pr merge' "$GHALL"; then fail "C9 gh pr merge called"; fi
[[ -s "$GHALL" ]] || fail "C9 gh log empty (harness broken)"
while read -r o sha; do
  [[ -n "$o" ]] || continue
  eq "$("$REAL_GIT" --git-dir="$o" rev-parse refs/heads/main)" "$sha" "C9 origin main never changed ($o)"
done < "$TMP/origin_mains"
if grep -l -e '--force' -e 'pr merge' "$SCRIPTS"/*.sh 2>/dev/null | grep -q .; then fail "C9 static: --force or pr merge in .scripts"; fi
PUSHERS="$(grep -lE '(^|[^A-Za-z])git push' "$SCRIPTS"/*.sh | while IFS= read -r pf; do basename "$pf"; done | tr '\n' ' ')"
eq "$PUSHERS" "publish.sh " "C9 static: only publish.sh pushes"
if grep -E 'git push' "$SCRIPTS/publish.sh" | grep -v '^[[:space:]]*#' | grep -qE ' -f|\+'; then fail "C9 static: push line with -f or +"; fi
# forbidden_hits <file>: code lines (comments dropped) with a forbidden word. The only exemptions are
# the git path literals and the two exact remedy strings: `git fetch origin staging` (preflight
# remedy) and `git fetch origin $br` (push rejection remedy); the same line with any other fetch
# text still hits.
forbidden_hits() {
  grep -v '^[[:space:]]*#' "$1" \
    | sed -e 's/rebase-merge//g' -e 's/rebase-apply//g' -e 's/git fetch origin staging//g' -e 's/git fetch origin \$br//g' \
    | grep -nE 'rebase|reset|stash|fetch|--no-verify' || true
}
for f in publish drift_check epic_switch_check lib_git_flow_publish; do
  eq "$(forbidden_hits "$SCRIPTS/$f.sh")" "" "C9 static: forbidden word in $f.sh"
done
cp "$SCRIPTS/publish.sh" "$TMP/probe1.sh"; printf '  git fetch origin\n' >> "$TMP/probe1.sh"
[[ -n "$(forbidden_hits "$TMP/probe1.sh")" ]] || fail "C9 probe: an added git fetch command line must fail the scan"
cp "$SCRIPTS/publish.sh" "$TMP/probe2.sh"
printf '  die 3 E3 "remedy: git fetch origin staging; git fetch origin"\n' >> "$TMP/probe2.sh"
[[ -n "$(forbidden_hits "$TMP/probe2.sh")" ]] || fail "C9 probe: a remedy line with extra fetch text must fail the scan"
cp "$SCRIPTS/publish.sh" "$TMP/probe3.sh"; printf '  die 3 E3 "do a reset, then re-run"\n' >> "$TMP/probe3.sh"
[[ -n "$(forbidden_hits "$TMP/probe3.sh")" ]] || fail "C9 probe: a die line with reset must fail the scan"
if grep -nE '(^|[^A-Za-z_-])set --' "$SCRIPTS/publish.sh" | grep -q .; then fail "C9 static: publish.sh overwrites positional parameters (set --)"; fi
ok "C9"

# ===========================================================================
# C12 project-agnostic, bash 3.2
# ===========================================================================
for f in publish drift_check epic_switch_check lib_git_flow_publish; do
  p="$SCRIPTS/$f.sh"
  RC=0; /bin/bash -n "$p" 2>"$TMP/syn" || RC=$?; eq "$RC" 0 "C12 /bin/bash -n $f.sh"
  hits="$(grep -nE "$BASH4" "$p" | grep -vE '^[0-9]+:[[:space:]]*#' || true)"; eq "$hits" "" "C12 no bash-4 constructs in $f.sh"
  eq "$(head -n 1 "$p")" "#!/usr/bin/env bash" "C12 shebang of $f.sh"
done
# BEGIN-FIXTURE denylist
DENY="stagepass road-assist TiTan_LLM_OS claude-agent-kit nearest-address-codes Intuiscale intuiscale-landings couriers-notes couriers-social titan-proxy-bot titan-proxy-landings voice-bot mashov-tracker memcyco-scheduling Assistants vercel netlify heroku railway cloudflare deploy"
# END-FIXTURE denylist
if [[ -f "$REPO_ROOT/Orchestrator_Config.yaml" ]]; then
  LIVE_SCOPE="$(awk '/^scope:/ { s = 1; next } s && /^[[:space:]]+-/ { sub(/^[[:space:]]+-[[:space:]]*/, ""); sub(/[[:space:]]*#.*$/, ""); print; next } s { exit }' "$REPO_ROOT/Orchestrator_Config.yaml")"
  DENY="$DENY $(printf '%s' "$LIVE_SCOPE" | tr '\n' ' ')"
fi
TOUCHED=".scripts/lib_git_flow_publish.sh .scripts/drift_check.sh .scripts/publish.sh .scripts/epic_switch_check.sh .scripts/queue_attention.sh tests/test_git_flow_publish.sh tests/test_chain_consolidation.sh"
PATTERN="$(printf '%s' "$DENY" | tr -s ' ' '\n' | grep . | sed 's/[][\.*^$]/\\&/g' | paste -sd'|' -)"
for rel in $TOUCHED; do
  file="$REPO_ROOT/$rel"
  [[ -f "$file" ]] || fail "C12 file of the task is missing: $rel"
  scan="$(awk -v self="$rel" '
    self == "tests/test_git_flow_publish.sh" && /^# BEGIN-FIXTURE/ { skip = 1 }
    !skip { print }
    self == "tests/test_git_flow_publish.sh" && /^# END-FIXTURE/ { skip = 0 }
  ' "$file" | grep -inwE "$PATTERN" || true)"
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    text="${hit#*:}"
    first="${text#"${text%%[![:space:]]*}"}"
    case "$first" in \#*) continue ;; esac
    [[ "$rel" == tests/test_chain_consolidation.sh ]] && continue
    fail "C12 $rel contains a denylisted word: $hit"
  done <<< "$scan"
done
eq "$("$REAL_GIT" -C "$REPO_ROOT" status --porcelain -- 03_Brain 01_Projects)" "" "C12 03_Brain and 01_Projects untouched"
ok "C12"

# ===========================================================================
# C13 compatibility with Git flow B, pinned to commit 91c5257
# ===========================================================================
"$REAL_GIT" -C "$REPO_ROOT" cat-file -e '91c5257^{commit}' 2>/dev/null || fail "C13 base commit 91c5257 not found (cannot pass vacuously)"
"$REAL_GIT" -C "$REPO_ROOT" diff --quiet 91c5257 -- .scripts/commit_task.sh .scripts/integrate_task.sh .scripts/lib_git_flow.sh .scripts/lib_epic.sh .scripts/run_gateway.sh .scripts/panel_guard.sh \
  || fail "C13 a Git flow B script differs from commit 91c5257"
"$REAL_GIT" -C "$REPO_ROOT" show 91c5257:.scripts/queue_attention.sh | grep -v '^ALLOWED_STATES=' > "$TMP/qa_old"
grep -v '^ALLOWED_STATES=' "$SCRIPTS/queue_attention.sh" > "$TMP/qa_new"
cmp -s "$TMP/qa_old" "$TMP/qa_new" || fail "C13 queue_attention.sh differs beyond ALLOWED_STATES"
eq "$(grep '^ALLOWED_STATES=' "$SCRIPTS/queue_attention.sh")" 'ALLOWED_STATES="spec_gate close_gate retries_exhausted no_progress orphaned_lock panel_escalate retro_promote drift_conflict publish_gate"' "C13 ALLOWED_STATES line"
for st in drift_conflict publish_gate; do
  RC=0; "$V/.scripts/queue_attention.sh" --task "[[X]]" --state "$st" --source orchestrator --run-id r --reason why --source-persona Executioner --queue-file "$TMP/q/c13.md" >/dev/null 2>&1 || RC=$?
  eq "$RC" 0 "C13 queue_attention accepts $st"
done
RC=0; "$V/.scripts/queue_attention.sh" --task "[[X]]" --state bogus_state --source orchestrator --run-id r --reason why --source-persona Executioner --queue-file "$TMP/q/c13.md" >/dev/null 2>&1 || RC=$?
eq "$RC" 3 "C13 queue_attention refuses an unknown state"
ok "C13"

# ===========================================================================
# C14 nested regression suites
# ===========================================================================
if [[ -n "${GFP_SKIP_SUITES:-}" && "${GFP_SKIP_SUITES}" != "0" ]]; then
  echo "SKIP: suites"
else
  for t in test_git_flow_integration_branch.sh smoke_queue_attention.sh smoke_panel_guard.sh; do
    RC=0; (cd "$REPO_ROOT" && bash "tests/$t" >/dev/null 2>&1) || RC=$?
    eq "$RC" 0 "C14 tests/$t"
  done
  ok "C14"
fi

echo "SMOKE: OK"
