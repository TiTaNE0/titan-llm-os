#!/usr/bin/env bash
# commit_task.sh
#
# Commit atom for /close_task. Reads the task's `## Spec` -> `### Files touched`
# block, keeps only the entries that resolve inside the CWD's git repo, stages
# exactly those dirty paths, commits them as one commit on the temporary task/<slug>
# branch and then lands that task as ONE squash commit on the task's integration branch
# (Git flow rules 1, 3, 4, 5). Operates on the project's code repo (git toplevel of the
# CWD), never on the vault dir. Never pushes, never fetches, never touches the vault
# bookkeeping.
#
# Integration branch (lib_git_flow.sh gf_resolve; decided only from the task's `epic`
# field and the repo): epic/<epic-slug> when the epic field names an epic; local `staging`
# for `epic: none` in a repo that has a staging branch (local, else origin/staging); the
# task's own task/<slug> for `epic: none` in a repo without staging. A missing or invalid
# epic field is refused. Run ids never choose a branch.
# Base guard: the work must sit on the tip of the integration branch (or on the base
# branch tip when the integration branch does not exist yet); work built anywhere else
# is refused (E3, nothing changed) with a remedy. A commit is never landed on a base
# other than the one it was built on. After the task commit exists the landing is
# ref-only (commit-tree, compare-and-swap update-ref, symbolic-ref of HEAD, branch -D):
# no switch, no checkout, no worktree change. The temporary branch is deleted and HEAD
# is left on the integration branch. A landing failure (E2) is finished by re-running
# the identical command.
# New branches never track a remote. No fetch: staging detection is local refs only.
#
# Contract: Tool_Registry.md § commit_task (registration is Architect-only,
#           done via /graduate — Brain file not edited here).
# Idempotent: Yes. A re-run finds the listed paths clean and is a no-op, or lands a
#             pending task/<slug> left by a failed landing.
# Persona Gate: Executioner (--source-persona, then persona_check.sh).
# Telemetry: MANDATORY (success + error), Composition Rule 3.
#
# Exit codes:
#   0  committed and landed, or nothing to commit (no-op)
#   1  task file missing, or CWD is not a git work tree (E1)
#   2  git switch / add / commit failed before a task commit exists, or a landing step
#      failed (E2; the message names the step and a re-run finishes it)
#   3  precondition refusal or bad args (E3): no Files touched block / no entries,
#      detached or unborn HEAD, merge/cherry-pick/revert/rebase in progress,
#      unclosed code fence in the Spec section,
#      epic field missing or invalid, legacy orch/<run>/<slug> branch for the task,
#      work not on the tip of its integration branch, integration branch checked out in
#      another worktree,
#      default branch not found or ambiguous (main and master, no origin/HEAD),
#      invalid branch name,
#      a branch blocks the new name (ref name conflict),
#      staged paths outside the list, a landing precondition (task branch not on HEAD,
#      built on another base, already landed with the integration branch moved on)
#   4  source_persona != Executioner or live persona != Executioner (E4), or a worker-class --caller-role (E4)
#
# stdout contract (exit 0 only, pinned — callers parse these markers):
#   COMMIT_BRANCH=<integration branch|none>
#   COMMIT_SHA=<landed sha|none>
#   COMMIT_STAGED=<n>
#   COMMIT_TESTS=<n>
#   NOTE: created <integ> from <base> <short> | landed pending <branch> onto <integ>   (0..n)
#   SKIPPED: <path> (<outside-repo|not-found|ignored|directory|clean>)   (0..n)
#   WARN_OUT_OF_LIST: <path>                                             (0..n)
#   IGNORED: <path> (out-of-list, not committed)                         (0..n)
#   WARN: swept into commit: <path>                                      (0..n)
#   TESTS: <n> test file(s) added ... | none found (...) | none added (start instant unavailable: <reason>)   (1)
#   TEST_ADDED: <path>                                                   (0..n)
# --run-id only adds the body line `Orchestrator run: <id>` and switches out-of-list
# reporting: interactive runs print WARN_OUT_OF_LIST for dirty out-of-list paths; --run-id
# runs print IGNORED for out-of-list TRACKED paths instead (others' edits never block).
# WARN: swept into commit names a path outside the list that a hook, a concurrent
# `git add` or an earlier commit on the task branch put into the landed commit (no reset:
# the atom never rewrites history).
# Task acceptance tests: untracked, non-ignored files in the repo's test tree (first path
# component tests|test|__tests__|spec|e2e, or basename *.test.* / *.spec.* / *_test.go)
# whose creation time (birth time, else mtime) is at or after the task file's
# `in_progress_at` frontmatter stamp (written once by set_task_status.sh on the first flip
# to in_progress) join the task commit and count as in-list. Without a usable stamp nothing
# extra is committed and TESTS: says why. Every commit gets one `Acceptance tests:` body line.
set -euo pipefail

