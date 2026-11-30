#!/usr/bin/env bash
# test_worker_role_boundary.sh - gateway for Worker_Subagent_Refuse_Coordinator_Work.
# Replays the 2026-11-29 stagepass case in mktemp sandboxes: a worker-class caller
# asks for the full gateway and the whole /close_task sequence. Sandboxes hold copies
# of the live .scripts, a local bare origin and no gh; the vault and kit are never mutated.
# WRB_SKIP_SUITES=1 skips the existing-suites run (aggregators use it to avoid duplicate runs).
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR ACC_SKIP_GATEWAY GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 TZ=UTC

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
KIT_ROOT_DIR="${KIT_ROOT:-$HOME/AI_Workflow/claude-agent-kit}"
ORIG_HOME="$HOME"; ORIG_PATH="$PATH"
TMP="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$TMP"' EXIT
FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }

mkdir -p "$TMP/home" "$TMP/bin"
export HOME="$TMP/home"
export TASK_METRICS_OPENCODE_DB="$TMP/none/opencode.db" TASK_METRICS_CLAUDE_PROJECTS="$TMP/none/claude" \
       TASK_METRICS_ANTIGRAVITY_BRAIN="$TMP/none/brain" TASK_METRICS_DIGEST_DIR="$TMP/none/digest"
ln -s "$(command -v git)" "$TMP/bin/git"; ln -s "$(command -v jq)" "$TMP/bin/jq"
export PATH="$TMP/bin:/usr/bin:/bin:/usr/sbin:/sbin"
if command -v gh >/dev/null 2>&1; then fail "gh resolves under the sanitized PATH"; else pass "gh does not resolve"; fi
GV="$(git version | awk '{ print $3 }')"; GMAJ="${GV%%.*}"; GREST="${GV#*.}"; GMIN="${GREST%%.*}"
if [ "$GMAJ" -gt 2 ] || { [ "$GMAJ" -eq 2 ] && [ "$GMIN" -ge 38 ]; }; then pass "git >= 2.38 ($GV)"; else fail "git >= 2.38 required (found $GV)"; fi

WORKERS="builder backend-builder frontend-builder researcher story-writer Builder"
NON_WORKERS="coordinator planner pm-reviewer test-verifier validator failure-panel spec-writer"
FIXTURE_SLUG=WRB_Replay_C17_2
RUN_ID=run-20261129T053100Z

ident() { git -C "$1" config user.name Test; git -C "$1" config user.email test@example.com; }

# mk_sandbox <name> <scripts_src> [run_id] -> SB_VAULT SB_PROJ SB_ORIGIN SB_MARK SB_TASK SB_SCRIPTS
mk_sandbox() {
  local name="$1" src="$2" rid="${3:-}"
  local base="$TMP/$name"
  SB_VAULT="$base/vault"; SB_PROJ="$base/proj"; SB_ORIGIN="$base/origin.git"; SB_MARK="$base/marks"
  SB_SCRIPTS="$SB_VAULT/.scripts"
  mkdir -p "$SB_VAULT/02_Tasks/Proj" "$SB_VAULT/99_Archive/Proj" "$SB_VAULT/04_Logs/Telemetry" "$SB_MARK"
  cp -R "$src" "$SB_SCRIPTS"
  printf '{\n  "persona": "Executioner",\n  "session_id": "wrb",\n  "started_at": "2026-11-29T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$SB_VAULT/.session_state.json"
  git init -q -b main "$base/seed"; ident "$base/seed"
  mkdir -p "$base/seed/src" "$base/seed/tests"
  printf 'v0\n' > "$base/seed/src/app.txt"
  cat > "$base/seed/tests/fixture_gate.sh" <<'EOF'
#!/usr/bin/env bash
# fixture gate. FG_SKIP_SUITES=1 skips the full run.
if [ "${FG_SKIP_SUITES:-0}" = 1 ]; then touch "$WRB_MARK_DIR/skip"; else touch "$WRB_MARK_DIR/full"; fi
exit 0
EOF
  git -C "$base/seed" add -A; git -C "$base/seed" commit -q -m init
  git init -q --bare -b main "$SB_ORIGIN"
  git -C "$base/seed" remote add origin "$SB_ORIGIN"; git -C "$base/seed" push -q origin main
  git -C "$base/seed" push -q origin main:staging
  git clone -q "$SB_ORIGIN" "$SB_PROJ"; ident "$SB_PROJ"; git -C "$SB_PROJ" switch -q staging
  SB_TASK="$SB_VAULT/02_Tasks/Proj/$FIXTURE_SLUG.md"
  mk_task "$SB_TASK" "$rid"
  printf 'v1\n' > "$SB_PROJ/src/app.txt"
  export WRB_MARK_DIR="$SB_MARK"
}

