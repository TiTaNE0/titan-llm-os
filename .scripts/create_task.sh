#!/usr/bin/env bash
# create_task.sh
#
# Atom: scaffold a new task .md from 00_Templates/Task_Template.md into
# 02_Tasks/<project>/<title>.md with filled YAML frontmatter. Write-once.
# Persona-origin-guarded via persona_check.sh. The four agent-populated sections
# (research_notes, spec, validator_report, verification_output) are left
# present-and-empty by construction — the template ships them as blockquote+anchor,
# and this atom copies the template verbatim, substituting only YAML + title.
#
# Contract: Tool_Registry.md § create_task
# Idempotent: No (write-once; second create with same title → E3 collision,
#             checked across BOTH 02_Tasks/ and 99_Archive/ so closed-then-recreated
#             titles still collide — wiki-links require global basename uniqueness).
# Persona Gate: Executioner (enforced via persona_check.sh, not declaration alone).
# Telemetry: MANDATORY per Composition Rule 3.
#
# Priority enum note: the Tool_Registry contract text reads enum[low,med,high],
# but the Task_Template default, the /new_task macro (priority=medium), and every
# existing task file use low|medium|high. This atom honors the de-facto enum
# (low|medium|high); the `med` typo in the contract should be fixed via /graduate.
#
# Epic (Git flow rule 2): --epic is required; an open epic task title of the same project
# (02_Tasks/<project>/<title>.md with type: epic) or the explicit value none.
#
# Dependencies: --depends-on <title> (repeatable) writes a depends_on list to the frontmatter;
# fetch_next_task.sh skips the task until every named task has status done. Without the flag
# the template's depends_on line is removed, so the output is unchanged.
#
# Lane: --lane <quick|chain> (optional) writes a `lane:` frontmatter line, replacing the template's
# `# lane:` comment line (or, when the template has none, inserted after `priority:`). Without the
# flag the template is copied verbatim and the lane is absent, which means chain. Read/flipped by
# task_lane.sh; /execute_task routes on it (Step 5.8).
#
# Exit codes:
#   0  success
#   1  project passport missing in 01_Projects/ (E1)
#   3  missing/invalid args (incl. --epic) OR title collision in 02_Tasks/ or 99_Archive/ (E3)
#   4  source_persona != Executioner OR live persona != Executioner (E4)

set -euo pipefail

ALLOWED_PRIORITIES="low medium high"

usage() {
  cat <<EOF
Usage: $(basename "$0") --title <name> --project <name> --priority <enum> --epic <epic|none> --source-persona <name>

Required:
  --title <name>             Task title (also the .md basename; must be globally unique)
  --project <name>           Project key — must have a passport at 01_Projects/<name>.md
  --priority <enum>          $ALLOWED_PRIORITIES
  --epic <title|[[title]]|none>
                             Open epic task of this project (type: epic in 02_Tasks/<project>/), or none
  --source-persona <name>    Caller-claimed persona (must be Executioner)

Optional:
  --objective <text>         Populate § Declarative Objective with this text instead of the
                             template placeholder (back-compatible: placeholder kept if omitted)
  --depends-on <title|[[title]]>
                             Repeatable. Task that must have status done before fetch_next_task.sh returns this task
  --lane <quick|chain>       Execution lane. quick = one builder pass plus the Verification Gateway
                             (only when the /new_task quick checklist holds); omitted = chain

Exit codes:
  0  success
  1  project passport missing in 01_Projects/ (E1)
  3  missing/invalid args OR title collision in 02_Tasks/ or 99_Archive/ (E3)
  4  persona mismatch or wrong persona (E4)
EOF
}