# Spec paths are literal file names; never let git expand glob characters.
export GIT_LITERAL_PATHSPECS=1

usage() {
  cat <<EOF
Usage: $(basename "$0") --task-path <path> --source-persona <name> [--run-id <id>] [--caller-role <role>]

Required:
  --task-path <path>        Task .md file whose Spec lists the files touched
  --source-persona <name>   Caller-claimed persona (must be Executioner)

Optional:
  --run-id <id>             Orchestrator mode: adds an \`Orchestrator run:\` body line; out-of-list
                            tracked changes are left dirty and reported (IGNORED). The task lands on
                            its integration branch (epic/<slug>, staging or task/<slug>) either way
  --caller-role <role>      Caller's kit role; a worker-class role is refused (E4)

Run from inside the project's code repo.

Exit codes: 0 ok/no-op; 1 task file or git work tree missing (E1);
            2 git failure (E2); 3 precondition refusal (E3); 4 persona (E4)
EOF
}

TASK_PATH=""
SOURCE_PERSONA=""
RUN_ID=""
RUN_ID_SET=0
CALLER_ROLE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --task-path)      TASK_PATH="$2"; shift 2 ;;
    --source-persona) SOURCE_PERSONA="$2"; shift 2 ;;
    --run-id)         RUN_ID="$2"; RUN_ID_SET=1; shift 2 ;;
    --caller-role)    CALLER_ROLE="$2"; shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "E3: unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/lib_section.sh"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"

TASK_NAME=""
if [[ -n "$TASK_PATH" ]]; then
  TASK_NAME="$(basename "$TASK_PATH")"
  TASK_NAME="${TASK_NAME%.md}"
fi

emit_err() {
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" commit_task error $((end - START_TS_MS)) "$1" \
    "${SOURCE_PERSONA:-unknown}" "${TASK_NAME:-null}" 2>/dev/null || true
}

# die <exit> <E-class> <one-line message>
die() {
  local msg
  msg="$(printf '%s' "$3" | tr '\n' ' ')"
  echo "$2: $msg" >&2
  emit_err "$2"
  exit "$1"
}

# Worker-class callers must not run coordinator-only atoms.
CALLER_ROLE_LC="$(printf '%s' "$CALLER_ROLE" | tr '[:upper:]' '[:lower:]')"
case "$CALLER_ROLE_LC" in
  builder|backend-builder|frontend-builder|researcher|story-writer)
    die 4 E4 "commit_task is coordinator-only; caller role '$CALLER_ROLE' is worker-class. Use the coordinator session." ;;
esac

if [[ -z "$TASK_PATH" || -z "$SOURCE_PERSONA" ]]; then
  usage >&2
  die 3 E3 "missing required arg (--task-path and --source-persona are required)"
fi
if [[ "$RUN_ID_SET" -eq 1 && -z "$RUN_ID" ]]; then
  die 3 E3 "--run-id must not be empty"
fi

# ============================================================================
# ENFORCEMENT BLOCK (persona-origin guard, Composition Rule 5)
# ============================================================================

if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
  die 4 E4 "source_persona must be 'Executioner'; got '$SOURCE_PERSONA'"
fi
if ! "$SCRIPT_DIR/persona_check.sh" "Executioner"; then
  die 4 E4 "commit_task requires Executioner persona; persona_check failed (see above)"
fi

# ============================================================================

case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
[[ -f "$TASK_PATH" ]] || die 1 E1 "task file not found: $TASK_PATH"

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die 1 E1 "not inside a git work tree"
TOP="$(cd "$TOP" && pwd -P)"
cd "$TOP"

git rev-parse --verify -q HEAD >/dev/null 2>&1 || die 3 E3 "HEAD is unborn (no commits yet)"
CUR_BRANCH="$(git symbolic-ref -q --short HEAD 2>/dev/null)" || die 3 E3 "HEAD is detached"

# A merge/cherry-pick/revert/rebase in progress would turn the commit into its
# conclusion (e.g. a two-parent commit), so refuse before any git change.
for ref in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
  if git rev-parse -q --verify "$ref" >/dev/null 2>&1; then
    die 3 E3 "$ref present: another git operation is in progress"
  fi
done
for gp in rebase-merge rebase-apply sequencer; do
  if [[ -e "$(git rev-parse --git-path "$gp")" ]]; then
    die 3 E3 "$gp present: another git operation is in progress"
  fi
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------------------
# 2. Extract the Files touched block from the Spec section.
# The Spec section runs from a `##` header ending in "Spec" (or starting
# "Spec:") to the next other `##` header; the spec body itself opens with
# `## Spec: <Task>`, which must not end the section.
# ---------------------------------------------------------------------------
# Fence state is scanned to the end of the Spec section (not just the block): an unclosed
# fence closed later by an unrelated fence must not hide a real section header. A template
# header ranked after Spec (rank 6) skipped inside a fence is refused with exit 2 unless it ranks at or after a template
# header that ends the Spec.
AWK_RC=0
awk "$SECTION_AWK"'
  { fenced = sec_fence($0) }
  insec && fenced && (ti = sec_tpl_idx($0)) > 6 && (ms == "" || ti < ms) { ms = ti }
  !fenced && /^##[[:space:]]/ {
    if ($0 ~ /Spec[[:space:]]*$/ || $0 ~ /^##[[:space:]]+Spec:/) { insec = 1; next }
    if (insec) {
      e = sec_tpl_idx($0)
      if (ms != "" && (e == 0 || ms < e)) exit 2
      insec = 0; ms = ""
    }
  }
  !insec { next }
  !fenced && !done && /^#+[[:space:]]/ {
    match($0, /^#+/); lvl = RLENGTH
    if (inblk && lvl <= blvl) { inblk = 0; done = 1; next }
    if (!inblk && lvl >= 2 && lvl <= 4 && $0 ~ /^#+[[:space:]]+[Ff]iles [Tt]ouched/) {
      inblk = 1; blvl = lvl; next
    }
  }
  inblk { print }
  END { if (insec && (sec_flen > 0 || ms != "")) exit 2 }
' "$TASK_PATH" > "$WORK/block" || AWK_RC=$?
if [[ "$AWK_RC" -eq 2 ]]; then
  die 3 E3 "unclosed code fence in the Spec section of $TASK_PATH"
elif [[ "$AWK_RC" -ne 0 ]]; then
  die 3 E3 "Spec parse failed for $TASK_PATH"
fi

# extract_path <line> — path of one marked entry, empty if none found.
extract_path() {
  local s="$1" t p="" tok
  case "$s" in *"— owns:"*) s="${s%%— owns:*}" ;; esac
  case "$s" in *"owns:"*) s="${s%%owns:*}" ;; esac
  if [[ "$s" == *'`'*'`'* ]]; then
    t="${s#*\`}"
    p="${t%%\`*}"
  else
    s="${s//\[NEW\]/ }"; s="${s//\[EDIT\]/ }"; s="${s//\[DELETE\]/ }"
    set -f
    for tok in $s; do
      if [[ "$tok" =~ ^[0-9]+\.$ ]]; then continue; fi
      if [[ "$tok" == */* || "$tok" == *.* ]]; then p="$tok"; break; fi
    done
    set +f
  fi
  while [[ "$p" == *[,\;:\)] ]]; do p="${p%?}"; done
  p="${p#"${p%%[![:space:]]*}"}"
  p="${p%"${p##*[![:space:]]}"}"
  printf '%s' "$p"
}

# canon_path <abs-path> — canonical parent dir + basename (macOS /var vs /private/var,
# .vault_link symlinks); lexical when the parent does not exist.
canon_path() {
  local p="$1" d b
  while [[ "$p" == */ && "$p" != "/" ]]; do p="${p%/}"; done
  d="$(dirname "$p")"; b="$(basename "$p")"
  if [[ -d "$d" ]]; then
    d="$(cd "$d" && pwd -P)"
    printf '%s/%s\n' "${d%/}" "$b"
  else
    printf '%s\n' "$p"
  fi
}