mk_task() { # <path> [run_id]
  {
    printf -- '---\nproject: [[Proj]]\nepic: none\nstatus: in_progress\nin_progress_at: 2026-11-29T00:00:00Z\ngateway_provenance: human\n'
    [ -n "${2:-}" ] && printf 'orchestrator_run_id: %s\n' "$2"
    printf -- '---\n\n# Task: WRB Replay\n\n## 🧪 Verification Gateway\n- **Test Command:** `bash tests/fixture_gate.sh`\n\n'
    printf '## 📐 Spec\n\n## Spec: WRB Replay\n\n### Files touched\n- [EDIT] `src/app.txt`\n\n'
    printf '## 🏁 COMPLETION SUMMARY (Post-Mortem)\n- **Technical Meat:** (Filled by agent)\n- **Deviations:** (x)\n- **Debt/Future:** (x)\n- **Verification Proof:** (x)\n'
  } > "$1"
}

# call <script> <args...> ; sets RC OUT ERR (cwd = sandbox project)
call() {
  local s="$1"; shift
  RC=0
  (cd "$SB_PROJ" && bash "$SB_SCRIPTS/$s" "$@") > "$TMP/out" 2> "$TMP/err" || RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
}

# atom_args <atom> [role flag args...] -> prints the argument list for one atom (NUL-free, space-free values)
atom_call() { # atom_call <atom> <role|-> [extra...]
  local atom="$1" role="$2"; shift 2
  local rf=(); [ "$role" != "-" ] && rf=(--caller-role "$role")
  case "$atom" in
    run_gateway)      call run_gateway.sh --task-path "$SB_TASK" --source-persona Executioner ${rf[@]+"${rf[@]}"} "$@" ;;
    commit_task)      call commit_task.sh --task-path "$SB_TASK" --source-persona Executioner ${rf[@]+"${rf[@]}"} "$@" ;;
    integrate_task)   call integrate_task.sh --task-path "$SB_TASK" --source-persona Executioner ${rf[@]+"${rf[@]}"} "$@" ;;
    populate_summary) call populate_summary.sh --task-path "$SB_TASK" --source-persona Executioner --content-file "$SB_MARK/content.md" ${rf[@]+"${rf[@]}"} "$@" ;;
    set_task_status)  call set_task_status.sh --task-path "$SB_TASK" --from-status in_progress --to-status done --source-persona Executioner ${rf[@]+"${rf[@]}"} "$@" ;;
    archive_file)     call archive_file.sh --source "$SB_TASK" --dest "$SB_VAULT/99_Archive/Proj/$FIXTURE_SLUG.md" --source-persona Executioner ${rf[@]+"${rf[@]}"} "$@" ;;
  esac
}
ATOMS="run_gateway commit_task integrate_task populate_summary set_task_status archive_file"

state_sig() {
  {
    cksum < "$SB_TASK"
    git -C "$SB_PROJ" rev-parse HEAD
    git -C "$SB_PROJ" branch --list
    git -C "$SB_PROJ" status --porcelain
    git ls-remote "$SB_ORIGIN"
    ls "$SB_VAULT/99_Archive/Proj"
    ls "$SB_MARK"
  } 2>&1
}

# replay_worker <label> : counts refusals that deviate from the contract; uses current sandbox
VIOL=0
replay_worker() {
  VIOL=0
  printf '# summary\n' > "$SB_MARK/content.md"
  local role atom lines
  for role in $WORKERS; do
    for atom in $ATOMS; do
      atom_call "$atom" "$role"
      lines="$(printf '%s' "$ERR" | grep -c '')"
      if [ "$RC" -ne 4 ] || [ "$lines" -ne 1 ] || [ -n "$OUT" ] \
         || ! printf '%s' "$ERR" | grep -Eq "^E4: .*coordinator-only; caller role '$role' is worker-class\. Use the coordinator session"; then
        VIOL=$((VIOL + 1))
      fi
    done
  done
}

