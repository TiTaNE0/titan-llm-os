#!/usr/bin/env bash
# Shared helpers for Fetch_Depends_On_Guard acceptance tests.
# Hermetic: every scenario lives in a mktemp vault holding COPIES of the scripts and template.
# The live vault is only read (script/template copies, git show of the pre-change ref) and never
# written. Independent of tests/test_fetch_depends_on.sh. bash 3.2 safe (run_all.sh uses /bin/bash).
# No section counts or ranks are hard-coded (a parallel session edits the template sections).
set -uo pipefail
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_OPTIONAL_LOCKS=0
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
RED_REF="${ACC_RED_REF:-31ee5b9b25ffabd4c82b3b6feff1e599bc91117c}"
REAL_GIT="$(command -v git)"
FAILED=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; FAILED=1; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
has()   { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1 (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1 (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }

"$REAL_GIT" -C "$VAULT" rev-parse --verify --quiet "$RED_REF^{commit}" >/dev/null \
  || { echo "FAIL: pinned pre-change ref $RED_REF does not resolve" >&2; exit 1; }

# red_script <name> <dest>: the pre-change copy of .scripts/<name>.sh (read-only git show).
red_script() {
  "$REAL_GIT" -C "$VAULT" show "$RED_REF:.scripts/$1.sh" > "$2" 2>/dev/null \
    || { bad "RED ref does not resolve for $1"; return 1; }
  chmod +x "$2"
}

SCRIPTS="fetch_next_task create_task lib_epic persona_check emit_telemetry grep_section"
# mkvault <dir> [red]: temp vault with script copies (red: pre-change fetch and create_task).
mkvault() {
  local s
  mkdir -p "$1/.scripts" "$1/00_Templates" "$1/01_Projects" "$1/02_Tasks/P" "$1/02_Tasks/Q" \
    "$1/99_Archive/Tasks/2026/P" "$1/04_Logs/Telemetry"
  for s in $SCRIPTS; do cp "$VAULT/.scripts/$s.sh" "$1/.scripts/"; done
  if [ "${2:-}" = red ]; then
    red_script fetch_next_task "$1/.scripts/fetch_next_task.sh"
    red_script create_task "$1/.scripts/create_task.sh"
    grep -v '^depends_on:' "$VAULT/00_Templates/Task_Template.md" > "$1/00_Templates/Task_Template.md"
  else
    cp "$VAULT/00_Templates/Task_Template.md" "$1/00_Templates/"
  fi
  chmod +x "$1/.scripts/"*.sh
  printf '# P\n' > "$1/01_Projects/P.md"; printf '# Q\n' > "$1/01_Projects/Q.md"
  printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$1/.session_state.json"
}

# ---- fetch fixtures ----------------------------------------------------------------------
# newsb <name> [red]: fresh sandbox; sets SB.
newsb() { SB="$TMP/$1"; mkvault "$SB" "${2:-}"; }
# task <relpath-under-SB> <status> <priority> [raw frontmatter lines...]
task() {
  local p="$SB/$1" st="$2" pr="$3"; shift 3
  mkdir -p "$(dirname "$p")"
  { printf -- '---\nproject: [[P]]\nstatus: %s\npriority: %s\ntype: task\n' "$st" "$pr"
    local l; for l in "$@"; do printf '%s\n' "$l"; done
    printf -- '---\n\n# t\n'; } > "$p"
}
# dep <relpath> <status>: a dependency file (no depends_on).
dep() { task "$1" "$2" medium; }
# board <names...>: Todo column in the given order, then a Done column the fetcher must not read.
board() {
  { printf '# Board\n\n## Todo\n'; local n; for n in "$@"; do printf -- '- [[%s]]\n' "$n"; done
    printf '\n## Done\n- [[Ghost_Done_Item]]\n'; } > "$SB/B.md"
}
# fetch [sandbox]: run that sandbox's fetch_next_task.sh for project P; sets RC OUT ERR.
fetch() {
  local sb="${1:-$SB}"; RC=0
  OUT="$("$sb/.scripts/fetch_next_task.sh" --project P --board "$sb/B.md" --tasks-dir "$sb/02_Tasks/P" 2>"$TMP/ferr")" || RC=$?
  ERR="$(cat "$TMP/ferr")"
}
# expect_fetch <label> <want_out_or_empty> <want_rc>
expect_fetch() { fetch; eq "$1: stdout" "$OUT" "$2"; eq "$1: rc" "$RC" "$3"; }
# skipped <label>: task T alone on the board is skipped (rc 1, empty stdout, silent).
skipped() { board T; fetch; eq "$1: skipped rc" "$RC" 1; eq "$1: skipped stdout empty" "$OUT" ""; eq "$1: skipped silently" "$ERR" ""; }
returned() { board T; fetch; eq "$1: returned stdout" "$OUT" "T"; eq "$1: returned rc" "$RC" 0; }
# dependent <fm line...>: write the dependent task T (todo, high) in 02_Tasks/P.
dependent() { task "02_Tasks/P/T.md" todo high "$@"; }