: > "$WORK/list_all"
: > "$WORK/cand"
: > "$WORK/skipped"
N_MARKED=0
N_PATHS=0

while IFS= read -r line || [[ -n "$line" ]]; do
  case "$line" in *'[NEW]'*|*'[EDIT]'*|*'[DELETE]'*) ;; *) continue ;; esac
  N_MARKED=$((N_MARKED + 1))
  p="$(extract_path "$line")"
  [[ -z "$p" ]] && continue
  N_PATHS=$((N_PATHS + 1))

  case "$p" in /*) abs="$p" ;; *) abs="$TOP/$p" ;; esac
  abs="$(canon_path "$abs")"

  case "$abs" in
    "$TOP"/*) rel="${abs#"$TOP"/}" ;;
    *) printf 'SKIPPED: %s (outside-repo)\n' "$p" >> "$WORK/skipped"; continue ;;
  esac
  grep -Fxq -- "$rel" "$WORK/list_all" && continue
  printf '%s\n' "$rel" >> "$WORK/list_all"

  if [[ -d "$abs" && ! -L "$abs" ]]; then
    printf 'SKIPPED: %s (directory)\n' "$rel" >> "$WORK/skipped"; continue
  fi
  # check-ignore rejects the literal-pathspec magic exported above (exit 128).
  if GIT_LITERAL_PATHSPECS=0 git check-ignore -q -- "$rel" 2>/dev/null; then
    printf 'SKIPPED: %s (ignored)\n' "$rel" >> "$WORK/skipped"; continue
  fi
  # A path removed with `git rm` is gone from disk and index but still in HEAD.
  if [[ ! -e "$abs" && ! -L "$abs" ]] && [[ -z "$(git ls-files -- "$rel")" ]] \
     && ! git cat-file -e "HEAD:$rel" 2>/dev/null; then
    printf 'SKIPPED: %s (not-found)\n' "$rel" >> "$WORK/skipped"; continue
  fi
  printf '%s\n' "$rel" >> "$WORK/cand"
done < "$WORK/block"

if [[ "$N_MARKED" -eq 0 ]]; then
  die 3 E3 "no Files touched block with [NEW]/[EDIT]/[DELETE] entries in $TASK_PATH"
fi
if [[ "$N_PATHS" -eq 0 ]]; then
  die 3 E3 "no parsable paths in the Files touched block of $TASK_PATH"
fi

# ---------------------------------------------------------------------------
# 4. Dirty sets (all repo-root relative).
# ---------------------------------------------------------------------------
: > "$WORK/tracked"
: > "$WORK/untracked"
: > "$WORK/staged"

git status --porcelain=v1 -z --untracked-files=no > "$WORK/status.z" \
  || die 2 E2 "git status failed"
next_is_origin=0
while IFS= read -r -d '' ent; do
  if [[ "$next_is_origin" -eq 1 ]]; then
    printf '%s\n' "$ent" >> "$WORK/tracked"; next_is_origin=0; continue
  fi
  printf '%s\n' "${ent:3}" >> "$WORK/tracked"
  case "${ent:0:2}" in *R*|*C*) next_is_origin=1 ;; esac
done < "$WORK/status.z"

git ls-files --others --exclude-standard -z > "$WORK/untracked.z" \
  || die 2 E2 "git ls-files failed"
while IFS= read -r -d '' ent; do
  printf '%s\n' "$ent" >> "$WORK/untracked"
done < "$WORK/untracked.z"

git diff --cached --name-only --no-renames -z > "$WORK/staged.z" \
  || die 2 E2 "git diff --cached failed"
while IFS= read -r -d '' ent; do
  printf '%s\n' "$ent" >> "$WORK/staged"
done < "$WORK/staged.z"

cat "$WORK/tracked" "$WORK/untracked" "$WORK/staged" | sort -u > "$WORK/dirty"

# ---------------------------------------------------------------------------
# 4b. Task acceptance tests: untracked test-tree files created at or after the
# task's in_progress_at stamp ride along with the task commit.
# ---------------------------------------------------------------------------
: > "$WORK/tests"
START_EPOCH=""
START_ISO=""
TESTS_WHY=""
STAT_FLAVOUR=""

# task_start_epoch — sets START_EPOCH/START_ISO, or TESTS_WHY when unusable.
task_start_epoch() {
  local raw v ep=""
  raw="$(awk '
    /^---$/ { c++; if (c == 2) exit; next }
    c == 1 && /^in_progress_at:/ { sub(/^in_progress_at:/, ""); print; exit }
  ' "$TASK_PATH" | tr -d '\r')"
  v="${raw#"${raw%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  case "$v" in
    \"*\") v="${v#\"}"; v="${v%\"}" ;;
    \'*\') v="${v#\'}"; v="${v%\'}" ;;
  esac
  if [[ -z "$v" ]]; then
    TESTS_WHY="no in_progress_at in task frontmatter"; return 0
  fi
  if [[ ! "$v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
    TESTS_WHY="in_progress_at malformed: $v"; return 0
  fi
  ep="$(TZ=UTC date -u -d "$v" +%s 2>/dev/null)" || ep=""
  if [[ ! "$ep" =~ ^[0-9]+$ ]]; then
    ep="$(TZ=UTC date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$v" +%s 2>/dev/null)" || ep=""
  fi
  if [[ ! "$ep" =~ ^[0-9]+$ ]]; then
    TESTS_WHY="in_progress_at not parsable on this platform"; return 0
  fi
  if stat -c %W "$TOP" >/dev/null 2>&1; then
    STAT_FLAVOUR="gnu"
  elif stat -f %B "$TOP" >/dev/null 2>&1; then
    STAT_FLAVOUR="bsd"
  else
    TESTS_WHY="file times unavailable (stat)"; return 0
  fi
  START_EPOCH="$ep"
  START_ISO="$v"
}

# file_ctime <abs> — birth time when reported above zero, else mtime; empty if unknown.
file_ctime() {
  local b="" m=""
  if [[ "$STAT_FLAVOUR" == "gnu" ]]; then
    b="$(stat -c %W "$1" 2>/dev/null)" || b=""
    m="$(stat -c %Y "$1" 2>/dev/null)" || m=""
  else
    b="$(stat -f %B "$1" 2>/dev/null)" || b=""
    m="$(stat -f %m "$1" 2>/dev/null)" || m=""
  fi
  if [[ "$b" =~ ^[0-9]+$ && "$b" -gt 0 ]]; then printf '%s' "$b"
  elif [[ "$m" =~ ^[0-9]+$ ]]; then printf '%s' "$m"
  fi
}

# in_test_tree <rel> — generic test-tree rule (string match only).
in_test_tree() {
  case "$1" in
    tests/*|test/*|__tests__/*|spec/*|e2e/*) return 0 ;;
  esac
  case "${1##*/}" in
    *.test.*|*.spec.*|*_test.go) return 0 ;;
  esac
  return 1
}

