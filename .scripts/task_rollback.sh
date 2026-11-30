#!/usr/bin/env bash
# task_rollback.sh
#
# Patch-first rollback of one task's full diff since its dispatch baseline (see
# dispatch_baseline.sh). Order is fixed: refuse on any doubt -> save the diff as a verified
# patch under <postmortem-dir> -> only then restore the paths that were clean at dispatch
# (tracked: back to HEAD; created after dispatch: removed). Paths that were dirty or untracked
# at dispatch stay byte-identical, and so does every path that was ignored at dispatch (the baseline
# records those; see dispatch_baseline.sh). Every path is named explicitly; nothing rewrites the tree
# wholesale and nothing is pushed. Run from inside the task's code repo.
#
# Contract: Tool_Registry.md entry is owned by Graduate_Autonomy_v2_1_Kernel.
# Idempotent: Yes (a second run finds an empty scope and prints ROLLBACK_PATCH=none).
# Persona Gate: Executioner (--source-persona, then persona_check.sh); worker-class --caller-role refused (E4).
# Telemetry: MANDATORY per Composition Rule 3: emit_telemetry.sh task_rollback <status> <ms> <E-class|null> <persona> <task>.
#
# Exit codes:
#   0  rolled back, or nothing to roll back
#   1  task file missing OR CWD not a git work tree (E1)
#   2  a revert step failed after the patch was saved (E2; names the path and the patch)
#   3  refusal, nothing changed (E3)
#   4  persona or caller role (E4)
#
# Stdout on exit 0, in order: ROLLBACK_PATCH=<abs path|none>, ROLLBACK_REVERTED=<n>,
#   ROLLBACK_REMOVED=<n>, then 0..n "KEPT: <path> (dirty-at-baseline)" and
#   0..n "SKIPPED: <path> (directory)". Empty on exit 1, 3, 4. On exit 2 only the
#   ROLLBACK_PATCH line has been printed.
#   ROLLBACK_PATCH=none can be printed together with ROLLBACK_REMOVED>0 (staged-then-deleted entries
#   only, which have no work tree content to save), so callers must not read none as "nothing was done".

set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --task-path <path> --run-id <id> --source-persona <name> [--caller-role <role>] [--baseline-dir <path>] [--postmortem-dir <path>]

Required:
  --task-path <path>         Task .md file; its basename (without .md) is the task name used by dispatch_baseline.sh
  --run-id <id>              Orchestrator run id the baseline was recorded under
  --source-persona <name>    Caller-claimed persona (must be Executioner)

Optional:
  --caller-role <role>       Caller's kit role; a worker-class role is refused (E4)
  --baseline-dir <path>      Default: <vault>/04_Logs/Orchestrator/Baselines
  --postmortem-dir <path>    Default: <vault>/04_Logs/Postmortems

Exit codes:
  0  rolled back or no-op
  1  task file missing or not inside a git work tree (E1)
  2  revert step failed after the patch was saved (E2)
  3  refusal, nothing changed (E3)
  4  persona mismatch or worker-class caller role (E4)
EOF
}

