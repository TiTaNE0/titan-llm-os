#!/usr/bin/env bash
# Shared helpers for Decision_Log_Atoms acceptance tests. Hermetic: every run uses a mktemp vault with
# copies of the three scripts, the template and the persona files. The live vault is only read (scripts,
# template, git diff) and never written; the live 04_Logs/Decisions must not exist before or after.
set -uo pipefail
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
unset TITAN_SESSION_ID TELEMETRY_DIR
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
FAILED=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; FAILED=1; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
has()   { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1 (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1 (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }
rematch() { if printf '%s\n' "$2" | grep -Eq -- "$3"; then ok "$1"; else bad "$1 (no match /$3/ in: $2)"; fi; }

TEMPLATE="$VAULT/00_Templates/Decision_Log_Template.md"
LIVE_DECISIONS="$VAULT/04_Logs/Decisions"
ENTRY_RE='^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| project: '
FULL_RE='^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| project: [A-Za-z0-9._-]+ \| task: \[\[[^]]*\]\] \| kind: (decision|runbook|deferred|arbiter) \| tier: (pm|council|arbiter|breaker) \| topic: .* \| decision: .* \| basis: .* \| scope: (task|project|global)$'
EXEC_JSON='{"persona":"Executioner","session_id":"acc","started_at":"2026-06-14T00:00:00Z","agent_surface":"test"}'
ARCH_JSON='{"persona":"Architect","session_id":"acc","started_at":"2026-06-14T00:00:00Z","agent_surface":"test"}'

# mkvault <dir> [copy-template: 1|0]
mkvault() {
  mkdir -p "$1/.scripts" "$1/00_Templates"
  cp "$VAULT/.scripts/log_decision.sh" "$VAULT/.scripts/decision_lookup.sh" \
     "$VAULT/.scripts/persona_check.sh" "$VAULT/.scripts/emit_telemetry.sh" "$1/.scripts/"
  [ "${2:-1}" = 1 ] && cp "$TEMPLATE" "$1/00_Templates/"
  printf '%s\n' "$EXEC_JSON" > "$1/.session_state.json"
}
# ld <vault> <args...> / lk <vault> <args...>
ld() { local v="$1"; shift; "$v/.scripts/log_decision.sh" "$@"; }
lk() { local v="$1"; shift; "$v/.scripts/decision_lookup.sh" "$@"; }
# good <vault> <project> <task> <topic> [scope] [kind] [tier]: valid write
good() {
  ld "$1" --project "$2" --task "$3" --kind "${6:-decision}" --tier "${7:-pm}" --topic "$4" \
     --decision "the verdict" --basis "PRD 15" --scope "${5:-project}" --source-persona Executioner
}
# snap <dir>: sorted file list with checksums (empty when dir absent)
snap() { [ -d "$1" ] && find "$1" -type f | sort | while IFS= read -r f; do cksum "$f"; done; return 0; }
ents() { grep -cE "$ENTRY_RE" "$1" 2>/dev/null || true; }
# entry <ts> <project> <topic>: fixture entry line
entry() { printf '%s\n' "- $1 | project: $2 | task: [[T]] | kind: decision | tier: pm | topic: $3 | decision: d | basis: b | scope: project"; }
seed() { cat "$TEMPLATE" > "$1"; }

[ -f "$VAULT/.scripts/log_decision.sh" ] || { echo "FAIL: log_decision.sh missing" >&2; exit 1; }
[ -f "$VAULT/.scripts/decision_lookup.sh" ] || { echo "FAIL: decision_lookup.sh missing" >&2; exit 1; }
LIVE_EXISTED_AT_START=0; [ -e "$LIVE_DECISIONS" ] && LIVE_EXISTED_AT_START=1