task_start_epoch
if [[ -n "$START_EPOCH" ]]; then
  while IFS= read -r rel; do
    [[ -z "$rel" ]] && continue
    [[ "$rel" == */ || -d "$TOP/$rel" ]] && continue
    grep -Fxq -- "$rel" "$WORK/list_all" && continue
    in_test_tree "$rel" || continue
    ct="$(file_ctime "$TOP/$rel")"
    if [[ -n "$ct" && "$ct" -ge "$START_EPOCH" ]]; then
      printf '%s\n' "$rel" >> "$WORK/tests"
      printf '%s\n' "$rel" >> "$WORK/list_all"
      printf '%s\n' "$rel" >> "$WORK/cand"
    fi
  done < "$WORK/untracked"
fi

# out_of_list <file> — lines of <file> not present in the spec list.
out_of_list() { grep -Fxv -f "$WORK/list_all" "$1" || true; }
# join_csv — stdin lines to "a, b, c".
join_csv() { paste -sd, - | sed 's/,/, /g'; }

STAGED_OUT="$(out_of_list "$WORK/staged")"
if [[ -n "$STAGED_OUT" ]]; then
  die 3 E3 "staged paths outside the spec list: $(printf '%s\n' "$STAGED_OUT" | join_csv)"
fi

TRACKED_OUT="$(sort -u "$WORK/tracked" | { grep -Fxv -f "$WORK/list_all" || true; })"

