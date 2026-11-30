#!/usr/bin/env bash
# backfill_epic_field.sh
#
# One-off migration (Git flow rule 2): propose, and on --confirm apply, the `epic`
# frontmatter field for every task file at 02_Tasks/<project>/<file>.md, plus the
# `type: task -> epic` retype for Epic-named tasks that other tasks reference.
# Default is a read-only dry run (any persona, no telemetry). Writes need
# `--confirm --source-persona Executioner`.
#
# Usage: backfill_epic_field.sh [--confirm --source-persona Executioner]
#
# Output rows: <project>/<file>.md | <action> | <proposal> | <derivation>
# Actions: add, fill, keep, review, skip. Only add, fill and retype are ever written.
#
# Contract: Tool_Registry.md registration deferred to /graduate.
# Exit codes:
#   0  success (dry run, or confirm applied)
#   1  a file write failed (row marked FAILED; the other rows still apply)
#   3  bad or unknown args, or --confirm without --source-persona
#   4  persona is not Executioner (claimed or live)
# bash 3.2 compatible.

set -uo pipefail

CONFIRM=0
SOURCE_PERSONA=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --confirm)        CONFIRM=1; shift ;;
    --source-persona) [[ $# -ge 2 ]] || { echo "E3: --source-persona needs a value" >&2; exit 3; }
                      SOURCE_PERSONA="$2"; shift 2 ;;
    -h|--help)        sed -n '2,20p' "$0"; exit 0 ;;
    *)                echo "E3: unknown arg: $1" >&2; exit 3 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
TASKS="$VAULT_DIR/02_Tasks"
# shellcheck source=lib_epic.sh
source "$SCRIPT_DIR/lib_epic.sh"

START_TS_MS=$(($(date +%s) * 1000))

if [[ "$CONFIRM" -eq 1 ]]; then
  if [[ -z "$SOURCE_PERSONA" ]]; then
    echo "E3: --confirm requires --source-persona Executioner" >&2; exit 3
  fi
  if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
    echo "E4: source_persona must be 'Executioner'; got '$SOURCE_PERSONA'" >&2; exit 4
  fi
  if ! "$SCRIPT_DIR/persona_check.sh" "Executioner"; then
    echo "E4: backfill --confirm requires Executioner persona; persona_check failed" >&2; exit 4
  fi
fi

FILES=()
if [[ -d "$TASKS" ]]; then
  while IFS= read -r -d '' f; do
    FILES+=("$f")
  done < <(find "$TASKS" -mindepth 2 -maxdepth 2 -type f -name '*.md' ! -name '.*' -print0 | LC_ALL=C sort -z)
fi

is_task_file() { # file
  [[ "$(head -n 1 "$1" 2>/dev/null)" == "---" ]] || return 1
  fm_field "$1" project >/dev/null 2>&1 || return 1
  fm_field "$1" status >/dev/null 2>&1 || return 1
}

