#!/usr/bin/env bash
# Shared sandbox for Attention_Queue_Human_Only_Rework acceptance tests. Every atom call runs from a
# copied atom set inside a mktemp vault ("v space": the path holds a space) with an explicit queue file.
# The live Needs_Attention.md and live task folders are never passed to an atom; its shasum is recorded
# at source time and re-checked by finish(). ACC_SKIP_GATEWAY=1: no gateway or suite loop runs here.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C TZ=UTC GIT_TERMINAL_PROMPT=0 ACC_SKIP_GATEWAY=1
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export TELEMETRY_DIR="$TMP/tel"; mkdir -p "$TELEMETRY_DIR"
FAILED=0
fail() { echo "FAIL: $1" >&2; FAILED=1; }
pass() { echo "ok: $1"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected [$3] got [$2])"; fi; }
has() { if printf '%s' "$2" | grep -Fq -- "$3"; then pass "$1"; else fail "$1 (missing [$3] in [$2])"; fi; }
hasnt() { if printf '%s' "$2" | grep -Fq -- "$3"; then fail "$1 (unexpected [$3] in [$2])"; else pass "$1"; fi; }
sha_of() { if [ -f "$1" ]; then shasum "$1" | cut -d' ' -f1; else echo absent; fi; }
LIVE_Q="$VAULT/Needs_Attention.md"
LIVE_SHA0="$(sha_of "$LIVE_Q")"
finish() {
  eq "live Needs_Attention.md byte-identical at end of this test" "$(sha_of "$LIVE_Q")" "$LIVE_SHA0"
  [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1
}

RED_REF=2dc2fa4
TAB="$(printf '\t')"
ATOMS="queue_attention.sh resolve_attention.sh sweep_attention.sh stale_lock_scan.sh persona_check.sh emit_telemetry.sh"

# mkvault <name> [persona]: sets MV to a fresh sandbox vault root with copied working-tree atoms.
mkvault() {
  local persona="${2:-Executioner}" a
  MV="$TMP/$1/v space"
  mkdir -p "$MV/.scripts" "$MV/00_Templates" "$MV/02_Tasks" "$MV/99_Archive/Tasks/2026"
  for a in $ATOMS; do cp "$VAULT/.scripts/$a" "$MV/.scripts/$a"; done
  chmod +x "$MV/.scripts/"*.sh
  cp "$VAULT/00_Templates/Needs_Attention_Template.md" "$MV/00_Templates/"
  printf '{\n  "persona": "%s",\n  "session_id": "acc",\n  "started_at": "2026-12-01T00:00:00Z",\n  "agent_surface": "test"\n}\n' "$persona" > "$MV/.session_state.json"
}
# ref_script <vault-root> <script>: replace a sandbox atom by its RED_REF version.
ref_script() {
  git -C "$VAULT" show "$RED_REF:.scripts/$2" > "$1/.scripts/$2" 2>/dev/null || fail "ref $RED_REF:.scripts/$2 unavailable"
  chmod +x "$1/.scripts/$2"
}
mk_task() { # <path> <status> [body]
  mkdir -p "$(dirname "$1")"
  printf -- '---\nproject: [[P]]\nstatus: %s\n---\n\n# T\n%s\n' "$2" "${3:-}" > "$1"
}
norm_ts() { sed -E 's/queued: [0-9TZ:-]+/queued: TS/g; s/resolved_at: [0-9TZ:-]+/resolved_at: TS/g'; }

# main_fixture <vault-root> <queue-path>: task files plus a queue covering archived/live/orphan cases.
main_fixture() {
  local v="$1" q="$2" A="$1/99_Archive/Tasks/2026/P" L="$1/02_Tasks/P" ts="queued: 2026-11-20T00:00:00Z" src="source: orchestrator"
  mk_task "$A/A1.md" done; mk_task "$A/A1d.md" done; mk_task "$A/C1.2 Alpha - beta.md" done; mk_task "$A/HO.md" done
  mk_task "$A/A2.md" cancelled
  mk_task "$A/A3.md" done; mk_task "$L/A3.md" blocked
  mk_task "$A/A4.md" todo "status: done"
  mk_task "$L/O1.md" blocked
  mk_task "$L/O2.md" in_progress
  mk_task "$A/O3.md" done
  mk_task "$A/O5.md" cancelled
  mk_task "$L/O6.md" todo
  mk_task "$L/L1.md" in_progress
  mk_task "$L/LD.md" done
  mk_task "$A/NoRun.md" done
  cat > "$q" <<EOQ
# Needs Attention
\`\`\`
- [ ] [[<task>]] | state: <state> | source: <source> | run_id: <run_id> | queued: <ISO8601> | reason: <reason>
\`\`\`
- [ ] [[A1]] | state: spec_gate | $src | run_id: hdr | $ts | reason: fake line above Open
## Open
- [ ] [[A1]] | state: spec_gate | $src | run_id: a1 | $ts | reason: r
- [ ] [[A1d]] | state: close_gate | $src | run_id: d1 | $ts | reason: dup
- [ ] [[A1d]] | state: close_gate | $src | run_id: d1 | $ts | reason: dup
- [ ] [[C1.2 Alpha - beta]] | state: retries_exhausted | $src | run_id: c1 | $ts | reason: dotted name
- [ ] [[HO]] | state: human_only | trigger: H3 | $src | run_id: ho1 | $ts | reason: human
- [ ] [[A2]] | state: spec_gate | $src | run_id: a2 | $ts | reason: archived cancelled
- [ ] [[A3]] | state: panel_escalate | $src | run_id: a3 | $ts | reason: live copy wins
- [ ] [[A4]] | state: spec_gate | $src | run_id: a4 | $ts | reason: body only done
- [ ] [[O1]] | state: orphaned_lock | $src | run_id: o1 | $ts | reason: live blocked
- [ ] [[O2]] | state: orphaned_lock | $src | run_id: o2 | $ts | reason: live in_progress
- [ ] [[O3]] | state: orphaned_lock | $src | run_id: o3 | $ts | reason: archived done
- [ ] [[O5]] | state: orphaned_lock | $src | run_id: o5 | $ts | reason: archived cancelled
- [ ] [[O6]] | state: orphaned_lock | $src | run_id: o6 | $ts | reason: live todo
- [ ] [[O4]] | state: orphaned_lock | $src | run_id: o4 | $ts | reason: no file
- [ ] [[L1]] | state: close_gate | $src | run_id: l1 | $ts | reason: live in_progress
- [ ] [[LD]] | state: spec_gate | $src | run_id: ld | $ts | reason: live done is not archived
- [ ] [[NoRun]] | state: spec_gate | $src | $ts | reason: no run id
- [ ] [[A1]] state: spec_gate malformed
- [x] [[A1]] | state: spec_gate | $src | run_id: chk | $ts | reason: r | resolved: fixed_code | resolved_at: 2026-11-21T00:00:00Z
## Resolved
- [ ] [[A1]] | state: spec_gate | $src | run_id: after | $ts | reason: unchecked after Resolved heading
EOQ
}
# Expected sweep result on main_fixture: "task<TAB>state<TAB>run<TAB>rule" sorted.
MAIN_EXPECT="$(printf '%s\n' \
  "A1${TAB}spec_gate${TAB}a1${TAB}archived_done" \
  "A1d${TAB}close_gate${TAB}d1${TAB}archived_done" \
  "A1d${TAB}close_gate${TAB}d1${TAB}archived_done" \
  "C1.2 Alpha - beta${TAB}retries_exhausted${TAB}c1${TAB}archived_done" \
  "HO${TAB}human_only${TAB}ho1${TAB}archived_done" \
  "O1${TAB}orphaned_lock${TAB}o1${TAB}orphan_not_in_progress" \
  "O3${TAB}orphaned_lock${TAB}o3${TAB}archived_done" \
  "O5${TAB}orphaned_lock${TAB}o5${TAB}orphan_not_in_progress" \
  "O6${TAB}orphaned_lock${TAB}o6${TAB}orphan_not_in_progress" | LC_ALL=C sort)"
sweep() { /bin/bash "$MV/.scripts/sweep_attention.sh" --source-persona Executioner --queue-file "$1"; }