# Candidates that are actually dirty form the in-list set; the rest are clean.
: > "$WORK/in_dirty"
while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  if grep -Fxq -- "$rel" "$WORK/dirty"; then
    printf '%s\n' "$rel" >> "$WORK/in_dirty"
  else
    printf 'SKIPPED: %s (clean)\n' "$rel" >> "$WORK/skipped"
  fi
done < "$WORK/cand"

: > "$WORK/committed"
NOTE=""

emit_result() { # emit_result <branch> <sha> <staged-count>
  local added n_added
  added="$({ grep -Fx -f "$WORK/tests" "$WORK/committed" || true; } | sort)"
  n_added=0
  if [[ -n "$added" ]]; then n_added="$(printf '%s\n' "$added" | wc -l | tr -d ' ')"; fi
  printf 'COMMIT_BRANCH=%s\nCOMMIT_SHA=%s\nCOMMIT_STAGED=%s\nCOMMIT_TESTS=%s\n' "$1" "$2" "$3" "$n_added"
  if [[ -n "$NOTE" ]]; then printf '%s\n' "$NOTE" | while IFS= read -r w; do printf 'NOTE: %s\n' "$w"; done; fi
  if [[ -z "$START_EPOCH" ]]; then
    printf 'TESTS: none added (start instant unavailable: %s)\n' "$TESTS_WHY"
  elif [[ "$n_added" -gt 0 ]]; then
    printf 'TESTS: %s test file(s) added to the commit (untracked under the test tree, created at or after in_progress_at %s)\n' "$n_added" "$START_ISO"
  else
    printf 'TESTS: none found (no untracked test-tree file created at or after in_progress_at %s)\n' "$START_ISO"
  fi
  if [[ -n "$added" ]]; then printf '%s\n' "$added" | while IFS= read -r w; do printf 'TEST_ADDED: %s\n' "$w"; done; fi
  cat "$WORK/skipped"
  { grep -Fxv -f "$WORK/list_all" "$WORK/committed" || true; } | while IFS= read -r w; do
    printf 'WARN: swept into commit: %s\n' "$w"
  done
  if [[ -z "$RUN_ID" ]]; then
    { printf '%s\n' "$TRACKED_OUT"; out_of_list "$WORK/untracked"; } \
      | sort -u | while IFS= read -r w; do
          if [[ -n "$w" ]]; then printf 'WARN_OUT_OF_LIST: %s\n' "$w"; fi
        done
  else
    printf '%s\n' "$TRACKED_OUT" | { grep -Fxv -f "$WORK/committed" || true; } | while IFS= read -r w; do
      if [[ -n "$w" ]]; then printf 'IGNORED: %s (out-of-list, not committed)\n' "$w"; fi
    done
  fi
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" commit_task success $((end - START_TS_MS)) null \
    "$SOURCE_PERSONA" "$TASK_NAME" 2>/dev/null || true
}