TASK_PATH=""
RUN_ID=""
SOURCE_PERSONA=""
CALLER_ROLE=""
BASELINE_DIR=""
PM_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --task-path)      [[ $# -ge 2 ]] || { echo "E3: --task-path needs a value" >&2; exit 3; }; TASK_PATH="$2"; shift 2 ;;
    --run-id)         [[ $# -ge 2 ]] || { echo "E3: --run-id needs a value" >&2; exit 3; }; RUN_ID="$2"; shift 2 ;;
    --source-persona) [[ $# -ge 2 ]] || { echo "E3: --source-persona needs a value" >&2; exit 3; }; SOURCE_PERSONA="$2"; shift 2 ;;
    --caller-role)    [[ $# -ge 2 ]] || { echo "E3: --caller-role needs a value" >&2; exit 3; }; CALLER_ROLE="$2"; shift 2 ;;
    --baseline-dir)   [[ $# -ge 2 ]] || { echo "E3: --baseline-dir needs a value" >&2; exit 3; }; BASELINE_DIR="$2"; shift 2 ;;
    --postmortem-dir) [[ $# -ge 2 ]] || { echo "E3: --postmortem-dir needs a value" >&2; exit 3; }; PM_DIR="$2"; shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "Unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"

TASK_NAME=""
if [[ -n "$TASK_PATH" ]]; then
  TASK_NAME="$(basename "$TASK_PATH")"
  TASK_NAME="${TASK_NAME%.md}"
fi

WORK=""
PATCH_TMP=""
cleanup() {
  [[ -z "$PATCH_TMP" ]] || rm -f "$PATCH_TMP"
  [[ -z "$WORK" ]] || rm -rf "$WORK"
}
trap cleanup EXIT

emit() { # <status> <E-class|null>
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" task_rollback "$1" $((end - START_TS_MS)) "$2" "${SOURCE_PERSONA:-unknown}" "${TASK_NAME:-null}" 2>/dev/null || true
}

die() { # <exit code> <E-class> <message>
  echo "$2: $3" >&2
  emit error "$2"
  exit "$1"
}

# ---------------------------------------------------------------------------
# 1. Caller role, required args, persona (both halves). Nothing is read from git yet.
# ---------------------------------------------------------------------------
CALLER_ROLE_LC="$(printf '%s' "$CALLER_ROLE" | tr '[:upper:]' '[:lower:]')"
case "$CALLER_ROLE_LC" in
  builder|backend-builder|frontend-builder|researcher|story-writer)
    die 4 E4 "task_rollback is coordinator-only; caller role '$CALLER_ROLE' is worker-class. Use the coordinator session." ;;
esac

if [[ -z "$TASK_PATH" || -z "$RUN_ID" || -z "$SOURCE_PERSONA" ]]; then
  echo "E3: missing required arg" >&2; usage >&2; emit error E3; exit 3
fi

if [[ "$SOURCE_PERSONA" != "Executioner" ]]; then
  die 4 E4 "source_persona must be 'Executioner'; got '$SOURCE_PERSONA'"
fi
if ! "$SCRIPT_DIR/persona_check.sh" "Executioner"; then
  die 4 E4 "task_rollback requires Executioner persona; persona_check failed (see above)"
fi

SAFE_RUN="${RUN_ID//[^A-Za-z0-9._-]/_}"
SAFE_TASK="${TASK_NAME//[^A-Za-z0-9._-]/_}"
for id in "$SAFE_RUN" "$SAFE_TASK"; do
  case "$id" in ''|.|..) die 3 E3 "unsafe run id or task name '$id'" ;; esac
done

# ---------------------------------------------------------------------------
# 2. Task file, repo, absolute paths.
# ---------------------------------------------------------------------------
case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
[[ -f "$TASK_PATH" ]] || die 1 E1 "task file not found: $TASK_PATH"

[[ -n "$BASELINE_DIR" ]] || BASELINE_DIR="$VAULT_DIR/04_Logs/Orchestrator/Baselines"
[[ -n "$PM_DIR" ]] || PM_DIR="$VAULT_DIR/04_Logs/Postmortems"
case "$BASELINE_DIR" in /*) ;; *) BASELINE_DIR="$PWD/$BASELINE_DIR" ;; esac
case "$PM_DIR" in /*) ;; *) PM_DIR="$PWD/$PM_DIR" ;; esac

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die 1 E1 "not inside a git work tree"
TOP="$(cd "$TOP" && pwd -P)"
cd "$TOP"
export GIT_LITERAL_PATHSPECS=1

WORK="$(mktemp -d)"

# A patch dir inside the repo that git does not ignore would show up as an untracked file created
# after dispatch, and the next rollback would swallow and delete the earlier patch.
canon_path() { # <abs path>: pwd -P of the nearest existing ancestor plus the missing tail
  local d="$1" tail=""
  while [[ ! -d "$d" ]]; do tail="/$(basename "$d")$tail"; d="$(dirname "$d")"; done
  printf '%s%s' "$(cd "$d" && pwd -P)" "$tail"
}
PM_CANON="$(canon_path "$PM_DIR")"
case "$PM_CANON/" in
  "$TOP"/*)
    PM_REL="${PM_CANON#"$TOP"}"; PM_REL="${PM_REL#/}"
    if [[ -z "$PM_REL" ]] || ! env -u GIT_LITERAL_PATHSPECS git check-ignore -q -- "$PM_REL/probe.patch" 2>/dev/null; then
      die 3 E3 "postmortem dir $PM_DIR is inside the repo and not git-ignored; refusing"
    fi ;;
esac

# ---------------------------------------------------------------------------
# 3. Baseline file: present, well-formed, and for exactly this run and task.
# ---------------------------------------------------------------------------
BASELINE="$BASELINE_DIR/$SAFE_RUN/$SAFE_TASK.baseline"
[[ -f "$BASELINE" ]] || die 3 E3 "no dispatch baseline for $TASK_NAME in run $RUN_ID"

bfield() { # <key>: first value of "<key>: <value>"
  awk -v k="$1:" 'index($0, k " ") == 1 { print substr($0, length(k) + 2); exit }' "$BASELINE"
}
bhas() { grep -q "^$1: " "$BASELINE"; }

[[ "$(head -n 1 "$BASELINE")" == "# dispatch_baseline v1" ]] || die 3 E3 "baseline $BASELINE is malformed (header)"
for key in run_id task repo head; do
  bhas "$key" || die 3 E3 "baseline $BASELINE is malformed (missing $key)"
done
[[ "$(bfield run_id)" == "$RUN_ID" ]] || die 3 E3 "baseline $BASELINE belongs to another run id"
[[ "$(bfield task)" == "$TASK_NAME" ]] || die 3 E3 "baseline $BASELINE belongs to another task"
BASE_HEAD="$(bfield head)"

# ---------------------------------------------------------------------------
# 4. Same repo, HEAD has not moved.
# ---------------------------------------------------------------------------
[[ "$(bfield repo)" == "$TOP" ]] || die 3 E3 "baseline was recorded for another repo ($(bfield repo))"
NOW_HEAD="$(git rev-parse --verify -q HEAD 2>/dev/null)" || die 3 E3 "HEAD is unborn (no commits yet)"
[[ "$NOW_HEAD" == "$BASE_HEAD" ]] \
  || die 3 E3 "HEAD moved since dispatch ($BASE_HEAD -> $NOW_HEAD); committed work is out of scope"

# ---------------------------------------------------------------------------
# 5. No git operation in progress.
# ---------------------------------------------------------------------------
for ref in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
  if git rev-parse -q --verify "$ref" >/dev/null 2>&1; then
    die 3 E3 "$ref present: another git operation is in progress"
  fi
done
for gp in rebase-merge rebase-apply sequencer index.lock; do
  if [[ -e "$(git rev-parse --git-path "$gp")" ]]; then
    die 3 E3 "$gp present: another git operation is in progress"
  fi
done

# ---------------------------------------------------------------------------
# 6. Changed set: tracked, staged, rename/copy origins and destinations, untracked non-ignored.
# ---------------------------------------------------------------------------
git --no-optional-locks status --porcelain=v1 -z --untracked-files=all > "$WORK/status.z" \
  || die 3 E3 "git status failed"

: > "$WORK/changed.raw"
: > "$WORK/dirs.raw"
BAD_NAME=0
next_is_origin=0
while IFS= read -r -d '' ent; do
  case "$ent" in *$'\n'*|*$'\r'*) BAD_NAME=1 ;; esac
  if [[ "$next_is_origin" -eq 1 ]]; then
    p="$ent"; next_is_origin=0
  else
    p="${ent:3}"
    case "${ent:0:2}" in *R*|*C*) next_is_origin=1 ;; esac
  fi
  case "$p" in
    */) printf '%s\n' "$p" >> "$WORK/dirs.raw" ;;
    *)  printf '%s\n' "$p" >> "$WORK/changed.raw" ;;
  esac
done < "$WORK/status.z"
[[ "$BAD_NAME" -eq 0 ]] || die 3 E3 "path with newline or carriage return in git status; refusing"  # rollback-guard: newline

LC_ALL=C sort -u "$WORK/changed.raw" > "$WORK/changed"
LC_ALL=C sort -u "$WORK/dirs.raw" > "$WORK/dirs"
{ echo "/"; sed -n 's/^dirty: //p' "$BASELINE"; } > "$WORK/baseline_set"

# ---------------------------------------------------------------------------
# 7. Scope = changed minus baseline. The baseline set never has an empty pattern file.
# ---------------------------------------------------------------------------
grep -Fxv -f "$WORK/baseline_set" "$WORK/changed" > "$WORK/scope" || true # rollback-scope: baseline-exclude
grep -Fx -f "$WORK/baseline_set" "$WORK/changed" > "$WORK/kept" || true
grep -Fxv -f "$WORK/baseline_set" "$WORK/dirs" > "$WORK/skipped" || true

# Dirty at dispatch as a directory ("sub/", an untracked nested repository): git status shows it as
# one entry only while it is a repository. If the task deletes its .git, the files under it show up
# one by one; they were there before dispatch, so they stay with the directory entry.
{ echo "/"; sed -n 's#^dirty: \(.*/\)$#\1#p' "$BASELINE"; } > "$WORK/dirty_dirs"
LC_ALL=C awk -v kept="$WORK/kept" '
  NR == FNR { dd[$0] = 1; next }
  {
    p = $0; hit = 0
    for (i = 1; i <= length(p); i++)
      if (substr(p, i, 1) == "/" && (substr(p, 1, i) in dd)) { hit = 1; break }
    if (hit) print p >> kept; else print p
  }' "$WORK/dirty_dirs" "$WORK/scope" > "$WORK/scope.new"
mv -f "$WORK/scope.new" "$WORK/scope" # rollback-dirty-dir: apply

# Ignored at dispatch: the baseline lists those paths (collapsed). A scope path equal to or under
# one of them existed before dispatch and only became visible because ignore rules changed; it is
# never part of the task's diff. An older baseline has no ignored_count, so the exclusion cannot be
# computed: refuse when any .gitignore path is in scope, since that is how rules change.
: > "$WORK/ignored_left"
if bhas ignored_count; then
  { echo "/"; sed -n 's/^ignored: //p' "$BASELINE"; } > "$WORK/ignored_set"
  LC_ALL=C awk -v left="$WORK/ignored_left" '
    NR == FNR { ign[$0] = 1; next }
    {
      p = $0; hit = 0
      if (p in ign) hit = 1
      else for (i = 1; i <= length(p); i++)
        if (substr(p, i, 1) == "/" && (substr(p, 1, i) in ign)) { hit = 1; break }
      if (hit) print p > left; else print p
    }' "$WORK/ignored_set" "$WORK/scope" > "$WORK/scope.new"
  mv -f "$WORK/scope.new" "$WORK/scope" # rollback-ignored: apply
else
  if grep -Eq '(^|/)\.gitignore$' "$WORK/scope"; then # rollback-guard: legacy-gitignore
    die 3 E3 "baseline has no ignored-path record and a .gitignore path is in scope; cannot tell ignored-at-dispatch files from task-created ones"
  fi
fi
if [[ -s "$WORK/ignored_left" ]]; then
  echo "NOTE: $(grep -c '' "$WORK/ignored_left") path(s) ignored at dispatch left untouched" >&2
fi

print_report() {
  local p
  while IFS= read -r p; do printf 'KEPT: %s (dirty-at-baseline)\n' "$p"; done < "$WORK/kept"
  while IFS= read -r p; do printf 'SKIPPED: %s (directory)\n' "$p"; done < "$WORK/skipped"
}

# ---------------------------------------------------------------------------
# 8. Empty scope: nothing to save, nothing to revert.
# ---------------------------------------------------------------------------
if [[ ! -s "$WORK/scope" ]]; then
  echo "ROLLBACK_PATCH=none"
  echo "ROLLBACK_REVERTED=0"
  echo "ROLLBACK_REMOVED=0"
  print_report
  emit success null
  exit 0
fi

PATHS=()
while IFS= read -r p; do PATHS+=("$p"); done < "$WORK/scope"

# ---------------------------------------------------------------------------
# 9. Patch body from a temp index; the real index is never written.
# ---------------------------------------------------------------------------
build_body() { # <out file>; on a failing path, names it in $WORK/build_fail
  local p add=()
  rm -f "$WORK/idx" "$WORK/build_fail"
  GIT_INDEX_FILE="$WORK/idx" git read-tree HEAD || return 1
  # A path absent from the work tree and from HEAD (staged, then deleted) has no content to add.
  for p in "${PATHS[@]}"; do
    if [[ -e "$TOP/$p" || -L "$TOP/$p" ]] || git cat-file -e "HEAD:$p" 2>/dev/null; then add+=("$p"); fi # rollback-ghost: skip-add
  done
  if [[ "${#add[@]}" -gt 0 ]] && ! GIT_INDEX_FILE="$WORK/idx" git add -f -A -- "${add[@]}"; then
    for p in "${add[@]}"; do
      if ! GIT_INDEX_FILE="$WORK/idx" git add -f -A -- "$p"; then printf '%s\n' "$p" > "$WORK/build_fail"; break; fi
    done
    return 1
  fi
  GIT_INDEX_FILE="$WORK/idx" git diff --cached --binary --no-renames --no-color --no-ext-diff --no-textconv \
    --src-prefix=a/ --dst-prefix=b/ HEAD -- "${PATHS[@]}" > "$1" || return 1
}

if ! build_body "$WORK/body" 2>/dev/null; then
  if [[ -s "$WORK/build_fail" ]]; then
    die 3 E3 "cannot build the task diff: git could not add path '$(cat "$WORK/build_fail")'"
  fi
  die 3 E3 "cannot build the task diff"
fi

# An empty body is a no-op unless a scope path exists only in the index (staged, then deleted from
# the work tree): that entry still has to be dropped, and there is no content to put in a patch.
NO_PATCH=0
if [[ ! -s "$WORK/body" ]]; then
  for p in "${PATHS[@]}"; do
    [[ -e "$TOP/$p" || -L "$TOP/$p" ]] || git cat-file -e "HEAD:$p" 2>/dev/null || { NO_PATCH=1; break; }
  done
fi

if [[ ! -s "$WORK/body" && "$NO_PATCH" -eq 0 ]]; then
  echo "ROLLBACK_PATCH=none"
  echo "ROLLBACK_REVERTED=0"
  echo "ROLLBACK_REMOVED=0"
  print_report
  emit success null
  exit 0
fi

# ---------------------------------------------------------------------------
# 10. Write the patch next to its final name, as a temp file first.
# ---------------------------------------------------------------------------
FINAL_PATCH=""
if [[ "$NO_PATCH" -eq 0 ]]; then
  CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
  FINAL_PATCH="$PM_DIR/${SAFE_TASK}__${SAFE_RUN}__${STAMP}.patch"

  mkdir -p "$PM_DIR" 2>/dev/null || die 3 E3 "cannot write patch: postmortem dir $PM_DIR unusable"
  PATCH_TMP="$(mktemp "$PM_DIR/.$SAFE_TASK.XXXXXX" 2>/dev/null)" || { PATCH_TMP=""; die 3 E3 "cannot write patch into $PM_DIR"; }
  {
    echo "# task_rollback patch"
    echo "# task: $TASK_NAME"
    echo "# run_id: $RUN_ID"
    echo "# repo: $TOP"
    echo "# baseline_head: $BASE_HEAD"
    echo "# created_at: $CREATED_AT"
    echo "# paths: ${#PATHS[@]}"
    cat "$WORK/body"
  } > "$PATCH_TMP" 2>/dev/null || die 3 E3 "cannot write patch $PATCH_TMP"

  # ---------------------------------------------------------------------------
  # 11. Verify before anything is reverted: the patch reverses on the work tree and
  #     re-applies on the baseline tree.
  # ---------------------------------------------------------------------------
  if ! git apply --check -R --binary "$PATCH_TMP" >/dev/null 2>&1; then
    die 3 E3 "patch verification failed (does not reverse on the work tree); nothing changed"
  fi
  rm -f "$WORK/idx2"
  GIT_INDEX_FILE="$WORK/idx2" git read-tree HEAD >/dev/null 2>&1 || die 3 E3 "patch verification failed (cannot read HEAD tree)"
  if ! GIT_INDEX_FILE="$WORK/idx2" git apply --cached --check --binary "$PATCH_TMP" >/dev/null 2>&1; then
    die 3 E3 "patch verification failed (does not apply on the baseline); nothing changed"
  fi

  # ---------------------------------------------------------------------------
  # 12. Publish without clobbering; a pre-existing final is never removed.
  # ---------------------------------------------------------------------------
  if ! ln "$PATCH_TMP" "$FINAL_PATCH" 2>/dev/null; then
    die 3 E3 "cannot publish patch $FINAL_PATCH (exists or cannot be linked); nothing changed"
  fi
  if ! cmp -s "$PATCH_TMP" "$FINAL_PATCH"; then
    rm -f "$FINAL_PATCH"
    die 3 E3 "cannot publish patch $FINAL_PATCH (content mismatch); nothing changed"
  fi
  rm -f "$PATCH_TMP"
  PATCH_TMP=""
fi

# ---------------------------------------------------------------------------
# 13. Pre-revert recheck: the scope must still produce the saved body.
# ---------------------------------------------------------------------------
if ! build_body "$WORK/body2" 2>/dev/null || ! cmp -s "$WORK/body" "$WORK/body2"; then
  [[ -z "$FINAL_PATCH" ]] || rm -f "$FINAL_PATCH"
  die 3 E3 "scope changed during rollback; nothing reverted"
fi

# ---------------------------------------------------------------------------
# 14. Revert. Every path comes from the scope file and is named explicitly.
#     Created-after-baseline paths go first so a file/directory swap cannot block a restore.
# ---------------------------------------------------------------------------
echo "ROLLBACK_PATCH=${FINAL_PATCH:-none}"

REVERTED=0
REMOVED=0
: > "$WORK/restore"
: > "$WORK/remove"
for p in "${PATHS[@]}"; do
  if git cat-file -e "HEAD:$p" 2>/dev/null; then
    printf '%s\n' "$p" >> "$WORK/restore"
  else
    printf '%s\n' "$p" >> "$WORK/remove"
  fi
done

while IFS= read -r p; do
  if git ls-files --error-unmatch -- "$p" >/dev/null 2>&1; then
    git rm --cached -f -q --ignore-unmatch -- "$p" >/dev/null 2>&1 \
      || die 2 E2 "could not drop $p from the index; patch saved at ${FINAL_PATCH:-none}"
  fi
  if [[ -f "$TOP/$p" || -L "$TOP/$p" ]]; then
    rm -f -- "$TOP/$p" || die 2 E2 "could not remove $p; patch saved at ${FINAL_PATCH:-none}"
  fi
  REMOVED=$((REMOVED + 1))
done < "$WORK/remove"

while IFS= read -r p; do
  git -c core.hooksPath=/dev/null checkout HEAD -- "$p" >/dev/null 2>&1 \
    || die 2 E2 "could not restore $p; patch saved at ${FINAL_PATCH:-none}"
  REVERTED=$((REVERTED + 1))
done < "$WORK/restore"

# ---------------------------------------------------------------------------
# 15. Post-verify.
# ---------------------------------------------------------------------------
while IFS= read -r p; do
  git --no-optional-locks diff --quiet HEAD -- "$p" >/dev/null 2>&1 \
    || die 2 E2 "$p still differs from HEAD in the work tree; patch saved at ${FINAL_PATCH:-none}"
  git --no-optional-locks diff --cached --quiet HEAD -- "$p" >/dev/null 2>&1 \
    || die 2 E2 "$p still differs from HEAD in the index; patch saved at ${FINAL_PATCH:-none}"
done < "$WORK/restore"
while IFS= read -r p; do
  if [[ -e "$TOP/$p" || -L "$TOP/$p" ]] || git ls-files --error-unmatch -- "$p" >/dev/null 2>&1; then
    die 2 E2 "$p is still present; patch saved at ${FINAL_PATCH:-none}"
  fi
done < "$WORK/remove"

echo "ROLLBACK_REVERTED=$REVERTED"
echo "ROLLBACK_REMOVED=$REMOVED"
print_report
emit success null
exit 0