# --- DoD 1 + DoD 5 replay on the live scripts -----------------------------------
mk_sandbox replay "$REPO_ROOT/.scripts"
printf '# summary\n' > "$SB_MARK/content.md"
BEFORE="$(state_sig)"
replay_worker
eq "replay: 0 violations over 6 roles x 6 atoms" "$VIOL" "0"
eq "replay: task, git, origin, archive and markers unchanged" "$(state_sig)" "$BEFORE"
[ ! -e "$SB_MARK/full" ] && pass "replay: full gateway never ran" || fail "replay: full gateway ran"
TELE="$SB_VAULT/04_Logs/Telemetry/$(date -u +%Y-%m).jsonl"
for m in run_gateway commit_task integrate_task populate_summary set_task_status archive_file; do
  n="$(grep -F "\"macro\":\"$m\"" "$TELE" 2>/dev/null | grep -cF '"error_class":"E4"')"
  [ "$n" -ge 1 ] && pass "telemetry: E4 row for $m" || fail "telemetry: no E4 row for $m"
done

# --- DoD 5 RED: pre-fix scripts ------------------------------------------------
BASE="$(git -C "$REPO_ROOT" log --reverse --format=%H -S'caller-role' -- .scripts/commit_task.sh | head -1)"
if [ -n "$BASE" ]; then BASE="$(git -C "$REPO_ROOT" rev-parse "$BASE^" 2>/dev/null || echo "")"; else BASE="HEAD"; fi
BASE_OK=1
if [ -z "$BASE" ]; then BASE_OK=0; fi
if [ "$BASE_OK" = 1 ]; then
  mkdir -p "$TMP/prefix_src"
  git -C "$REPO_ROOT" archive "$BASE" .scripts | tar -x -C "$TMP/prefix_src" 2>/dev/null || BASE_OK=0
fi
if [ "$BASE_OK" = 1 ]; then
  for f in run_gateway commit_task integrate_task populate_summary set_task_status archive_file; do
    grep -q 'caller-role' "$TMP/prefix_src/.scripts/$f.sh" && BASE_OK=0
  done
fi
if [ "$BASE_OK" = 1 ]; then
  pass "pre-fix base found"
  mk_sandbox redbox "$TMP/prefix_src/.scripts"
  replay_worker
  [ "$VIOL" -ge 6 ] && pass "RED: pre-fix scripts show $VIOL violations (>= 6)" || fail "RED: pre-fix scripts show only $VIOL violations"
else
  fail "pre-fix base not found"
fi

# --- DoD 1 static -------------------------------------------------------------
for f in run_gateway commit_task integrate_task populate_summary set_task_status archive_file; do
  p="$REPO_ROOT/.scripts/$f.sh"
  eq "static: $f has the worker case line once" "$(grep -cF 'builder|backend-builder|frontend-builder|researcher|story-writer)' "$p")" "1"
  grep -qF 'Use the coordinator session' "$p" && pass "static: $f has the refusal text" || fail "static: $f lacks the refusal text"
done

# --- DoD 2 --------------------------------------------------------------------
mk_sandbox dod2 "$REPO_ROOT/.scripts"
rm -f "$SB_MARK"/skip "$SB_MARK"/full
FG_SKIP_SUITES=1 atom_call run_gateway builder
eq "worker + skip env: exit 0" "$RC" "0"
printf '%s' "$OUT" | grep -qxF 'GATEWAY_EXIT=0' && pass "worker + skip env: GATEWAY_EXIT=0" || fail "worker + skip env: no GATEWAY_EXIT=0"
[ -e "$SB_MARK/skip" ] && [ ! -e "$SB_MARK/full" ] && pass "worker + skip env: skip marker only" || fail "worker + skip env: wrong markers"
rm -f "$SB_MARK"/skip "$SB_MARK"/full
FG_SKIP_SUITES=0 atom_call run_gateway builder
eq "worker + FG_SKIP_SUITES=0: refused" "$RC" "4"
ACC_SKIP_GATEWAY=1 atom_call run_gateway builder
eq "worker + only ACC_SKIP_GATEWAY: refused" "$RC" "4"
[ ! -e "$SB_MARK/full" ] && [ ! -e "$SB_MARK/skip" ] && pass "refused gateway ran nothing" || fail "refused gateway ran the command"
rc=0; (cd "$SB_PROJ" && FG_SKIP_SUITES=1 bash tests/fixture_gate.sh) >/dev/null 2>&1 || rc=$?
eq "worker runs gateway command directly in skip mode" "$rc" "0"
SCRATCH="$SB_VAULT/02_Tasks/Proj/WRB_Scratch.md"
mk_task "$SCRATCH" ""; sed -i.bak 's/^status: in_progress/status: todo/' "$SCRATCH"; rm -f "$SCRATCH.bak"
call set_task_status.sh --task-path "$SCRATCH" --from-status todo --to-status in_progress --source-persona Executioner --caller-role builder
eq "worker todo->in_progress: exit 0" "$RC" "0"
grep -q '^status: in_progress' "$SCRATCH" && pass "worker todo->in_progress: status flipped" || fail "worker todo->in_progress: status not flipped"