# build_message — commit message file for the task.
build_message() {
  local project
  project="$(awk '
    /^---$/ { c++; if (c == 2) exit }
    c == 1 && /^project:/ { sub(/^project:[[:space:]]*/, ""); print; exit }
  ' "$TASK_PATH" | tr -d '[]\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [[ -n "$project" ]] || project="$(basename "$(dirname "$TASK_PATH")")"
  {
    printf 'task(%s): %s\n\n' "$project" "$TASK_NAME"
    printf 'Closes [[%s]] via /close_task.\n' "$TASK_NAME"
    if [[ -z "$START_EPOCH" ]]; then
      printf 'Acceptance tests: none added (start instant unavailable: %s).\n' "$TESTS_WHY"
    elif [[ -s "$WORK/tests" ]]; then
      printf 'Acceptance tests: %s file(s) created after in_progress_at %s.\n' "$(wc -l < "$WORK/tests" | tr -d ' ')" "$START_ISO"
    else
      printf 'Acceptance tests: none found (no untracked test-tree file created after in_progress_at %s).\n' "$START_ISO"
    fi
    if [[ -n "$RUN_ID" ]]; then printf '\nOrchestrator run: %s\n' "$(printf '%s' "$RUN_ID" | tr '\n' ' ')"; fi
  } > "$WORK/msg"
}

# finish <branch> <sha> — record what the commit really contains, then report.
finish() {
  git diff-tree --no-commit-id --name-only -r --no-renames -z "$2" > "$WORK/committed.z" \
    || die 2 E2 "git diff-tree failed"
  : > "$WORK/committed"
  while IFS= read -r -d '' ent; do printf '%s\n' "$ent" >> "$WORK/committed"; done < "$WORK/committed.z"
  emit_result "$1" "$(git rev-parse --short "$2")" "$(wc -l < "$WORK/committed" | tr -d ' ')"
  exit 0
}

# resolve_or_die — integration branch of the task (rule 1), E3 on any refusal.
resolve_or_die() {
  gf_resolve "$TASK_PATH" || die 3 E3 "$GF_ERR"
}

