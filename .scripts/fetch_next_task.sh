#!/usr/bin/env bash
# fetch_next_task.sh
#
# Orchestrator Fetch primitive (PRD §4.1). Returns the next ELIGIBLE task from a
# project's board Todo column, in priority order. The board IS the backlog — no
# separate queue file. Read-only.
#
# Eligible = appears in the `## Todo` column AND its task .md has YAML
#   status: todo  (not blocked/in_progress/done)  AND
#   type:  != epic  (epics are umbrellas, not executable units)  AND
#   every task named in its optional `depends_on` frontmatter has status done
# Ordering: priority high > medium > low; ties broken by board order (top first).
#
# Dependencies are read from the task's `depends_on` list (single-line or multi-line YAML
# list, or a lone wiki-link) and are met only when every named task, live in 02_Tasks/ or
# archived in 99_Archive/Tasks/, has status done. A deferred, blocked, in-progress, missing
# or unparseable dependency keeps the task skipped (fail closed, silent). Direct status
# reads only: no recursion, so self-dependencies and cycles stay skipped and never loop.
#
# Contract: Tool_Registry.md § fetch_next_task (registration deferred to Phase C /graduate).
# Idempotent: ✅ (read-only).
# Persona Gate: any (read-only; the dispatching tick already runs as Orchestrator).
# Telemetry: none (read-only per Composition Rule 4).
#
# Output: the chosen task basename (no extension) on stdout, exit 0.
# Exit codes:
#   0  a task was selected (printed)
#   1  no eligible task (STOP signal for the loop)
#   2  invalid args / board missing (E-class)

set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --project <name> [--board <path>] [--tasks-dir <path>]

Required:
  --project <name>     Project key (resolves board + tasks dir under the vault)

Optional (test overrides; bypass vault resolution):
  --board <path>       Board .md (default: <vault>/<project>_Board.md)
  --tasks-dir <path>   Task dir (default: <vault>/02_Tasks/<project>)

Exit codes:
  0  task selected (basename on stdout)
  1  no eligible task
  2  invalid args / board missing
EOF
}

PROJECT=""
BOARD=""
TASKS_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project)    PROJECT="$2"; shift 2 ;;
    --board)      BOARD="$2"; shift 2 ;;
    --tasks-dir)  TASKS_DIR="$2"; shift 2 ;;
    -h|--help)    usage; exit 0 ;;
    *)            echo "E2: unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$PROJECT" ]]; then
  echo "E2: --project is required" >&2; usage >&2; exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
BOARD="${BOARD:-$VAULT_DIR/${PROJECT}_Board.md}"
TASKS_DIR="${TASKS_DIR:-$VAULT_DIR/02_Tasks/$PROJECT}"

if [[ ! -f "$BOARD" ]]; then
  echo "E2: board not found: $BOARD" >&2; exit 2
fi

# Read one YAML field from a task file's frontmatter (first --- .. --- block).
yaml_field() {
  local file="$1" key="$2"
  awk -v k="$key" '
    /^---$/ { c++; if (c == 2) exit; next }
    c == 1 && $0 ~ "^" k ":" {
      sub("^" k ":[[:space:]]*", ""); sub(/[[:space:]]*$/, ""); print; exit
    }
  ' "$file"
}

