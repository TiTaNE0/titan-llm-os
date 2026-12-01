#!/usr/bin/env bash
# task_lane.sh
#
# Get/set of the `lane` frontmatter field of a task (quick-lane routing). `quick` means
# /execute_task runs one builder pass plus the Verification Gateway; `chain` (and an absent
# field) means the full chain. /execute_task reads it from disk at Step 5.8 and flips it to
# `chain` when the quick lane promotes (diff-guard or gateway-judge failure).
#
# --get: print `quick` or `chain`. Only the frontmatter block (between the first two `---`
#        lines) is read; a body `lane:` line and a `# lane:` comment line are ignored. The value
#        is stripped of whitespace, a trailing `# comment` and one pair of quotes. Exactly
#        `quick` is quick; any other non-empty value prints `chain` plus a stderr WARN line.
# Set:   replace the frontmatter `lane:` line, or insert `lane: <v>` before the closing `---`.
#        Atomic (mktemp beside the file, then mv); leaves exactly one `lane:` line.
#
# Contract: Tool_Registry.md § task_lane (registration deferred to a later /graduate).
# Persona Gate: Executioner on set (02_Tasks YAML mutation), same as task_owner.sh.
# Telemetry: MANDATORY on set (write tool). --get is read-only (no telemetry).
#
# Exit codes:
#   0  ok
#   1  task file missing OR write failure (E1)
#   3  bad or missing args, or invalid --lane value (E3; file untouched)
#   4  source_persona != Executioner OR live persona != Executioner (E4)

set -euo pipefail

usage() { echo "Usage: $(basename "$0") --task-path <path> --get | --task-path <path> --lane <quick|chain> --source-persona Executioner"; }

TASK_PATH=""; LANE=""; SOURCE_PERSONA=""; GET=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --task-path)      [[ $# -ge 2 ]] || { echo "E3: --task-path needs a value" >&2; usage >&2; exit 3; }
                      TASK_PATH="$2"; shift 2 ;;
    --lane)           [[ $# -ge 2 ]] || { echo "E3: --lane needs a value" >&2; usage >&2; exit 3; }
                      LANE="$2"; shift 2 ;;
    --source-persona) [[ $# -ge 2 ]] || { echo "E3: --source-persona needs a value" >&2; usage >&2; exit 3; }
                      SOURCE_PERSONA="$2"; shift 2 ;;
    --get)            GET=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "E3: unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

[[ -z "$TASK_PATH" ]] && { echo "E3: --task-path required" >&2; usage >&2; exit 3; }
[[ -f "$TASK_PATH" ]] || { echo "E1: task not found: $TASK_PATH" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
START_TS_MS=$(($(date +%s) * 1000))

yaml_get() {
  awk '/^---$/{c++; if(c==2)exit; next}
       c==1 && /^lane:/{sub(/^lane:[[:space:]]*/,""); print; exit}' "$TASK_PATH"
}

normalize() {
  local v="$1"
  v="${v%%#*}"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  if [[ "$v" == \"*\" && ${#v} -ge 2 ]]; then v="${v:1:${#v}-2}"
  elif [[ "$v" == \'*\' && ${#v} -ge 2 ]]; then v="${v:1:${#v}-2}"
  fi
  printf '%s' "$v"
}

if [[ "$GET" -eq 1 ]]; then
  raw="$(yaml_get)"
  val="$(normalize "$raw")"
  if [[ "$val" == "quick" ]]; then
    echo quick
  else
    if [[ -n "$val" && "$val" != "chain" ]]; then
      echo "WARN: invalid lane '$val', using chain" >&2
    fi
    echo chain
  fi
  exit 0
fi

# Set mode.
[[ -z "$LANE" || -z "$SOURCE_PERSONA" ]] && { echo "E3: --lane and --source-persona required to set" >&2; usage >&2; exit 3; }

emit_err() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" set_task_lane error $((end - START_TS_MS)) "$1" "${SOURCE_PERSONA:-unknown}" 2>/dev/null || true
}

if [[ "$LANE" != "quick" && "$LANE" != "chain" ]]; then
  echo "E3: invalid --lane '$LANE' (allowed: quick chain)" >&2; emit_err E3; exit 3
fi

if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
  echo "E4: source_persona must be 'Executioner'; got '$SOURCE_PERSONA'" >&2; emit_err E4; exit 4
fi
if ! "$SCRIPT_DIR/persona_check.sh" "Executioner"; then
  echo "E4: task_lane requires Executioner persona; persona_check failed" >&2; emit_err E4; exit 4
fi

TMP="$(mktemp "$TASK_PATH.XXXXXX")"
trap 'rm -f "$TMP"' EXIT
awk -v lane="$LANE" '
  /^---$/ {
    c++
    if (c == 2 && !done) { print "lane: " lane; done=1 }
    print
    next
  }
  (c == 1) && /^lane:/ { if (!done) { print "lane: " lane; done=1 }; next }
  { print }
' "$TASK_PATH" > "$TMP"

if ! mv "$TMP" "$TASK_PATH"; then
  echo "E1: failed to write $TASK_PATH" >&2; emit_err E1; exit 1
fi
trap - EXIT

END_TS_MS=$(($(date +%s) * 1000))
"$SCRIPT_DIR/emit_telemetry.sh" set_task_lane success $((END_TS_MS - START_TS_MS)) null "$SOURCE_PERSONA" 2>/dev/null || true
echo "set lane=$LANE"
exit 0