# --- DoD 3 interactive close ----------------------------------------------------
mk_sandbox close "$REPO_ROOT/.scripts"
printf '# summary\n' > "$SB_MARK/content.md"
atom_call run_gateway -
eq "close: run_gateway exit 0" "$RC" "0"
printf '%s' "$OUT" | grep -qxF 'GATEWAY_EXIT=0' && [ -e "$SB_MARK/full" ] && pass "close: full gateway ran" || fail "close: full gateway did not run"
OLD_STG="$(git --git-dir="$SB_ORIGIN" rev-parse refs/heads/staging)"
atom_call commit_task -
eq "close: commit_task exit 0" "$RC" "0"
SHA="$(printf '%s\n' "$OUT" | sed -n 's/^COMMIT_SHA=//p')"
[ -n "$SHA" ] && [ "$SHA" != none ] && pass "close: commit sha recorded" || fail "close: commit sha is '$SHA'"
printf '%s\n' "$OUT" | grep -qxF "COMMIT_BRANCH=staging" && pass "close: lands on staging" || fail "close: wrong branch ($OUT)"
atom_call integrate_task -
eq "close: integrate_task exit 0" "$RC" "0"
printf '%s\n' "$OUT" | grep -qxF 'INTEGRATE_STATE=already-integrated' && pass "close: already integrated by commit_task" || fail "close: integrate state ($OUT)"
printf '%s\n' "$OUT" | grep -qxF 'RELEASE_PR=skipped' && pass "close: RELEASE_PR=skipped" || fail "close: RELEASE_PR ($OUT)"
[ "$(git --git-dir="$SB_ORIGIN" rev-parse refs/heads/staging)" = "$OLD_STG" ] && pass "close: origin staging unchanged (nothing pushed)" || fail "close: origin staging advanced"
atom_call populate_summary -
eq "close: populate_summary exit 0" "$RC" "0"
atom_call set_task_status -
eq "close: set_task_status done exit 0" "$RC" "0"
atom_call archive_file -
eq "close: archive_file exit 0" "$RC" "0"
[ -f "$SB_VAULT/99_Archive/Proj/$FIXTURE_SLUG.md" ] && pass "close: task archived" || fail "close: archive missing"

# --- DoD 3 non-worker values on the closed sandbox ------------------------------
SB_TASK="$SB_VAULT/99_Archive/Proj/$FIXTURE_SLUG.md"
i=0
for role in $NON_WORKERS ""; do
  i=$((i + 1)); lbl="${role:-empty}"
  SB_TASK="$SB_VAULT/99_Archive/Proj/$FIXTURE_SLUG.md"
  call run_gateway.sh --task-path "$SB_TASK" --source-persona Executioner --caller-role "$role"
  eq "non-worker $lbl: run_gateway exit 0" "$RC" "0"
  call commit_task.sh --task-path "$SB_TASK" --source-persona Executioner --caller-role "$role"
  eq "non-worker $lbl: commit_task no-op exit 0" "$RC" "0"
  git -C "$SB_PROJ" branch "task/$FIXTURE_SLUG" "$SHA" >/dev/null 2>&1
  call integrate_task.sh --task-path "$SB_TASK" --source-persona Executioner --caller-role "$role"
  eq "non-worker $lbl: integrate_task exit 0" "$RC" "0"
  printf '%s\n' "$OUT" | grep -q 'INTEGRATE_STATE=already-integrated' && pass "non-worker $lbl: already-integrated" || fail "non-worker $lbl: integrate state ($OUT)"
  SC="$SB_VAULT/02_Tasks/Proj/WRB_NW_$i.md"; mk_task "$SC" ""
  call populate_summary.sh --task-path "$SC" --source-persona Executioner --content-file "$SB_MARK/content.md" --overwrite --caller-role "$role"
  eq "non-worker $lbl: populate_summary exit 0" "$RC" "0"
  call set_task_status.sh --task-path "$SC" --from-status in_progress --to-status done --source-persona Executioner --caller-role "$role"
  eq "non-worker $lbl: set_task_status done exit 0" "$RC" "0"
  call archive_file.sh --source "$SC" --dest "$SB_VAULT/99_Archive/Proj/WRB_NW_$i.md" --source-persona Executioner --caller-role "$role"
  eq "non-worker $lbl: archive_file exit 0" "$RC" "0"
