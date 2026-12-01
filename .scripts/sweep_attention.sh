#!/usr/bin/env bash
# sweep_attention.sh
#
# Per-run housekeeping atom for the Needs_Attention.md queue (Orchestrator_PRD_v2
# v2.1 section 13). Resolves, through one resolve_attention.sh call per entry:
#   archived_done          any open entry whose task has no live copy and at least one
#                          archived copy (99_Archive/Tasks) with frontmatter status: done
#   orphan_not_in_progress an open orphaned_lock entry whose task is no longer
#                          in_progress (live copies: none in_progress; or archived only)
# A live copy wins over an archived one, and only frontmatter status counts (body text
# is ignored). Entries matching neither rule are left alone.
#
# The sweep never writes the queue itself: every write is resolve_attention.sh's temp
# file in the queue dir plus a rename. Before each call the selection is re-checked on
# the current queue file, emulating resolve_attention.sh's substring match; if the line
# it would flip is not the anchored line for the triple (a reason text that claims
# another entry's triple), the entry is skipped as ambiguous_match and stays open.
# Names resolve_attention.sh cannot round-trip (a backslash anywhere in the triple, or a
# task name starting with [[, which its --task normalisation strips) are skipped as
# unsupported_name.
# Idempotent: resolved entries are checked, so a second run finds nothing to do.
#
# Stdout: one line per resolved entry
#   swept<TAB><task><TAB><state><TAB><run_id><TAB><archived_done|orphan_not_in_progress>
# then always a final line  sweep: resolved=<N> skipped=<K> failed=<F>
# Stderr: skip<TAB><task><TAB><state><TAB><run_id><TAB><why>   (why: ambiguous_match |
#         already_resolved | task_not_found | unsupported_name), and
#         failed<TAB><task><TAB><state><TAB><run_id><TAB>rc=<n>
#
# Contract: Tool_Registry.md registration deferred to Graduate_Autonomy_v2_1_Kernel (also
#           the Composition Rule 1 carve-out for sweep_attention -> resolve_attention).
# Persona Gate: Executioner (source-persona arg + persona_check.sh).
# Telemetry: MANDATORY per Composition Rule 3 (each resolve call also emits its own row).
#
# Exit codes:
#   0  success (including nothing to sweep, skips, and a missing queue file)
#   1  at least one resolve_attention.sh call failed (E1)
#   3  missing/unknown arg (E3)
#   4  source_persona != Executioner OR live persona != Executioner (E4)

set -uo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --source-persona <name> [--queue-file <path>]

Required:
  --source-persona <name>   Caller-claimed persona (must be Executioner)

Optional:
  --queue-file <path>       Override queue file (default: <vault>/Needs_Attention.md). For tests.

Exit codes:
  0  success (incl. nothing to sweep)
  1  a resolve_attention.sh call failed (E1)
  3  missing/unknown arg (E3)
  4  persona mismatch or wrong persona (E4)
EOF
}

SOURCE_PERSONA=""
QUEUE_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source-persona) SOURCE_PERSONA="$2"; shift 2 ;;
    --queue-file)     QUEUE_FILE="$2"; shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "E3: unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"

emit_err() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" sweep_attention error $((end - START_TS_MS)) "$1" "${SOURCE_PERSONA:-unknown}" 2>/dev/null || true
}
emit_ok() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" sweep_attention success $((end - START_TS_MS)) null "$SOURCE_PERSONA" 2>/dev/null || true
}

if [[ -z "$SOURCE_PERSONA" ]]; then
  echo "E3: missing required arg" >&2; usage >&2; emit_err E3; exit 3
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
  echo "E4: sweep_attention requires Executioner persona; persona_check failed (see above)" >&2
  emit_err E4
  exit 4
fi

# ============================================================================

QUEUE="${QUEUE_FILE:-$VAULT_DIR/Needs_Attention.md}"

if [[ ! -f "$QUEUE" ]]; then
  echo "sweep: resolved=0 skipped=0 failed=0"
  emit_ok
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

NOTE_A="sweep: task archived as done"
NOTE_B="sweep: orphaned_lock task no longer in_progress"

yaml() { # file key
  awk -v k="$2" '/^---$/{c++; if(c==2)exit; next}
                 c==1 && $0 ~ "^" k ":"{sub("^" k ":[[:space:]]*",""); sub(/[[:space:]]*$/,""); print; exit}' "$1"
}

# <basename without .md><TAB><path>, one row per task file.
index_md() { # dir
  [[ -d "$1" ]] || return 0
  find "$1" -type f -name '*.md' 2>/dev/null \
    | awk -F/ '{b=$NF; sub(/\.md$/,"",b); print b "\t" $0}'
}

paths_of() { # index-file task
  TASK="$2" awk -F'\t' '$1==ENVIRON["TASK"]{print substr($0, length($1)+2)}' "$1"
}

index_md "$VAULT_DIR/02_Tasks" > "$WORK/live"
index_md "$VAULT_DIR/99_Archive/Tasks" > "$WORK/arch"