# Print one normalised dependency name per line from the task's `depends_on` field
# (first frontmatter block only). Nothing printed = no dependencies. An unterminated flow
# list prints a sentinel containing '/', which can never resolve (fail closed).
depends_list() {
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function emit(x) { if (x != "") print x }
    function norm(it,   q, p, r) {
      it = trim(it)
      if (it == "") return ""
      q = substr(it, 1, 1)
      if (q == "\"" || q == "\047") {
        r = substr(it, 2)
        p = index(r, q)
        if (p > 0) r = substr(r, 1, p - 1)
        it = r
      } else if (substr(it, 1, 2) == "[[") {
        p = index(it, "]]")
        if (p > 0) it = substr(it, 1, p + 1)
      } else {
        sub(/[ \t]+#.*$/, "", it)
      }
      it = trim(it)
      if (substr(it, 1, 2) == "[[" && length(it) >= 4 && substr(it, length(it) - 1) == "]]")
        it = substr(it, 3, length(it) - 4)
      p = index(it, "|")
      if (p > 0) it = substr(it, 1, p - 1)
      return trim(it)
    }
    function flow(v,   i, n, ch, depth, q, cur) {
      n = length(v); depth = 0; q = ""; cur = ""
      for (i = 1; i <= n; i++) {
        ch = substr(v, i, 1)
        if (q != "") { cur = cur ch; if (ch == q) q = ""; continue }
        if (ch == "\"" || ch == "\047") { q = ch; cur = cur ch; continue }
        if (ch == "[") { depth++; if (depth > 1) cur = cur ch; continue }
        if (ch == "]") {
          depth--
          if (depth == 0) { emit(norm(cur)); return }
          cur = cur ch; continue
        }
        if (ch == "," && depth == 1) { emit(norm(cur)); cur = ""; continue }
        cur = cur ch
      }
      print "/unterminated"
    }
    function value(v,   p) {
      if (v == "none") return
      if (substr(v, 1, 2) == "[[") {
        p = index(v, "]]")
        if (p > 0 && substr(v, p + 2) ~ /^[ \t]*(#.*)?$/) { emit(norm(substr(v, 1, p + 1))); return }
      }
      if (substr(v, 1, 1) == "[") { flow(v); return }
      emit(norm(v))
    }
    { sub(/\r$/, "") }
    /^---$/ { c++; if (c >= 2) exit; next }
    c != 1 { next }
    mode == "block" {
      if ($0 ~ /^[ \t]*-([ \t]|$)/) {
        l = $0; sub(/^[ \t]*-[ \t]*/, "", l); emit(norm(l)); next
      }
      if ($0 ~ /^[ \t]*$/ || $0 ~ /^[ \t]*#/) next
      if ($0 ~ /^[ \t]/) { value(trim($0)); exit }
      exit
    }
    /^depends_on:/ {
      v = $0; sub(/^depends_on:[ \t]*/, "", v); v = trim(v)
      if (v == "" || substr(v, 1, 1) == "#") { mode = "block"; next }
      value(v); exit
    }
  ' "$1"
}

# 0 only when at least one task file named <name> exists and every copy has status done.
dep_done() {
  local name="$1" f st found=0
  [[ -n "$name" && "$name" != */* ]] || return 1
  for f in "$TASKS_DIR/$name.md" \
           "$VAULT_DIR"/02_Tasks/*/"$name.md" \
           "$VAULT_DIR"/99_Archive/Tasks/*/"$name.md" \
           "$VAULT_DIR"/99_Archive/Tasks/*/*/"$name.md"; do
    [[ -f "$f" ]] || continue
    found=1
    st="$(yaml_field "$f" status 2>/dev/null)" || st=""
    [[ "$st" == "done" ]] || return 1
  done
  [[ "$found" -eq 1 ]]
}

deps_met() {
  local dep
  while IFS= read -r dep; do
    dep_done "$dep" || return 1
  done < <(depends_list "$1")
  return 0
}

priority_rank() {
  case "$1" in
    critical) echo 0 ;;
    high)     echo 1 ;;
    medium)   echo 2 ;;
    low)      echo 3 ;;
    *)        echo 4 ;;
  esac
}

# Extract task links from the ## Todo column (until the next ## header), in order.
best_name=""
best_rank=99
order=0

while IFS= read -r name; do
  [[ -z "$name" ]] && continue
  order=$((order + 1))
  tf="$TASKS_DIR/$name.md"
  [[ -f "$tf" ]] || continue
  status="$(yaml_field "$tf" status)"
  type="$(yaml_field "$tf" type)"
  [[ "$status" == "todo" ]] || continue
  [[ "$type" == "epic" ]] && continue
  deps_met "$tf" || continue
  rank=$(priority_rank "$(yaml_field "$tf" priority)")
  # Strictly-less keeps the first (top-of-board) task on a priority tie.
  if [[ "$rank" -lt "$best_rank" ]]; then
    best_rank=$rank
    best_name="$name"
  fi
done < <(awk '
  /^## Todo[[:space:]]*$/ { inblock=1; next }
  /^## / { inblock=0 }
  inblock {
    while (match($0, /\[\[[^]]+\]\]/)) {
      link = substr($0, RSTART+2, RLENGTH-4)
      sub(/\|.*$/, "", link)   # strip display-text alias if present
      print link
      $0 = substr($0, RSTART + RLENGTH)
    }
  }
' "$BOARD")

if [[ -z "$best_name" ]]; then
  exit 1
fi

echo "$best_name"
exit 0
