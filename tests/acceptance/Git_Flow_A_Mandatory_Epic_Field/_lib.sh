#!/usr/bin/env bash
# Shared setup for Git_Flow_A_Mandatory_Epic_Field acceptance tests. Sandbox vaults under mktemp only;
# the live vault is never written and backfill --confirm never runs against it.
# ACC_SKIP_GATEWAY=1 is set; nothing here runs a gateway or a suite loop.
set -uo pipefail
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE TITAN_SESSION_ID TELEMETRY_DIR
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
FAILED=0
pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1" >&2; FAILED=1; }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1 (got '$2', want '$3')"; }
has() { printf '%s' "$2" | grep -qF -- "$3" && pass "$1" || fail "$1 (missing '$3' in '$2')"; }
hasnt() { printf '%s' "$2" | grep -qF -- "$3" && fail "$1 (unexpected '$3')" || pass "$1"; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }
live_sum() { (cd "$VAULT" && find 02_Tasks -type f -print0 | sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
LIVE_BEFORE="$(live_sum)"
live_untouched() { eq "live 02_Tasks byte-identical" "$(live_sum)" "$LIVE_BEFORE"; }

mk_vault() {
  local v="$1" s
  mkdir -p "$v/.scripts" "$v/00_Templates" "$v/01_Projects" "$v/02_Tasks/P" "$v/02_Tasks/Q" "$v/04_Logs/Telemetry"
  for s in create_task task_contract_check backfill_epic_field lib_epic lib_section persona_check emit_telemetry grep_section; do
    cp "$VAULT/.scripts/$s.sh" "$v/.scripts/"
  done
  cp "$VAULT/00_Templates/Task_Template.md" "$v/00_Templates/"
  printf '# P\n' > "$v/01_Projects/P.md"; printf '# Q\n' > "$v/01_Projects/Q.md"
  printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-29T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$v/.session_state.json"
}
# task <path> <type> <epicline|""> [objective]
task() {
  { echo "---"; echo "project: [[P]]"; echo "status: todo"; echo "type: $2"; [ -n "${3:-}" ] && echo "$3"; echo "---"
    echo "# T"; echo; echo "## 📋 Declarative Objective"; echo "- [ ] ${4:-Do the thing}"; echo
    echo "## 🎯 Definition of Done (Success Criteria)"; echo "- [ ] Done"; echo
    echo "## 🧪 Verification Gateway"; echo '- [ ] **Test Command:** `bash x.sh`'; } > "$1"
}
tree_sum() { (cd "$1" && find 02_Tasks -type f -print0 | sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