TITLE=""
PROJECT=""
PRIORITY=""
SOURCE_PERSONA=""
OBJECTIVE=""
EPIC=""
LANE=""
LANE_SET=0
DEPS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --title)          TITLE="$2"; shift 2 ;;
    --project)        PROJECT="$2"; shift 2 ;;
    --priority)       PRIORITY="$2"; shift 2 ;;
    --source-persona) SOURCE_PERSONA="$2"; shift 2 ;;
    --objective)      OBJECTIVE="$2"; shift 2 ;;
    --epic)           EPIC="$2"; shift 2 ;;
    --lane)           if [[ $# -lt 2 ]]; then echo "E3: --lane needs a value (allowed: quick chain)" >&2; exit 3; fi
                      LANE="$2"; LANE_SET=1; shift 2 ;;
    --depends-on)     if [[ $# -lt 2 || -z "${2-}" ]]; then echo "E3: --depends-on needs a task title" >&2; exit 3; fi
                      DEPS+=("$2"); shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "Unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=lib_epic.sh
source "$SCRIPT_DIR/lib_epic.sh"

emit_err() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" create_task error $((end - START_TS_MS)) "$1" "${SOURCE_PERSONA:-unknown}" 2>/dev/null || true
}

if [[ -z "$TITLE" || -z "$PROJECT" || -z "$PRIORITY" || -z "$SOURCE_PERSONA" ]]; then
  echo "E3: missing required arg" >&2; usage >&2; emit_err E3; exit 3
fi

if [[ -z "$EPIC" ]]; then
  echo "E3: missing required arg --epic (an open epic task title of this project, or none)" >&2; usage >&2; emit_err E3; exit 3
fi

validate_priority() {
  local p="$1"
  for allowed in $ALLOWED_PRIORITIES; do
    [[ "$p" == "$allowed" ]] && return 0
  done
  return 1
}

if ! validate_priority "$PRIORITY"; then
  echo "E3: invalid --priority '$PRIORITY' (allowed: $ALLOWED_PRIORITIES)" >&2; emit_err E3; exit 3
fi

if [[ "$LANE_SET" -eq 1 && "$LANE" != "quick" && "$LANE" != "chain" ]]; then
  echo "E3: invalid --lane '$LANE' (allowed: quick chain)" >&2; emit_err E3; exit 3
fi

# ============================================================================
# ENFORCEMENT BLOCK (persona-origin guard, Composition Rule 5)
# ============================================================================

if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
  echo "E4: source_persona must be 'Executioner'; got '$SOURCE_PERSONA'" >&2
  emit_err E4
  exit 4
fi

if ! "$SCRIPT_DIR/persona_check.sh" "Executioner"; then
  echo "E4: create_task requires Executioner persona; persona_check failed (see above)" >&2
  emit_err E4
  exit 4
fi

# ============================================================================

# Pre-condition: project passport must exist (E1 — do NOT auto-create).
PASSPORT="$VAULT_DIR/01_Projects/$PROJECT.md"
if [[ ! -f "$PASSPORT" ]]; then
  echo "E1: project passport not found at 01_Projects/$PROJECT.md — create the project first" >&2
  emit_err E1
  exit 1
fi

# Pre-condition: --epic is none or an open type: epic task in the same project folder.
EPIC_NORM="$(epic_norm "$EPIC")"
epic_rc=0
epic_check "$VAULT_DIR/02_Tasks/$PROJECT" "$EPIC_NORM" || epic_rc=$?
if [[ "$epic_rc" -ne 0 ]]; then
  echo "E3: invalid --epic '$EPIC': not none and not an open epic task (type: epic) in 02_Tasks/$PROJECT/" >&2
  emit_err E3
  exit 3
fi
if [[ "$EPIC_NORM" == "none" ]]; then EPIC_LINE="epic: none"; else EPIC_LINE="epic: [[$EPIC_NORM]]"; fi

# Pre-condition: each --depends-on is a plain task title. Existence is not checked: a
# dependency may be created later; fetch keeps this task skipped until it exists and is done.
DEPS_LINE=""
if [[ ${#DEPS[@]} -gt 0 ]]; then
  for raw in "${DEPS[@]}"; do
    dep="$(epic_norm "$raw")"
    reason=""
    if [[ -z "$dep" ]]; then reason="empty task title"
    elif [[ "$dep" == "none" ]]; then reason="omit --depends-on for no dependencies"
    elif [[ "$dep" == */* || "$dep" == *'"'* || "$dep" == *\\* || "$dep" == *'['* || "$dep" == *']'* ]]; then
      reason="title must not contain / \" \\ [ or ]"
    elif [[ "$dep" == "$TITLE" ]]; then reason="a task cannot depend on itself"
    fi
    if [[ -n "$reason" ]]; then
      echo "E3: invalid --depends-on '$raw': $reason" >&2
      emit_err E3
      exit 3
    fi
    if [[ -z "$DEPS_LINE" ]]; then DEPS_LINE="\"[[$dep]]\""; else DEPS_LINE="$DEPS_LINE, \"[[$dep]]\""; fi
  done
  DEPS_LINE="depends_on: [$DEPS_LINE]"
fi

# Pre-condition: title must be globally unique across live AND archived tasks.
# Wiki-links resolve by basename, so a collision anywhere is a hard refusal.
COLLISION="$(find "$VAULT_DIR/02_Tasks" "$VAULT_DIR/99_Archive/Tasks" -name "$TITLE.md" 2>/dev/null | head -1 || true)"
if [[ -n "$COLLISION" ]]; then
  echo "E3: task title '$TITLE' collides with existing file: $COLLISION" >&2
  emit_err E3
  exit 3
fi

TEMPLATE="$VAULT_DIR/00_Templates/Task_Template.md"
if [[ ! -f "$TEMPLATE" ]]; then
  echo "E1: task template not found at 00_Templates/Task_Template.md" >&2
  emit_err E1
  exit 1
fi

TASK_DIR="$VAULT_DIR/02_Tasks/$PROJECT"
mkdir -p "$TASK_DIR"
DEST="$TASK_DIR/$TITLE.md"

TODAY="$(date +%F)"

# Atomic write: render into a temp file in the destination dir, then rename.
# Substitute only YAML frontmatter fields + the title header. The four
# agent-populated section bodies are copied verbatim (blockquote+anchor =
# present-and-empty per grep_section.sh semantics).
TMP_FILE="$(mktemp "$TASK_DIR/.create_task.XXXXXX")"
trap 'rm -f "$TMP_FILE" "$TMP_FILE.epic" "$TMP_FILE.deps" "$TMP_FILE.lane"' EXIT

sed \
  -e "s|^project: \[\[Project_Name\]\]|project: [[$PROJECT]]|" \
  -e "s|^priority: medium|priority: $PRIORITY|" \
  -e "s|^created: {{date}}|created: $TODAY|" \
  -e "s|^type: task.*|type: task|" \
  -e "s|{{title}}|$TITLE|g" \
  "$TEMPLATE" > "$TMP_FILE"

if ! grep -qxF 'epic: {{epic}}' "$TMP_FILE"; then
  echo "E1: task template has no 'epic: {{epic}}' line" >&2
  emit_err E1
  exit 1
fi
awk -v line="$EPIC_LINE" '
  $0 == "epic: {{epic}}" { print line; next }
  { print }
' "$TMP_FILE" > "$TMP_FILE.epic" && mv "$TMP_FILE.epic" "$TMP_FILE"

# depends_on: replace the template line with the given list, or drop it when no
# --depends-on was given so tasks without dependencies stay byte-identical to before.
if [[ -n "$DEPS_LINE" ]] && ! awk '/^---$/ { c++; if (c == 2) exit } c == 1 && /^depends_on:/ { f = 1 } END { exit f ? 0 : 1 }' "$TMP_FILE"; then
  echo "E1: task template has no 'depends_on:' line" >&2
  emit_err E1
  exit 1
fi
awk -v line="$DEPS_LINE" '
  /^---$/ { c++ }
  c == 1 && /^depends_on:/ { if (line != "") print line; next }
  { print }
' "$TMP_FILE" > "$TMP_FILE.deps" && mv "$TMP_FILE.deps" "$TMP_FILE"

# lane: replace the template's `# lane:` comment line with `lane: <v>`, or insert it after the
# frontmatter `priority:` line when the template has no such line. Skipped without --lane so the
# output stays byte-identical to the template copy.
if [[ "$LANE_SET" -eq 1 ]]; then
  if awk '/^---$/ { c++; if (c == 2) exit } c == 1 && /^# lane:/ { f = 1 } END { exit f ? 0 : 1 }' "$TMP_FILE"; then
    awk -v lane="$LANE" '
      /^---$/ { c++ }
      c == 1 && /^# lane:/ && !done { print "lane: " lane; done=1; next }
      { print }
    ' "$TMP_FILE" > "$TMP_FILE.lane"
  else
    awk -v lane="$LANE" '
      /^---$/ { c++ }
      { print }
      c == 1 && /^priority:/ && !done { print "lane: " lane; done=1 }
    ' "$TMP_FILE" > "$TMP_FILE.lane"
  fi
  mv "$TMP_FILE.lane" "$TMP_FILE"
fi

# Optional: replace the Declarative Objective placeholder with a real objective.
# awk -v carries arbitrary text safely (no sed metachar hazards). Back-compatible:
# when --objective is omitted the template placeholder is left intact.
if [[ -n "$OBJECTIVE" ]]; then
  awk -v obj="$OBJECTIVE" '
    $0 == "- [ ] (What we want to achieve)" { print "- [ ] " obj; next }
    { print }
  ' "$TMP_FILE" > "$TMP_FILE.obj" && mv "$TMP_FILE.obj" "$TMP_FILE"
fi

if ! mv "$TMP_FILE" "$DEST"; then
  echo "E1: failed to install task file at $DEST" >&2
  emit_err E1
  exit 1
fi
trap - EXIT

END_TS_MS=$(($(date +%s) * 1000))
"$SCRIPT_DIR/emit_telemetry.sh" create_task success $((END_TS_MS - START_TS_MS)) null "$SOURCE_PERSONA" 2>/dev/null || true

echo "02_Tasks/$PROJECT/$TITLE.md"
exit 0