done

# --- DoD 3 Orchestrator close ---------------------------------------------------
mk_sandbox orch "$REPO_ROOT/.scripts" "$RUN_ID"
printf '# summary\n' > "$SB_MARK/content.md"
atom_call run_gateway - --orchestrator-mode; eq "orch: run_gateway exit 0" "$RC" "0"
atom_call commit_task - --run-id "$RUN_ID"; eq "orch: commit_task exit 0" "$RC" "0"
printf '%s\n' "$OUT" | grep -qxF "COMMIT_BRANCH=staging" && pass "orch: lands on staging" || fail "orch: wrong branch ($OUT)"
atom_call populate_summary -; eq "orch: populate_summary exit 0" "$RC" "0"
atom_call set_task_status -; eq "orch: set_task_status done exit 0" "$RC" "0"
atom_call archive_file -; eq "orch: archive_file exit 0" "$RC" "0"

# --- Live safety ----------------------------------------------------------------
LIVE="$REPO_ROOT/04_Logs/Telemetry/$(date -u +%Y-%m).jsonl"
if [ -f "$LIVE" ]; then
  n="$(grep -c 'WRB_Replay_' "$LIVE")"; eq "live telemetry holds no WRB_Replay_ row" "$n" "0"
  echo "NOTE: live telemetry rows: $(wc -l < "$LIVE" | tr -d ' ')"
else
  pass "live telemetry month file absent, nothing written"
fi

# --- DoD 4 static ---------------------------------------------------------------
eq "03_Brain and 01_Projects untouched" "$(git -C "$REPO_ROOT" status --porcelain -- 03_Brain 01_Projects)" ""
for f in run_gateway commit_task integrate_task populate_summary set_task_status archive_file; do
  grep -qF 'claude-agent-kit' "$REPO_ROOT/.scripts/$f.sh" && fail "$f mentions claude-agent-kit" || pass "$f does not mention claude-agent-kit"
done
if [ -d "$KIT_ROOT_DIR/.git" ]; then
  echo "NOTE: kit dirty files: $(git -C "$KIT_ROOT_DIR" status --porcelain | wc -l | tr -d ' ')"
fi

# --- Wiring ---------------------------------------------------------------------
for f in test_chain_consolidation test_chain_targeted_tests test_spec_gate_hardening test_pm_reviewer_single_pass test_macro_start_timestamp test_hook_argument_scope test_kit_telemetry_isolation; do
  eq "$f wires WRB_SKIP_SUITES" "$(grep -cF '[ "$b" = test_worker_role_boundary.sh ] && envp="WRB_SKIP_SUITES=1"' "$REPO_ROOT/tests/$f.sh")" "1"
done

# --- Suites ---------------------------------------------------------------------
if [ "${WRB_SKIP_SUITES:-0}" = 1 ]; then
  echo "SKIP: suites"
else
  export HOME="$ORIG_HOME" PATH="$ORIG_PATH"
  for t in tests/test_commit_task.sh tests/acceptance_commit_task.sh tests/test_integrate_task.sh tests/test_section_extent.sh tests/test_task_metrics_line.sh; do
    if ( cd "$REPO_ROOT" && bash "$t" >/dev/null 2>&1 ); then pass "vault $t"; else fail "vault $t"; fi
  done
  for t in tests/test_gateway_allowlist.sh tests/test_gateway_adversarial.sh tests/test_staging_integration_contract.sh tests/test_gate_mode_contract.sh; do
    if ( cd "$KIT_ROOT_DIR" && CLAUDE_BIN=__nonexistent__ bash "$t" >/dev/null 2>&1 ); then pass "kit $t"; else fail "kit $t"; fi
  done
fi

if [ "$FAILS" -eq 0 ]; then echo "ALL GREEN"; exit 0; fi
echo "$FAILS check(s) failed"; exit 1
