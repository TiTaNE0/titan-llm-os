#!/usr/bin/env bash
# log_decision.sh
#
# Decision-memory write atom (Orchestrator v2.1 resolution ladder). Appends one entry
# line to the per-project decision log under 04_Logs/Decisions/<project>.md, or to
# 04_Logs/Decisions/_global.md when --scope global. Seeds the file from
# 00_Templates/Decision_Log_Template.md when absent.
#
# Entry line (under ## Entries):
#   - <ISO8601Z> | project: <project> | task: [[<task>]] | kind: <kind> | tier: <tier> | topic: <topic> | decision: <decision> | basis: <basis> | scope: <scope>
#
# Contract: Tool_Registry.md § log_decision (registration deferred to
#           [[Graduate_Autonomy_v2_1_Kernel]] — no Brain file is edited here).
# Idempotent: No (append-only log, each call is a new record).
# Persona Gate: Executioner via persona_check.sh.
# Telemetry: MANDATORY per Composition Rule 3.
#
# Exit codes:
#   0  appended
#   1  cannot create 04_Logs/Decisions/, cannot seed the file, or append failed (E1)
#   3  missing field, invalid enum, multi-line field, invalid project name, unknown flag,
#      entry line longer than MAX_LINE_BYTES (E3)
#   4  source_persona != Executioner OR live persona != Executioner (E4)

set -euo pipefail

ALLOWED_KINDS="decision runbook deferred arbiter"
ALLOWED_TIERS="pm council arbiter breaker"
ALLOWED_SCOPES="task project global"
# Max bytes of the whole entry line (newline excluded). The bash printf builtin flushes in
# 1024-byte chunks, so a line plus its newline above 1024 bytes becomes several write()
# calls and concurrent appenders can tear it. Stress test (6 writers x 15 calls, 25 trials
# per length): 1023-byte lines clean, 1024-byte and longer torn in 20-50% of trials. 1000
# keeps a margin below that boundary.
MAX_LINE_BYTES=1000

usage() {
  cat <<EOF
Usage: $(basename "$0") --project <name> --task <[[Name]]|Name> --kind <enum> --tier <enum> \\
                        --topic <text> --decision <text> --basis <text> --scope <enum> \\
                        --source-persona <name>

All flags required (an empty value counts as missing).
  --kind <enum>             $ALLOWED_KINDS
  --tier <enum>             $ALLOWED_TIERS
  --scope <enum>            $ALLOWED_SCOPES  (global writes to _global.md)
  --project <name>          Safe file stem: A-Za-z0-9._- only, not starting with _ or .
  --topic/--decision/--basis  Single-line free text; the whole entry line (timestamp and
                            all nine fields) must be at most $MAX_LINE_BYTES bytes
  --source-persona <name>   Caller-claimed persona (must be Executioner)

Exit codes:
  0  appended
  1  directory/seed/append failure (E1)
  3  missing/invalid args, or entry line over $MAX_LINE_BYTES bytes (E3)
  4  persona mismatch or wrong persona (E4)
EOF
}

PROJECT=""
TASK=""
KIND=""
TIER=""
TOPIC=""
DECISION=""
BASIS=""
SCOPE=""
SOURCE_PERSONA=""

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"

emit_err() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" log_decision error $((end - START_TS_MS)) "$1" "${SOURCE_PERSONA:-unknown}" "${TASK:-null}" 2>/dev/null || true
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --project|--task|--kind|--tier|--topic|--decision|--basis|--scope|--source-persona)
      if [[ $# -lt 2 ]]; then
        echo "E3: missing value for $1" >&2; emit_err E3; exit 3
      fi
      case "$1" in
        --project)        PROJECT="$2" ;;
        --task)           TASK="$2" ;;
        --kind)           KIND="$2" ;;
        --tier)           TIER="$2" ;;
        --topic)          TOPIC="$2" ;;
        --decision)       DECISION="$2" ;;
        --basis)          BASIS="$2" ;;
        --scope)          SCOPE="$2" ;;
        --source-persona) SOURCE_PERSONA="$2" ;;
      esac
      shift 2 ;;
    *) echo "E3: unknown arg: $1" >&2; usage >&2; emit_err E3; exit 3 ;;
  esac
done

for pair in "project:$PROJECT" "task:$TASK" "kind:$KIND" "tier:$TIER" "topic:$TOPIC" \
            "decision:$DECISION" "basis:$BASIS" "scope:$SCOPE" "source-persona:$SOURCE_PERSONA"; do
  if [[ -z "${pair#*:}" ]]; then
    echo "E3: missing required arg --${pair%%:*}" >&2; usage >&2; emit_err E3; exit 3
  fi
done

in_set() { local v="$1"; shift; for a in "$@"; do [[ "$v" == "$a" ]] && return 0; done; return 1; }