# Objective references, one "<Part of|Child of>|<X>" line each, alias stripped.
refs_of() { # file
  awk '
    /^## / { insec = (index($0, "Declarative Objective") > 0); next }
    insec {
      orig = $0; lc = tolower($0)
      while (match(lc, /(part|child) of \[\[[^]]*\]\]/)) {
        s = substr(orig, RSTART, RLENGTH)
        kind = (tolower(substr(s, 1, 1)) == "p") ? "Part of" : "Child of"
        sub(/^[^[]*\[\[/, "", s); sub(/\]\]$/, "", s)
        sub(/\|.*$/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
        print kind "|" s
        orig = substr(orig, RSTART + RLENGTH); lc = substr(lc, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

# Pass 1: retype candidates, recorded as "<path>|<referencing task count>" lines.
RETYPED=""
for f in ${FILES[@]+"${FILES[@]}"}; do
  base="$(basename "$f" .md)"
  case "$base" in "Epic - "*|*_Epic) ;; *) continue ;; esac
  is_task_file "$f" || continue
  [[ "$(fm_field "$f" type 2>/dev/null || true)" == "task" ]] || continue
  dir="$(dirname "$f")"; n=0
  for g in ${FILES[@]+"${FILES[@]}"}; do
    [[ "$g" != "$f" && "$(dirname "$g")" == "$dir" ]] || continue
    is_task_file "$g" || continue
    if refs_of "$g" | cut -d'|' -f2- | grep -qxF -- "$base"; then n=$((n + 1)); fi
  done
  [[ "$n" -gt 0 ]] && RETYPED="$RETYPED$f|$n"$'\n'
done

retyped_n() { # path -> count, or empty
  [[ -n "$RETYPED" ]] || return 0
  printf '%s' "$RETYPED" | P="$1" awk -F'|' '$1 == ENVIRON["P"] { print $2; exit }'
}

in_epic_set() { # dir name
  local rc=0
  [[ "$2" == "none" ]] && return 1
  epic_check "$1" "$2" || rc=$?
  [[ "$rc" -eq 0 ]] && return 0
  [[ -n "$(retyped_n "$1/$2.md")" ]]
}

other_project_with() { # dir name -> project folder name holding name.md, if any
  local d
  [[ "$2" == */* ]] && return 0
  for d in "$TASKS"/*/; do
    [[ "${d%/}" == "$1" ]] && continue
    if [[ -f "$d$2.md" ]]; then basename "$d"; return 0; fi
  done
}

# Per-file result globals.
ACTION=""; PROPOSAL=""; DERIV=""; EPICLINE=""; RETYPE=0

classify() { # file
  local f="$1" dir base raw norm n refs line kind x other why first_kind="" first_x="" hit=""
  dir="$(dirname "$f")"; base="$(basename "$f" .md)"
  ACTION=""; PROPOSAL=""; DERIV=""; EPICLINE=""; RETYPE=0
  if ! is_task_file "$f"; then
    ACTION=skip; PROPOSAL="-"; DERIV="not a task file (no project/status frontmatter)"; return
  fi
  n="$(retyped_n "$f")"
  [[ -n "$n" ]] && RETYPE=1
  local suffix=""; [[ "$RETYPE" -eq 1 ]] && suffix="; type: task -> epic"

  local raw_rc=0
  raw="$(epic_raw "$f")" || raw_rc=$?
  if [[ "$raw_rc" -eq 0 ]]; then
    norm="$(epic_norm "$raw")"
    if [[ -n "$norm" ]]; then
      if [[ "$norm" == "none" ]] || in_epic_set "$dir" "$norm"; then
        ACTION=keep; PROPOSAL="epic: $raw (unchanged)$suffix"; DERIV="already set"
      else
        ACTION=review; PROPOSAL="epic: $raw (unchanged)$suffix"
        DERIV="existing value '$norm' is not an open epic of this project; fix by hand"
      fi
      return
    fi
    ACTION=fill
  else
    ACTION=add
  fi

  if [[ -n "$n" ]]; then
    EPICLINE="epic: none"; DERIV="becomes an epic (Epic-named, referenced by $n tasks); epics carry none"
  elif [[ "$(fm_field "$f" type 2>/dev/null || true)" == "epic" ]]; then
    EPICLINE="epic: none"; DERIV="is an epic (type: epic); epics carry none"
  else
    refs="$(refs_of "$f")"
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      kind="${line%%|*}"; x="${line#*|}"
      [[ -n "$first_x" ]] || { first_kind="$kind"; first_x="$x"; }
      if in_epic_set "$dir" "$x"; then hit="$x"; first_kind="$kind"; break; fi
    done <<< "$refs"
    if [[ -n "$hit" ]]; then
      EPICLINE="epic: [[$hit]]"; DERIV="objective: $first_kind [[$hit]]"
    elif [[ -n "$first_x" ]]; then
      other="$(other_project_with "$dir" "$first_x")"
      if [[ -n "$other" ]]; then why="epic of project $other: cross-project not allowed"
      elif [[ "$first_x" != */* && -f "$dir/$first_x.md" ]]; then why="not type: epic"
      else why="not found"; fi
      EPICLINE="epic: none"; DERIV="objective references [[$first_x]], which is not an open epic of this project ($why)"
    else
      EPICLINE="epic: none"; DERIV="no epic reference in the Declarative Objective"
    fi
  fi
  PROPOSAL="$EPICLINE$suffix"
}

apply_file() { # file; uses ACTION EPICLINE RETYPE
  local f="$1" op="none" tmp
  case "$ACTION" in add) op=insert ;; fill) op=fill ;; esac
  tmp="$(mktemp "$(dirname "$f")/.backfill_epic.XXXXXX")" || return 1
  if cp -p "$f" "$tmp" && EPICLINE="$EPICLINE" OP="$op" RETYPE="$RETYPE" awk '
    BEGIN { el = ENVIRON["EPICLINE"]; op = ENVIRON["OP"]; rt = ENVIRON["RETYPE"]; infm = 0; done = 0; typed = 0 }
    NR == 1 && $0 == "---" { infm = 1; print; next }
    infm && /^---[ \t]*$/ { if (op == "insert" && !done) { print el; done = 1 } infm = 0; print; next }
    infm && !typed && /^type:/ {
      typed = 1
      if (rt == "1") print "type: epic"; else print
      if (op == "insert" && !done) { print el; done = 1 }
      next
    }
    infm && op == "fill" && !done && /^epic:/ { print el; done = 1; next }
    { print }
  ' "$f" > "$tmp" && mv "$tmp" "$f"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

C_ADD=0; C_FILL=0; C_KEEP=0; C_REVIEW=0; C_SKIP=0; C_RETYPE=0; CHANGED=0; FAILED=0
for f in ${FILES[@]+"${FILES[@]}"}; do
  rel="${f#"$TASKS"/}"
  classify "$f"
  case "$ACTION" in add) C_ADD=$((C_ADD + 1)) ;; fill) C_FILL=$((C_FILL + 1)) ;; keep) C_KEEP=$((C_KEEP + 1)) ;;
    review) C_REVIEW=$((C_REVIEW + 1)) ;; skip) C_SKIP=$((C_SKIP + 1)) ;; esac
  [[ "$RETYPE" -eq 1 ]] && C_RETYPE=$((C_RETYPE + 1))
  shown="$ACTION"
  if [[ "$CONFIRM" -eq 1 && ( "$ACTION" == add || "$ACTION" == fill || "$RETYPE" -eq 1 ) ]]; then
    if apply_file "$f"; then CHANGED=$((CHANGED + 1)); else shown="FAILED"; FAILED=$((FAILED + 1)); fi
  fi
  printf '%s | %s | %s | %s\n' "$rel" "$shown" "$PROPOSAL" "$DERIV"
done

echo "TOTAL ${#FILES[@]} files: add $C_ADD, fill $C_FILL, keep $C_KEEP, review $C_REVIEW, skip $C_SKIP, retype $C_RETYPE"
if [[ "$CONFIRM" -eq 1 ]]; then
  echo "APPLIED: $CHANGED files changed"
  END_TS_MS=$(($(date +%s) * 1000))
  status=success; [[ "$FAILED" -gt 0 ]] && status=error
  "$SCRIPT_DIR/emit_telemetry.sh" backfill_epic_field "$status" $((END_TS_MS - START_TS_MS)) null Executioner 2>/dev/null || true
  [[ "$FAILED" -gt 0 ]] && exit 1
else
  echo "DRY RUN: no file changed. Apply after review: bash .scripts/backfill_epic_field.sh --confirm --source-persona Executioner"
fi
exit 0