# land_or_die <task-branch> — land it on the integration branch; refusals are E3, git failures E2.
land_or_die() {
  local rc=0
  git rev-parse "refs/heads/$1^{commit}" >/dev/null 2>&1 || die 2 E2 "task branch $1 not found"
  git log -1 --format=%B "refs/heads/$1" > "$WORK/body"
  gf_land "$1" "$GF_INTEG" "$GF_START_REF" "$WORK/body" || rc=$?
  case "$rc" in
    0) ;;
    3) die 3 E3 "$GF_ERR" ;;
    *) die 2 E2 "$GF_ERR" ;;
  esac
}

# note_land <task-branch> <pending 0|1>
note_land() {
  if [[ "$GF_LAND_CREATED" -eq 1 ]]; then
    NOTE="created $GF_INTEG from $GF_BASE_NAME $(git rev-parse --short "$GF_CUT")"
  fi
  if [[ "$2" -eq 1 ]]; then
    NOTE="${NOTE:+$NOTE
}landed pending $1 onto $GF_INTEG"
  fi
}

# ---------------------------------------------------------------------------
# 5. No-op: nothing listed is dirty. A pending task/<slug> (failed landing, or a
#    pre-Git-flow task branch) is landed instead.
# ---------------------------------------------------------------------------
SLUG="$(gf_task_slug "$TASK_PATH")"
TARGET="task/$SLUG"
if [[ ! -s "$WORK/in_dirty" ]]; then
  if ! git show-ref --verify --quiet "refs/heads/$TARGET"; then
    emit_result none none 0
    exit 0
  fi
  resolve_or_die
  if [[ "$GF_KIND" == "own" ]]; then
    emit_result none none 0
    exit 0
  fi
  land_or_die "$TARGET"
  note_land "$TARGET" 1
  finish "$GF_INTEG" "$GF_LAND_SHA"
fi

# ---------------------------------------------------------------------------
# 6. Integration branch, base guard (all refusals happen before the first git change).
# ---------------------------------------------------------------------------
resolve_or_die

for rb in $(git for-each-ref --format='%(refname:short)' "refs/heads/orch/"); do
  case "${rb#orch/}" in
    */*/*|"") continue ;;
    */"$SLUG") die 3 E3 "legacy run branch $rb exists for this task; integrate it with integrate_task.sh or migrate its chain with migrate_run_chain.sh" ;;
  esac
done

CUT="$GF_CUT"
HEAD_SHA="$(git rev-parse HEAD)"
guard_ok=0
if [[ "$HEAD_SHA" == "$CUT" ]]; then
  guard_ok=1
elif [[ "$CUR_BRANCH" == "$TARGET" ]] && git merge-base --is-ancestor "$CUT" "$HEAD_SHA"; then
  guard_ok=1
fi
if [[ "$guard_ok" -eq 0 ]]; then
  msg="work is not on the tip of its integration branch $GF_INTEG ($(git rev-parse --short "$CUT")): HEAD is $CUR_BRANCH ($(git rev-parse --short "$HEAD_SHA"))"
  chain_hit=0
  if [[ "$GF_KIND" == "epic" && "$GF_INTEG_EXISTS" -eq 0 ]] \
     && ! git merge-base --is-ancestor "$HEAD_SHA" "$CUT"; then
    while IFS='|' read -r _ csha _ _; do
      [[ -n "$csha" ]] || continue
      if git merge-base --is-ancestor "$HEAD_SHA" "$csha"; then chain_hit=1; fi
    done < <(gf_chains "$TOP")
  fi
  if [[ "$chain_hit" -eq 1 ]]; then
    die 3 E3 "$msg; HEAD is on a leftover run-branch chain: run audit_run_chains.sh, then migrate_run_chain.sh --epic \"$GF_EPIC\" to name it as the epic branch, then close again"
  fi
  die 3 E3 "$msg; run git switch $GF_SWITCH_TARGET (uncommitted work moves along when no file overlaps), re-run the Verification Gateway, then close again; if the switch refuses because files overlap, the task depends on the checked-out work and must be rebuilt on $GF_SWITCH_TARGET (rule 5)"
fi

if [[ "$GF_KIND" != "own" ]] && gf_worktree_conflict "$GF_INTEG"; then
  die 3 E3 "$GF_ERR"
fi

if [[ "$CUR_BRANCH" != "$TARGET" ]] && git show-ref --verify --quiet "refs/heads/$TARGET" \
   && ! git merge-base --is-ancestor "$CUT" "refs/heads/$TARGET"; then
  die 3 E3 "$TARGET is not based on the tip of $GF_INTEG ($(git rev-parse --short "$CUT")); rebuild it on $GF_INTEG or delete it"