if ! in_set "$KIND" $ALLOWED_KINDS; then
  echo "E3: invalid --kind '$KIND' (allowed: $ALLOWED_KINDS)" >&2; emit_err E3; exit 3
fi
if ! in_set "$TIER" $ALLOWED_TIERS; then
  echo "E3: invalid --tier '$TIER' (allowed: $ALLOWED_TIERS)" >&2; emit_err E3; exit 3
fi
if ! in_set "$SCOPE" $ALLOWED_SCOPES; then
  echo "E3: invalid --scope '$SCOPE' (allowed: $ALLOWED_SCOPES)" >&2; emit_err E3; exit 3
fi

# The entry is one line; an LF or CR in any field would corrupt the log.
for pair in "project:$PROJECT" "task:$TASK" "kind:$KIND" "tier:$TIER" "topic:$TOPIC" \
            "decision:$DECISION" "basis:$BASIS" "scope:$SCOPE" "source-persona:$SOURCE_PERSONA"; do
  val="${pair#*:}"
  if [[ "$val" == *$'\n'* || "$val" == *$'\r'* ]]; then
    echo "E3: --${pair%%:*} must be single-line" >&2; emit_err E3; exit 3
  fi
done

# Blocks path traversal and the reserved _global stem.
case "$PROJECT" in
  ''|_*|.*|*[!A-Za-z0-9._-]*)
    echo "E3: invalid --project '$PROJECT' (A-Za-z0-9._- only, not starting with _ or .)" >&2
    emit_err E3; exit 3 ;;
esac

# ============================================================================
# ENFORCEMENT BLOCK (persona-origin guard, Composition Rule 5)
# ============================================================================

if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
  echo "E4: source_persona must be 'Executioner'; got '$SOURCE_PERSONA'" >&2
  emit_err E4
  exit 4
fi

if ! "$SCRIPT_DIR/persona_check.sh" "Executioner"; then
  echo "E4: log_decision requires Executioner persona; persona_check failed (see above)" >&2
  emit_err E4
  exit 4
fi

# ============================================================================

TASK_NAME="${TASK#[[}"
TASK_NAME="${TASK_NAME%]]}"

ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
LINE="- $ISO | project: $PROJECT | task: [[$TASK_NAME]] | kind: $KIND | tier: $TIER | topic: $TOPIC | decision: $DECISION | basis: $BASIS | scope: $SCOPE"

# Refuse before any filesystem side effect (no mkdir, no seeding). wc -c counts bytes, not
# characters, which is what the write() size depends on.
LINE_BYTES="$(printf '%s' "$LINE" | wc -c | tr -d ' ')"
if [[ "$LINE_BYTES" -gt "$MAX_LINE_BYTES" ]]; then
  echo "E3: entry line is $LINE_BYTES bytes; max is $MAX_LINE_BYTES (shorten --topic/--decision/--basis)" >&2
  emit_err E3; exit 3
fi

DIR="$VAULT_DIR/04_Logs/Decisions"
if [[ "$SCOPE" == "global" ]]; then
  FILE="$DIR/_global.md"
else
  FILE="$DIR/$PROJECT.md"
fi
TEMPLATE="$VAULT_DIR/00_Templates/Decision_Log_Template.md"

if ! mkdir -p "$DIR"; then
  echo "E1: cannot create $DIR" >&2; emit_err E1; exit 1
fi

# Seed with link(): without -f it fails with EEXIST, so check and create are one atomic
# step. The first creator wins and an existing file (possibly already holding entries) is
# never replaced; mv -n would be a check-then-rename race.
if [[ ! -e "$FILE" ]]; then
  TMPF="$(mktemp "$DIR/.seed.XXXXXX")" || { echo "E1: cannot create temp file in $DIR" >&2; emit_err E1; exit 1; }
  if [[ -f "$TEMPLATE" ]]; then
    cat "$TEMPLATE" > "$TMPF" || true
  else
    printf '# Decision Log\n\n## Entries\n' > "$TMPF" || true
  fi
  ln "$TMPF" "$FILE" 2>/dev/null || true
  rm -f "$TMPF"
  if [[ ! -e "$FILE" ]]; then
    echo "E1: cannot seed $FILE" >&2; emit_err E1; exit 1
  fi
fi

# Single O_APPEND write: atomic against concurrent appenders only because the line was
# capped at MAX_LINE_BYTES above, so printf emits it in one write() call.
if ! printf '%s\n' "$LINE" >> "$FILE"; then
  echo "E1: append failed: $FILE" >&2; emit_err E1; exit 1
fi

END_TS_MS=$(($(date +%s) * 1000))
"$SCRIPT_DIR/emit_telemetry.sh" log_decision success $((END_TS_MS - START_TS_MS)) null "$SOURCE_PERSONA" "$TASK_NAME" 2>/dev/null || true

echo "logged: 04_Logs/Decisions/$(basename "$FILE") $LINE"
exit 0
