#!/usr/bin/env bash
# Shared sandbox for Attention_Queue_Stale_Entry_Sweep acceptance tests. Builds a temp vault root
# (own git repo, copies of the working-tree atoms and of the gateway test) under mktemp only. The real
# vault is read only; the live-queue test is gated behind ACC_SKIP_GATEWAY=1 plus ACC_LIVE_SWEEP=1.
# ACC_SKIP_GATEWAY=1: no gateway or suite loop of the real vault runs here.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR ASW_SKIP_LIVE ASW_RED_REF
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C TZ=UTC GIT_TERMINAL_PROMPT=0 ACC_SKIP_GATEWAY=1
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
FAILED=0
fail() { echo "FAIL: $1" >&2; FAILED=1; }
pass() { echo "ok: $1"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected [$3] got [$2])"; fi; }
has() { if printf '%s' "$2" | grep -Fq -- "$3"; then pass "$1"; else fail "$1 (missing [$3] in [$2])"; fi; }
hasnt() { if printf '%s' "$2" | grep -Fq -- "$3"; then fail "$1 (unexpected [$3] in [$2])"; else pass "$1"; fi; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

PRE_FIX_REF=6e80a68
SWEEP_NOTE="task closed - archived as done (Attention_Queue_Stale_Entry_Sweep)"
SWEEP_ARGS=(--resolution duplicate --source-persona Executioner --note "$SWEEP_NOTE")
TAB="$(printf '\t')"
export TELEMETRY_DIR="$TMP/tel"; mkdir -p "$TELEMETRY_DIR"

mk_task() { # <path> <status> [body]
  mkdir -p "$(dirname "$1")"
  printf -- '---\nproject: [[P]]\nstatus: %s\n---\n\n# T\n%s\n' "$2" "${3:-}" > "$1"
}

# sandbox <dir> [fixed|prefix]: temp vault root with 02_Tasks, 99_Archive/Tasks, atoms, gateway test and queue.
# The sandbox git history holds the PRE-FIX resolve_attention.sh (ASW_RED_REF=HEAD), the working tree holds
# the script under test (fixed) unless "prefix" is requested.
sandbox() {
  local d="$1" mode="${2:-fixed}" q="queued: 2026-11-20T00:00:00Z"
  SB="$d"; mkdir -p "$d/.scripts" "$d/tests" "$d/02_Tasks/P" "$d/99_Archive/Tasks/2026/P"
  if ! git -C "$VAULT" show "$PRE_FIX_REF:.scripts/resolve_attention.sh" > "$d/.scripts/resolve_attention.sh" 2>/dev/null; then
    fail "pre-fix ref $PRE_FIX_REF not available"; fi
  cp "$VAULT/.scripts/persona_check.sh" "$VAULT/.scripts/emit_telemetry.sh" "$d/.scripts/"
  cp "$VAULT/tests/test_attention_stale_sweep.sh" "$d/tests/"
  chmod +x "$d/.scripts/"*.sh
  printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$d/.session_state.json"
  (cd "$d" && git init -q -b main && git config user.name T && git config user.email t@e.com \
     && git add .scripts && git commit -q -m prefix)
  [ "$mode" = fixed ] && { cp "$VAULT/.scripts/resolve_attention.sh" "$d/.scripts/resolve_attention.sh"; chmod +x "$d/.scripts/resolve_attention.sh"; }
  local A="$d/99_Archive/Tasks/2026/P" L="$d/02_Tasks/P"
  mk_task "$A/Re Alpha.md" done
  mk_task "$A/C1.2 Beta - gamma.md" done
  mk_task "$A/Done One.md" done
  mk_task "$A/Done Pre.md" done
  mk_task "$A/Cancelled One.md" cancelled
  mk_task "$L/Live Blocked.md" blocked
  mk_task "$L/Live Delegated.md" delegated
  mk_task "$L/Live Todo.md" todo
  cat > "$d/Needs_Attention.md" <<EOQ
# Needs Attention
- [ ] [[<task>]] | state: <state> | source: <source> | run_id: <run_id> | queued: <ISO8601> | reason: <reason>
## Open
- [x] [[Re Alpha]] | state: orphaned_lock | source: orchestrator | run_id: run-R1 | $q | reason: r | resolved: fixed_code | resolved_at: 2026-11-21T00:00:00Z
- [ ] [[Re Alpha]] | state: orphaned_lock | source: orchestrator | run_id: run-R1 | $q | reason: r
- [ ] [[C1.2 Beta - gamma]] | state: close_gate | source: orchestrator | run_id: run-B | $q | reason: b1
- [ ] [[C1.2 Beta - gamma]] | state: spec_gate | source: orchestrator | run_id: run-B | $q | reason: b2
- [ ] [[Live Blocked]] | state: spec_gate | source: orchestrator | run_id: run-L1 | $q | reason: live blocked
- [ ] [[Live Delegated]] | state: close_gate | source: orchestrator | run_id: run-L2 | $q | reason: live delegated
- [ ] [[Live Delegated]] | state: orphaned_lock | source: orchestrator | run_id: run-L3 | $q | reason: live delegated again
- [ ] [[Live Todo]] | state: spec_gate | source: orchestrator | run_id: run-L4 | $q | reason: mentions [[Done One]] | state: no_progress | run_id: run-D1
- [ ] [[Cancelled One]] | state: spec_gate | source: orchestrator | run_id: run-C | $q | reason: cancelled not done
- [ ] [[Done One]] | state: no_progress | source: orchestrator | run_id: run-D1 | $q | reason: dup
- [ ] [[Done One]] | state: no_progress | source: orchestrator | run_id: run-D1 | $q | reason: dup
- [x] [[Done Pre]] | state: close_gate | source: orchestrator | run_id: run-P | $q | reason: pre | resolved: fixed_code | resolved_at: 2026-11-21T00:00:00Z
EOQ
}

gw() { # run the sandbox gateway; sets GOUT, GRC
  GRC=0; GOUT="$(cd "$SB" && ASW_RED_REF=HEAD bash tests/test_attention_stale_sweep.sh 2>&1)" || GRC=$?
}
kv() { printf '%s\n' "$GOUT" | sed -n "s/^$1=//p" | head -1; }

# sweep: the coordinator procedure (spec step 3) against the sandbox, driven only by the gateway STALE lines.
SWEEP_CALLS=0; SWEEP_BAD=0
sweep() {
  local _ t s r out rc
  SWEEP_CALLS=0; SWEEP_BAD=0
  while IFS="$TAB" read -r _ t s r; do
    [ -n "$t" ] || continue
    SWEEP_CALLS=$((SWEEP_CALLS + 1))
    rc=0; out="$("$SB/.scripts/resolve_attention.sh" --task "$t" --state "$s" --run-id "$r" "${SWEEP_ARGS[@]}" 2>&1)" || rc=$?
    case "$out" in resolved:*) [ "$rc" -eq 0 ] || SWEEP_BAD=$((SWEEP_BAD + 1)) ;; *) SWEEP_BAD=$((SWEEP_BAD + 1)); echo "sweep call [$t/$s/$r] rc=$rc: $out" >&2 ;; esac
  done < <(printf '%s\n' "$GOUT" | grep "^STALE${TAB}")
}
tree_fp() { (cd "$SB" && find 02_Tasks 99_Archive -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
