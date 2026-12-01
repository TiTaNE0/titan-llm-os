#!/usr/bin/env bash
# dispatch_baseline.sh
#
# Records, per run and task, the state of the task's code repo at dispatch: the HEAD sha and
# every path that was already dirty, staged or untracked, and every path that was ignored
# (collapsed: an ignored directory is one entry ending in '/'). task_rollback.sh reads this file
# to tell the task's own changes apart from work that existed before dispatch, including files
# that were ignored then and only show up as untracked if the task changes the ignore rules.
# Write-once: a second call for the same run and task keeps the first record untouched.
# Run from inside the task's code repo.
#
# Contract: Tool_Registry.md entry is owned by Graduate_Autonomy_v2_1_Kernel.
# Idempotent: Yes (existing baseline kept, reported with a NOTE line).
# Persona Gate: any (operational record, like run_digest.sh).
# Telemetry: none (logging primitive, like run_digest.sh).
#
# Exit codes:
#   0  baseline recorded, or existing baseline kept
#   1  CWD is not a git work tree (E1)
#   2  git status failure or write failure (E2)
#   3  missing/invalid args, unborn HEAD, safe id '.'/'..', or a dirty path containing a newline or carriage return (E3)
#
# Stdout on exit 0: BASELINE=<abs path>, BASELINE_HEAD=<sha>, BASELINE_DIRTY=<n>,
#   plus "NOTE: existing baseline kept" when the file already existed.

set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --run-id <id> --task <name|[[name]]> [--baseline-dir <path>]

Required:
  --run-id <id>              Orchestrator run id
  --task <name|[[name]]>     Task name (a [[ ]] wrapper is stripped)

Optional:
  --baseline-dir <path>      Default: <vault>/04_Logs/Orchestrator/Baselines

Exit codes:
  0  recorded or existing baseline kept
  1  not inside a git work tree (E1)
  2  git status or write failure (E2)
  3  invalid args, unborn HEAD, or a dirty path containing a newline or carriage return (E3)
EOF
}

die() { echo "$2: $3" >&2; exit "$1"; }