# classify <task> <state>: prints archived_done | orphan_not_in_progress | none | not_found
classify() {
  local task="$1" state="$2" live arch p st live_n=0 arch_n=0 arch_done=0 live_ip=0
  live="$(paths_of "$WORK/live" "$task")"
  arch="$(paths_of "$WORK/arch" "$task")"
  if [[ -n "$live" ]]; then
    live_n=1
    while IFS= read -r p; do
      st="$(yaml "$p" status)"
      [[ "$st" == "in_progress" ]] && live_ip=1
    done <<EOF
$live
EOF
  fi
  if [[ -n "$arch" ]]; then
    arch_n=1
    while IFS= read -r p; do
      st="$(yaml "$p" status)"
      [[ "$st" == "done" ]] && arch_done=1
    done <<EOF
$arch
EOF
  fi
  if [[ $live_n -eq 0 && $arch_done -eq 1 ]]; then echo archived_done; return; fi
  if [[ "$state" == "orphaned_lock" ]]; then
    if [[ $live_n -eq 1 ]]; then
      if [[ $live_ip -eq 0 ]]; then echo orphan_not_in_progress; else echo none; fi
      return
    fi
    if [[ $arch_n -eq 1 ]]; then echo orphan_not_in_progress; return; fi
    echo not_found; return
  fi
  echo none
}

# first_match <task> <state> <run_id>: the first line resolve_attention.sh would flip
# (literal substring match inside its rewrite region), read from the current queue.
first_match() {
  T="[[$1]]" S="state: $2 " R="run_id: $3 " awk '
    /^## Open/ { in_open=1 }
    in_open && /^## / && !/^## Open/ { in_open=0 }
    in_open && /^- \[ \]/ && index($0, ENVIRON["T"]) && index($0, ENVIRON["S"]) && index($0, ENVIRON["R"]) { print; exit }
  ' "$QUEUE"
}

RESOLVED=0; SKIPPED=0; FAILED=0
TAB=$'\t'

skip() { # task state run why
  printf 'skip\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >&2
  SKIPPED=$((SKIPPED + 1))
}

# sweep_one <task> <state> <run_id> <rule>: guard on the current queue, then resolve.
sweep_one() {
  local task="$1" state="$2" run="$3" rule="$4" note mline prefix mrest mrun rc
  local -a args
  case "$task$state$run" in *\\*) skip "$task" "$state" "$run" unsupported_name; return ;; esac
  # resolve_attention.sh strips one leading [[ from --task, so such a name would flip another line
  case "$task" in "[["*) skip "$task" "$state" "$run" unsupported_name; return ;; esac

  mline="$(first_match "$task" "$state" "$run")"
  if [[ -z "$mline" ]]; then skip "$task" "$state" "$run" already_resolved; return; fi
  prefix="- [ ] [[$task]] | state: $state "
  mrun=""
  case "$mline" in
    "$prefix"*)
      mrest="${mline#"$prefix"}"
      case "$mrest" in *"| run_id: "*) mrest="${mrest#*"| run_id: "}"; mrun="${mrest%% *}" ;; esac ;;
  esac
  if [[ "$mrun" != "$run" ]]; then skip "$task" "$state" "$run" ambiguous_match; return; fi

  if [[ "$rule" == archived_done ]]; then note="$NOTE_A"; else note="$NOTE_B"; fi
  args=(--task "$task" --state "$state" --run-id "$run" --resolution duplicate --note "$note" --source-persona Executioner)
  if [[ -n "$QUEUE_FILE" ]]; then args+=(--queue-file "$QUEUE_FILE"); fi
  rc=0
  "$SCRIPT_DIR/resolve_attention.sh" "${args[@]}" >/dev/null </dev/null || rc=$?
  if [[ $rc -eq 0 ]]; then
    printf 'swept\t%s\t%s\t%s\t%s\n' "$task" "$state" "$run" "$rule"
    RESOLVED=$((RESOLVED + 1))
  else
    printf 'failed\t%s\t%s\t%s\trc=%s\n' "$task" "$state" "$run" "$rc" >&2
    FAILED=$((FAILED + 1))
  fi
}

# Snapshot: the first ## Open block only (the region resolve_attention.sh rewrites).
awk '/^## Open/ && !f {f=1; next} f && /^## / {exit} f' "$QUEUE" > "$WORK/snap"

while IFS= read -r line; do
  case "$line" in "- [ ] [["*) ;; *) continue ;; esac
  rest="${line:8}"
  case "$rest" in *"]]"*) ;; *) continue ;; esac
  task="${rest%%"]]"*}"
  after="${rest#*"]]"}"
  case "$after" in " | state: "*) ;; *) continue ;; esac
  after="${after# | state: }"
  state="${after%% *}"
  run=""
  case "$after" in *"| run_id: "*) run="${after#*"| run_id: "}"; run="${run%% *}" ;; esac
  [[ -n "$task" && -n "$state" && -n "$run" ]] || continue

  cls="$(classify "$task" "$state")"
  case "$cls" in
    archived_done|orphan_not_in_progress) sweep_one "$task" "$state" "$run" "$cls" ;;
    not_found) skip "$task" "$state" "$run" task_not_found ;;
  esac
done < "$WORK/snap"

echo "sweep: resolved=$RESOLVED skipped=$SKIPPED failed=$FAILED"
if [[ $FAILED -gt 0 ]]; then
  emit_err E1
  exit 1
fi
emit_ok
exit 0
