#!/usr/bin/env bash
# Shared setup for Repin_Vault_Tests_After_Ladder_Wiring acceptance tests. Sourced, not run.
# The live vault and the kit are only read; every mutation happens in mktemp copies.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR ORCH_RUN_ID

VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
KIT="$(cd "${KIT_ROOT:-$HOME/AI_Workflow/claude-agent-kit}" && pwd -P)"
CMDS="$KIT/project-template/.claude/commands"
EXEC_MD="$CMDS/execute_task.md"
TICK_MD="$CMDS/orchestrator_tick.md"
FW_DIR="Execute_Task_Coordinator_Source_Firewall"
ACC="$VAULT/tests/acceptance"
CHAIN="$VAULT/tests/test_chain_consolidation.sh"
TASKFILE="$VAULT/02_Tasks/TiTan_LLM_OS/Repin_Vault_Tests_After_Ladder_Wiring.md"
# /close_task archives the task file; resolve it from 02_Tasks first, else from any archive year
if [ ! -f "$TASKFILE" ]; then
  for a in "$VAULT"/99_Archive/Tasks/*/TiTan_LLM_OS/Repin_Vault_Tests_After_Ladder_Wiring.md; do [ -f "$a" ] && { TASKFILE="$a"; break; }; done
fi

# the six edited tests, relative to the vault root
EDITED=(
  tests/test_execute_task_coordinator_firewall.sh
  "tests/acceptance/$FW_DIR/test_dod3_builder_failure_orchestrator.sh"
  "tests/acceptance/$FW_DIR/test_dod3_dod4_no_takeover_rules.sh"
  tests/acceptance/PM_Reviewer_Single_Pass_Findings/test_dod2_step8_revision_loop.sh
  tests/acceptance/Close_Task_Integrate_Step_And_Orchestrator_Opt_In/test_dod1_runbook_wiring.sh
  tests/test_chain_consolidation.sh
)

TMP="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$TMP"' EXIT
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1" >&2; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
done_() { [ "$FAILS" -eq 0 ] && exit 0; echo "$FAILS failed" >&2; exit 1; }
# bounded <secs> <cmd...> : macOS has no timeout; exit 142 means the alarm fired
bounded() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
# has_line_prefix <file> <fixed string> : some line of the file starts with the string
has_line_prefix() { awk -v p="$2" 'index($0, p) == 1 { f = 1 } END { exit !f }' "$1"; }
# in_file <file> <fixed string> : file-based grep, no pipe
in_file() { grep -qF -- "$2" "$1"; }

# queue + guard snapshots
queue_sum() { if [ -f "$VAULT/Needs_Attention.md" ]; then cksum < "$VAULT/Needs_Attention.md"; else echo no-queue; fi; }
brain_sum() { ( cd "$VAULT" && git ls-files 03_Brain | xargs shasum | shasum ); }
kit_text_sum() { shasum "$CMDS"/*.md "$KIT/global/agents/pm-reviewer.md" | shasum; }

# mutate <src> <dst> <fixed-string-to-delete-or-replace> [replacement] : perl fixed-string, first and all occurrences
mutate() { M_FROM="$3" M_TO="${4-}" perl -0pe 'BEGIN{$f=$ENV{M_FROM};$t=$ENV{M_TO}} s/\Q$f\E/$t/g' "$1" > "$2"; }