RUN_ID=""
TASK=""
BASELINE_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-id)       [[ $# -ge 2 ]] || die 3 E3 "--run-id needs a value"; RUN_ID="$2"; shift 2 ;;
    --task)         [[ $# -ge 2 ]] || die 3 E3 "--task needs a value"; TASK="$2"; shift 2 ;;
    --baseline-dir) [[ $# -ge 2 ]] || die 3 E3 "--baseline-dir needs a value"; BASELINE_DIR="$2"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              echo "Unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

if [[ -z "$RUN_ID" || -z "$TASK" ]]; then
  echo "E3: missing required arg" >&2; usage >&2; exit 3
fi

TASK="${TASK#\[\[}"
TASK="${TASK%\]\]}"
[[ -n "$TASK" ]] || die 3 E3 "empty task name"

SAFE_RUN="${RUN_ID//[^A-Za-z0-9._-]/_}"
SAFE_TASK="${TASK//[^A-Za-z0-9._-]/_}"
for id in "$SAFE_RUN" "$SAFE_TASK"; do
  case "$id" in .|..) die 3 E3 "unsafe id '$id'" ;; esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
[[ -n "$BASELINE_DIR" ]] || BASELINE_DIR="$VAULT_DIR/04_Logs/Orchestrator/Baselines"
case "$BASELINE_DIR" in /*) ;; *) BASELINE_DIR="$PWD/$BASELINE_DIR" ;; esac

export GIT_LITERAL_PATHSPECS=1

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die 1 E1 "not inside a git work tree"
TOP="$(cd "$TOP" && pwd -P)"

git -C "$TOP" rev-parse --verify -q HEAD >/dev/null 2>&1 || die 3 E3 "HEAD is unborn (no commits yet)"
HEAD_SHA="$(git -C "$TOP" rev-parse --verify -q HEAD)"

DIR="$BASELINE_DIR/$SAFE_RUN"
FINAL="$DIR/$SAFE_TASK.baseline"

print_existing() {
  local head dirty
  head="$(sed -n 's/^head: //p' "$FINAL" | head -1)"
  dirty="$(sed -n 's/^dirty_count: //p' "$FINAL" | head -1)"
  echo "BASELINE=$FINAL"
  echo "BASELINE_HEAD=$head"
  echo "BASELINE_DIRTY=$dirty"
  echo "NOTE: existing baseline kept"
}

if [[ -f "$FINAL" ]]; then
  print_existing
  exit 0
fi

cd "$TOP"

WORK="$(mktemp -d)"
TMP_BASE=""
cleanup() { rm -rf "$WORK"; [[ -z "$TMP_BASE" ]] || rm -f "$TMP_BASE"; }
trap cleanup EXIT

git --no-optional-locks status --porcelain=v1 -z --untracked-files=all > "$WORK/status.z" \
  || die 2 E2 "git status failed"

: > "$WORK/paths"
next_is_origin=0
while IFS= read -r -d '' ent; do
  if [[ "$next_is_origin" -eq 1 ]]; then
    p="$ent"; next_is_origin=0
  else
    p="${ent:3}"
    case "${ent:0:2}" in *R*|*C*) next_is_origin=1 ;; esac
  fi
  case "$p" in *$'\n'*|*$'\r'*) die 3 E3 "dirty path contains a newline or carriage return; refusing" ;; esac
  printf '%s\n' "$p" >> "$WORK/paths"
done < "$WORK/status.z"

LC_ALL=C sort -u "$WORK/paths" > "$WORK/dirty"
DIRTY_COUNT="$(wc -l < "$WORK/dirty" | tr -d ' ')"

# Ignored paths with a newline or carriage return cannot be stored line-based. Skipping them is
# safe: if the task un-ignores one, task_rollback.sh sees it in git status and refuses.
git --no-optional-locks ls-files -o -i --exclude-standard --directory -z > "$WORK/ignored.z" \
  || die 2 E2 "git ls-files failed"
: > "$WORK/ignored.raw"
while IFS= read -r -d '' p; do
  case "$p" in *$'\n'*|*$'\r'*) continue ;; esac
  printf '%s\n' "$p" >> "$WORK/ignored.raw"
done < "$WORK/ignored.z"
# For an untracked directory that holds only ignored files, --directory prints "dir/" next to the
# ignored files inside it although the directory itself is not ignored. Keep a "dir/" entry only when
# git confirms the directory is ignored, else task_rollback.sh would skip task-created files under it.
# The "./" prefix keeps check-ignore (run without literal pathspecs) from reading a name that starts
# with ":" as pathspec magic.
grep '/$' "$WORK/ignored.raw" | sed 's#^#./#' | tr '\n' '\0' > "$WORK/ignored.dirs.z" || true
: > "$WORK/ignored.dirs.ok"
if [[ -s "$WORK/ignored.dirs.z" ]]; then
  rc=0
  env -u GIT_LITERAL_PATHSPECS git --no-optional-locks check-ignore -z --stdin < "$WORK/ignored.dirs.z" > "$WORK/ignored.dirs.ok.z" || rc=$?
  [[ "$rc" -le 1 ]] || die 2 E2 "git check-ignore failed"
  tr '\0' '\n' < "$WORK/ignored.dirs.ok.z" | sed 's#^\./##' > "$WORK/ignored.dirs.ok"
fi
# check-ignore also confirms "dir/" for a rule like "dir/*" that a later "!dir/*.txt" partly undoes, though
# git does not exclude the directory itself. A really ignored directory is printed alone, so drop a "dir/"
# entry whenever the same output lists entries under it; those are recorded individually.
awk 'NR == FNR { raw[NR] = $0; n = NR; next } { keep = 1; for (i = 1; i <= n; i++) if (raw[i] != $0 && index(raw[i], $0) == 1) { keep = 0; break } if (keep) print }' "$WORK/ignored.raw" "$WORK/ignored.dirs.ok" > "$WORK/ignored.dirs.keep" # baseline-ignored: drop-listed-dirs
{ grep -v '/$' "$WORK/ignored.raw" || true; cat "$WORK/ignored.dirs.keep"; } | LC_ALL=C sort -u > "$WORK/ignored" # baseline-ignored: confirm-dirs
IGNORED_COUNT="$(wc -l < "$WORK/ignored" | tr -d ' ')"

mkdir -p "$DIR" 2>/dev/null || die 2 E2 "cannot create baseline dir $DIR"
TMP_BASE="$(mktemp "$DIR/.$SAFE_TASK.XXXXXX" 2>/dev/null)" || die 2 E2 "cannot create baseline temp in $DIR"

{
  echo "# dispatch_baseline v1"
  echo "run_id: $RUN_ID"
  echo "task: $TASK"
  echo "repo: $TOP"
  echo "head: $HEAD_SHA"
  echo "created_at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "dirty_count: $DIRTY_COUNT"
  echo "ignored_count: $IGNORED_COUNT"
  sed 's/^/dirty: /' "$WORK/dirty"
  sed 's/^/ignored: /' "$WORK/ignored"
} > "$TMP_BASE" 2>/dev/null || die 2 E2 "cannot write baseline $FINAL"

# ln refuses to replace an existing target, so a concurrent first writer wins and is kept.
if ln "$TMP_BASE" "$FINAL" 2>/dev/null; then
  echo "BASELINE=$FINAL"
  echo "BASELINE_HEAD=$HEAD_SHA"
  echo "BASELINE_DIRTY=$DIRTY_COUNT"
  exit 0
fi

if [[ -f "$FINAL" ]]; then
  print_existing
  exit 0
fi
die 2 E2 "cannot publish baseline $FINAL"
