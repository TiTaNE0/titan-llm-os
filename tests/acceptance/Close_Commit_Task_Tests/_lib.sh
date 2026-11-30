#!/usr/bin/env bash
# Shared setup for Close_Commit_Task_Tests acceptance tests. Sandbox vault + sandbox git repos under a
# mktemp tree; the live vault repo and task files are never touched. ACC_SKIP_GATEWAY=1 is set.
set -uo pipefail
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR TITAN_SESSION_ID TELEMETRY_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C ACC_SKIP_GATEWAY=1
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
FAILED=0
pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1" >&2; FAILED=1; }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1 (got '$2', want '$3')"; }
has() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1 (unexpected '$3' in: $2)" ;; *) pass "$1" ;; esac; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

V="$TMP/vault"; S="$V/.scripts"
mkdir -p "$S" "$V/04_Logs/Telemetry" "$V/02_Tasks/Proj"
# COMMIT_TASK_SRC lets the red proof substitute the pre-fix script.
cp "${COMMIT_TASK_SRC:-$VAULT/.scripts/commit_task.sh}" "$S/commit_task.sh"
cp "$VAULT/.scripts/lib_section.sh" "$VAULT/.scripts/lib_epic.sh" "$VAULT/.scripts/lib_git_flow.sh" "$VAULT/.scripts/persona_check.sh" "$VAULT/.scripts/emit_telemetry.sh" "$VAULT/.scripts/set_task_status.sh" "$S/"
printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-06-14T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$V/.session_state.json"

REPO=""; N=0
g() { git -C "$REPO" "$@"; }
mk_repo() {
  N=$((N+1)); REPO="$TMP/repo$N"; mkdir -p "$REPO/src"
  git init -q -b main "$REPO"; g config user.name T; g config user.email t@e.com
  echo one > "$REPO/src/one.sh"; echo base > "$REPO/README.md"; printf 'ignored.log\n' > "$REPO/.gitignore"
  g add -A; g commit -q -m init
}
# mk_task <Name> [stamp-line]: status todo; Files touched = src/one.sh (EDIT), src/two.sh (NEW)
mk_task() {
  TASKFILE="$V/02_Tasks/Proj/$1.md"; TASKNAME="$1"
  { printf -- '---\nproject: [[Proj]]\nepic: none\nstatus: todo\n%s---\n\n# Task: %s\n\n' "${2:+$2
}" "$1"
    printf '## Spec: %s\n\n### Summary\nx\n\n### Files touched\n- [EDIT] `src/one.sh`\n- [NEW] `src/two.sh`\n\n### Risks\n- none\n' "$1"; } > "$TASKFILE"
}
flip() { (cd "$TMP" && bash "$S/set_task_status.sh" --task-path "$TASKFILE" --from-status "$1" --to-status "$2" --source-persona Executioner) >/dev/null 2>&1; }
# ct <cwd> [args]: run commit_task -> RC OUT ERR
ct() {
  local cwd="$1"; shift; RC=0
  (cd "$cwd" && bash "$S/commit_task.sh" --task-path "$TASKFILE" --source-persona Executioner "$@") >"$TMP/out" 2>"$TMP/err" || RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
}
committed() { g show --no-renames --name-only --format= "${1:-HEAD}" | sort; }
untracked() { g ls-files --others --exclude-standard | sort; }
ocount() { printf '%s\n' "$OUT" | grep -c "$1" || true; }
# standard scenario: old file, flip, then task work
scenario() { # scenario <Name>
  mk_repo; mk_task "$1"
  mkdir -p "$REPO/tests/acceptance/Old"; echo old > "$REPO/tests/acceptance/Old/test_old.sh"
  sleep 1; flip todo in_progress; sleep 1
  echo edit >> "$REPO/src/one.sh"; echo two > "$REPO/src/two.sh"
  mkdir -p "$REPO/tests/acceptance/Whatever_Folder/fixtures"
  echo t > "$REPO/tests/acceptance/Whatever_Folder/test_a.sh"; echo '{}' > "$REPO/tests/acceptance/Whatever_Folder/fixtures/f.json"
  echo n > "$REPO/notes.txt"
}
