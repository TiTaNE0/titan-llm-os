#!/usr/bin/env bash
# Shared setup for Worker_Role_Boundary acceptance tests. Sandbox vault + project under mktemp; the live
# vault, telemetry, tasks and boards are never touched. No network. ACC_SKIP_GATEWAY=1 is set.
# SCRIPTS_SRC lets the red proof substitute a directory of pre-fix scripts.
set -uo pipefail
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR TITAN_SESSION_ID TELEMETRY_DIR FG_SKIP_SUITES
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
export TASK_METRICS_OPENCODE_DB="$TMP/none/o.db" TASK_METRICS_CLAUDE_PROJECTS="$TMP/none/c" \
       TASK_METRICS_ANTIGRAVITY_BRAIN="$TMP/none/b" TASK_METRICS_DIGEST_DIR="$TMP/none/d"
FAILED=0
pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1" >&2; FAILED=1; }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1 (got '$2', want '$3')"; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

V="$TMP/vault"; S="$V/.scripts"; P="$TMP/proj"; MARK="$TMP/marks"; export WRB_MARK_DIR="$MARK"
mkdir -p "$V/02_Tasks/Proj" "$V/99_Archive/Proj" "$V/04_Logs/Telemetry" "$MARK" "$P/src" "$P/tests"
cp -R "${SCRIPTS_SRC:-$VAULT/.scripts}" "$S"
printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-29T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$V/.session_state.json"
git init -q -b main "$P"; git -C "$P" config user.name T; git -C "$P" config user.email t@e.com
echo v0 > "$P/src/app.txt"
cat > "$P/tests/fixture_gate.sh" <<'EOG'
#!/usr/bin/env bash
# fixture gate. FG_SKIP_SUITES=1 skips the full run.
if [ "${FG_SKIP_SUITES:-0}" = 1 ]; then touch "$WRB_MARK_DIR/skip"; else touch "$WRB_MARK_DIR/full"; fi
EOG
git -C "$P" add -A; git -C "$P" commit -q -m init
echo v1 > "$P/src/app.txt"

TASK="$V/02_Tasks/Proj/Acc_Task.md"
mk_task() {
  printf -- '---\nproject: [[Proj]]\nepic: none\nstatus: %s\nin_progress_at: 2026-11-29T00:00:00Z\ngateway_provenance: human\n---\n\n# Task: Acc\n\n## 🧪 Verification Gateway\n- **Test Command:** `bash tests/fixture_gate.sh`\n\n## 📐 Spec\n\n## Spec: Acc\n\n### Files touched\n- [EDIT] `src/app.txt`\n\n## 🏁 COMPLETION SUMMARY (Post-Mortem)\n- **Technical Meat:** (x)\n- **Deviations:** (x)\n- **Debt/Future:** (x)\n- **Verification Proof:** (x)\n' "${1:-in_progress}" > "$TASK"
}
mk_task; printf '# summary\n' > "$MARK/content.md"
WORKERS="builder backend-builder frontend-builder researcher story-writer Builder"
ATOMS="run_gateway commit_task integrate_task populate_summary set_task_status archive_file"

# atom <name> <role|-> [extra...] -> RC OUT ERR
atom() {
  local a="$1" r="$2"; shift 2; local rf=(); [ "$r" != "-" ] && rf=(--caller-role "$r"); RC=0
  local base=(--source-persona Executioner)
  case "$a" in
    run_gateway)      set -- run_gateway.sh --task-path "$TASK" "${base[@]}" ${rf[@]+"${rf[@]}"} "$@" ;;
    commit_task)      set -- commit_task.sh --task-path "$TASK" "${base[@]}" ${rf[@]+"${rf[@]}"} "$@" ;;
    integrate_task)   set -- integrate_task.sh --task-path "$TASK" "${base[@]}" ${rf[@]+"${rf[@]}"} "$@" ;;
    populate_summary) set -- populate_summary.sh --task-path "$TASK" --content-file "$MARK/content.md" "${base[@]}" ${rf[@]+"${rf[@]}"} "$@" ;;
    set_task_status)  set -- set_task_status.sh --task-path "$TASK" --from-status in_progress --to-status done "${base[@]}" ${rf[@]+"${rf[@]}"} "$@" ;;
    archive_file)     set -- archive_file.sh --source "$TASK" --dest "$V/99_Archive/Proj/Acc_Task.md" "${base[@]}" ${rf[@]+"${rf[@]}"} "$@" ;;
  esac
  (cd "$P" && bash "$S/$1" "${@:2}") >"$TMP/out" 2>"$TMP/err" || RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
}
sig() { { cksum < "$TASK"; git -C "$P" rev-parse HEAD; git -C "$P" status --porcelain; git -C "$P" branch --list; ls "$V/99_Archive/Proj" "$MARK"; } 2>&1; }