fi

git check-ref-format --branch "$TARGET" >/dev/null 2>&1 || die 3 E3 "invalid branch name: $TARGET"
if [[ "$GF_INTEG_EXISTS" -eq 0 ]]; then
  git check-ref-format --branch "$GF_INTEG" >/dev/null 2>&1 || die 3 E3 "invalid branch name: $GF_INTEG"
fi

# check_ref_conflict <name> — a new branch cannot coexist with a branch that is a path
# prefix of it, or with branches nested under it.
check_ref_conflict() {
  local name="$1" p="$1" under
  while [[ "$p" == */* ]]; do
    p="${p%/*}"
    if git show-ref --verify --quiet "refs/heads/$p"; then
      die 3 E3 "branch '$p' exists and blocks '$name' (ref name conflict)"
    fi
  done
  under="$(git for-each-ref --count=1 --format='%(refname)' "refs/heads/$name/")"
  if [[ -n "$under" ]]; then
    die 3 E3 "branch '${under#refs/heads/}' exists and blocks '$name' (ref name conflict)"
  fi
}
if ! git show-ref --verify --quiet "refs/heads/$TARGET"; then check_ref_conflict "$TARGET"; fi
if [[ "$GF_INTEG_EXISTS" -eq 0 && "$GF_INTEG" != "$TARGET" ]]; then check_ref_conflict "$GF_INTEG"; fi

# ---------------------------------------------------------------------------
# 7. Switch onto the temporary task branch (before any commit; not part of the landing).
# ---------------------------------------------------------------------------
if [[ "$TARGET" != "$CUR_BRANCH" ]]; then
  if git show-ref --verify --quiet "refs/heads/$TARGET"; then
    SW_OUT="$(git switch -q "$TARGET" 2>&1)" \
      || die 2 E2 "git switch failed: $(printf '%s' "$SW_OUT" | sed -n 's/^[[:space:]][[:space:]]*//p' | tr '\n' ' ')"
  else
    SW_OUT="$(git switch -q --no-track -c "$TARGET" "$CUT" 2>&1)" \
      || die 2 E2 "git switch -c failed: $(printf '%s' "$SW_OUT" | head -n 1)"
  fi
fi

# ---------------------------------------------------------------------------
# 8. Stage exactly the in-list dirty paths, commit.
# ---------------------------------------------------------------------------
while IFS= read -r rel; do
  # Already-staged deletion (`git rm`): not on disk, not in the index; add would fail.
  if [[ ! -e "$TOP/$rel" && ! -L "$TOP/$rel" && -z "$(git ls-files -- "$rel")" ]]; then
    continue
  fi
  ADD_OUT="$(git add -A -- "$rel" 2>&1)" || die 2 E2 "git add failed for $rel: $(printf '%s' "$ADD_OUT" | head -n 1)"
done < "$WORK/in_dirty"

PENDING_LAND=0
if git diff --cached --quiet; then
  if [[ "$(git rev-list --count "$CUT..refs/heads/$TARGET")" -gt 0 ]]; then
    PENDING_LAND=1
  else
    # Nothing to commit and no pending work: undo step 7 (same commit, so index and worktree stay valid).
    if [[ "$TARGET" != "$CUR_BRANCH" ]]; then
      git symbolic-ref HEAD "refs/heads/$CUR_BRANCH" >/dev/null 2>&1 || die 2 E2 "could not move HEAD back to $CUR_BRANCH"
      git branch -D "$TARGET" >/dev/null 2>&1 || die 2 E2 "could not delete empty branch $TARGET"
    fi
    emit_result "$CUR_BRANCH" none 0
    exit 0
  fi
fi

if [[ "$PENDING_LAND" -eq 0 ]]; then
  build_message
  CM_OUT="$(git commit -q -F "$WORK/msg" 2>&1)" || die 2 E2 "git commit failed: $(printf '%s' "$CM_OUT" | grep -v '^[[:space:]]*$' | head -n 1)"
fi

# ---------------------------------------------------------------------------
# 9. Land.
# ---------------------------------------------------------------------------
if [[ "$GF_KIND" == "own" ]]; then
  finish "$TARGET" HEAD
fi
land_or_die "$TARGET"
note_land "$TARGET" "$PENDING_LAND"
finish "$GF_INTEG" "$GF_LAND_SHA"
