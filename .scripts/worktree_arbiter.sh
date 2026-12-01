#!/usr/bin/env bash
# worktree_arbiter.sh
#
# T4 worktree arbiter. When two competing options deadlock, both are built in two isolated
# git worktrees, scored with objective checks (arbiter_score.sh) and the winner is kept.
# Three subcommands, run from inside the project repo (CWD); VAULT_DIR is the parent of
# this script's dir:
#   prepare  checks preconditions, charges the task's single arbitration, creates the two
#            worktrees and runs the project's environment setup in each.
#   finish   commits build leftovers, scores both options, removes both worktrees, lands the
#            winner on task/<slug> and deletes the arb branches.
#   abort    idempotent cleanup, for one run id or (--all-runs) every run of the task.
# The caller (a coordinator that can spawn the builders) builds the two options inside the
# worktrees between prepare and finish. Nothing here pushes, fetches, or moves the
# integration branch ref.
#
# Invocation:
#   worktree_arbiter.sh prepare --task-path <path> --run-id <id> --source-persona Executioner
#       [--baseline <file>] [--worktree-base <dir>] [--setup-timeout <s>] [--config <file>]
#       [--record-file <file>]
#   worktree_arbiter.sh finish  --task-path <path> --run-id <id> --source-persona Executioner
#       [--worktree-base <dir>]
#   worktree_arbiter.sh abort   --task-path <path> (--run-id <id> | --all-runs)
#       [--worktree-base <dir>]        exactly one of --run-id / --all-runs, else exit 2
# --baseline defaults to <vault>/04_Logs/Orchestrator/Baselines/<SAFE_RUN>/<SAFE_TASK>.baseline
# (written by dispatch_baseline.sh; its repo: must be this repo and its head: is the base).
# The run dir is <base>/<SAFE_RUN>__<slug>; slug is gf_task_slug of the task path.
#
# Worktrees: <run dir>/a and <run dir>/b on branches arb/<SAFE_RUN>/<slug>/a and /b, cut from
# the baseline head, outside the repo, the vault and sync-provider paths. Base dir order:
# --worktree-base, env ARB_WORKTREE_BASE, ${TMPDIR:-/tmp}/titan-arbiter. A base containing
# /Mobile Documents/ or /Library/CloudStorage/ (lexically, then again once canonical), or
# inside the repo or the vault, is refused (exit 3). .vault_link is symlinked into each
# worktree so ./.vault_link/.scripts/run_gateway.sh is reachable there.
#
# Project setup config: list items in the committed CLAUDE.md `## Build & run` section,
# read from `git show <base>:CLAUDE.md` (--config <file> overrides). Only lines of that
# section count. Grammar, each line matched whole:
#   - Worktree setup: `<command>`                        run as bash -c in the worktree (0..1)
#   - Worktree setup timeout: <seconds>                  1..86400 (0..1)
#   - Worktree link: `<path>` when identical: `<lockfile>` [`<lockfile>`...]   (0..n)
# Any other line starting "- Worktree ", a duplicate setup or timeout line, or a path that is
# empty, absolute, holds a .. component or starts with .git or .vault_link is exit 3.
# Link mode (every link line qualifies: each lockfile exists in the main checkout and the
# worktree with equal bytes, <path> exists in the main checkout and not in the worktree)
# symlinks <path> from the main checkout and skips the setup command, so an install can
# never write into the main checkout through a link. Otherwise the setup command runs under
# a process-group timeout (--setup-timeout, else the config line, else 300 s) with
# ARB_OPTION, ARB_WORKTREE and ARB_MAIN_CHECKOUT exported and the rest of the environment
# inherited, so local package caches are reused. A timeout or failure fails that option
# only; both failing is NO_WINNER.
#
# prepare steps (no cleanup trap is armed before step 8: every exit before it creates
# nothing and removes nothing, even leftovers named with the caller's own run id):
#   1 args, persona gate, repo, attached HEAD, no git operation in progress
#   2 baseline: repo matches, head resolves, HEAD equals it
#   3 dirt: every dirty path is listed in the baseline
#   4 task/<slug> absent or equal to the current branch
#   5 own branch names, config and timeout, base dir
#   6 charge the one-per-task arbitration (loop_counter.sh, atomic); spent -> exit 5
#   7 leftover check across runs; any hit -> exit 3
#   8 create the run dir, arm the trap
#   9 worktrees, .vault_link links      10 setup per option      11 outcome
# Record: <vault>/04_Logs/Orchestrator/.arbitration_record.<SAFE_TASK> (--record-file
# overrides). It is keyed by task, never refunded, so a task arbitrates at most once.
#
# Cleanup: finish, abort and prepare from step 8 on remove both worktrees and the arb
# branches on every exit path (EXIT, INT, TERM, HUP), except the winner branch kept after a
# refused landing. The ready exit of prepare (exit 0) leaves the worktrees alive on purpose
# for the build window; finish or abort --run-id closes it, abort --all-runs recovers
# after a crash. abort --all-runs removes every leftover of the slug from any run id and
# any base, found through git's worktree registry, arb branches and run dirs whose state
# matches the slug and toplevel. Other slugs, task/<slug> and the main checkout are never touched.
# Cleanup never runs switch, checkout, reset or stash on the main checkout.
#
# Contract: Tool_Registry.md entry deferred to /graduate.
# Persona Gate: Executioner for prepare and finish (--source-persona, then persona_check.sh);
# none for abort. Telemetry: one best-effort row per subcommand.
#
# Exit codes:
#   0  prepare ready; finish landed; abort done or nothing to remove
#   2  usage, git, IO or scorer error (E2)
#   3  precondition refusal (E3)
#   4  persona (E4)
#   5  arbitration already recorded for this task; leftovers are listed
#   6  NO_WINNER (prepare: both setups failed; finish: no eligible option); nothing lands
#   7  landing refused (finish); winner branch kept and printed
#   129 130 143  HUP INT TERM, after cleanup where a trap is armed
#
# stdout markers:
#   prepare, exit 0 or 6: ARB_RECORD= ARB_RUN_DIR= ARB_BASE= then per option
#     ARB_WORKTREE_<X>= ARB_BRANCH_<X>= ARB_SETUP_<X>=<ran|linked|none|failed:setup_timeout|
#     failed:setup_failed|failed:link_failed>, last line ARB=ready or ARB=NO_WINNER
#   prepare, exit 5: ARB_RECORD=, ARB_LEFTOVER=<item> (0..n), ARB=cap_spent
#   prepare, exit 3 at step 7: ARB_LEFTOVER=<item> (1..n), ARB=leftover
#   finish: the scorer's three lines, then ARB_LANDED=task/<slug> <sha> | ARB_KEPT=<branch>,
#     last line ARB=landed | ARB=NO_WINNER | ARB=land_refused
#   abort: ARB_REMOVED_WORKTREE=<path> / ARB_REMOVED_BRANCH=<branch> lines, then ARB=aborted,
#     or only ARB=nothing_to_abort

set -uo pipefail

ARB_DEFAULT_SETUP_TIMEOUT=300
ARB_SYNCED_PATTERNS='/Mobile Documents/|/Library/CloudStorage/'

unset GIT_LITERAL_PATHSPECS

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib_git_flow.sh"

ARB_CMD=""
SOURCE_PERSONA=""
TASK_PATH=""; TASK=""; SAFE_TASK=""; RUN_ID=""; SAFE_RUN=""; SLUG=""
BASELINE=""; ARB_BASE_ARG=""; ARB_BASE_DIR=""; SETUP_TIMEOUT_FLAG=""; CONFIG_FILE=""
RECORD_FILE=""; ALL_RUNS=0
BRANCH_REC_A=""; BRANCH_REC_B=""; SETUP_A=""; SETUP_B=""; TASK_BRANCH_PRE=0
FIN_REASON=""; LAND_WHY=""; LAND_SHA=""; SETUP_RESULT=""
TAB="$(printf '\t')"
TOP=""; RUN_DIR=""; B0=""; BASE_SHA=""
BR_A=""; BR_B=""; WT_A=none; WT_B=none; KEEP=""
SETUP_CMD=""; SETUP_TIMEOUT=""; LINK_LINES=""
ARB_ARMED=0; ARB_REMOVE=0; ARB_CHILD=""; ARB_VERBOSE=0; ARB_REMOVED=0
START_MS=$(($(date +%s) * 1000))

die() { # <exit> <E-class> <message>
  echo "$2: $3" >&2
  exit "$1"
}

usage() {
  sed -n '/^# Invocation:/,/^# --baseline defaults/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
}

# ---------------------------------------------------------------------------
# Exit handling: telemetry, cleanup, signals
# ---------------------------------------------------------------------------
arb_telemetry() { # <rc>
  local rc="$1" status=success class=null end
  [ -n "$ARB_CMD" ] || return 0
  [ -x "$SCRIPT_DIR/emit_telemetry.sh" ] || return 0
  case "$rc" in
    0|6) ;;
    2) status=error; class=E2 ;;
    3|5|7) status=error; class=E3 ;;
    4) status=error; class=E4 ;;
    *) status=error; class=E2 ;;
  esac
  end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" "worktree_arbiter_$ARB_CMD" "$status" "$((end - START_MS))" "$class" \
    "${SOURCE_PERSONA:-unknown}" "${TASK:-null}" >/dev/null 2>&1 || true
}

arb_on_exit() {
  local rc=$?
  trap - EXIT
  arb_cleanup
  arb_telemetry "$rc"
  exit "$rc"
}

trap arb_on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# ---------------------------------------------------------------------------
# Process-group timeout helper (portable: no timeout/gtimeout binary)
# ---------------------------------------------------------------------------
arb_kill_group() {
  [ -n "$ARB_CHILD" ] || return 0
  local i=0
  kill -TERM -- "-$ARB_CHILD" 2>/dev/null
  while [ "$i" -lt 20 ] && kill -0 -- "-$ARB_CHILD" 2>/dev/null; do
    sleep 0.1
    i=$((i + 1))
  done
  kill -KILL -- "-$ARB_CHILD" 2>/dev/null
  wait "$ARB_CHILD" 2>/dev/null
  ARB_CHILD=""
  return 0
}

# arb_run_with_timeout <secs> <log> <workdir> <cmd...>: 124 on timeout, else the child's status.
arb_run_with_timeout() {
  local secs="$1" log="$2" wd="$3" ticks=0 limit rc expired=0
  shift 3
  limit=$((secs * 10))
  set -m
  ( cd "$wd" && exec "$@" ) >"$log" 2>&1 </dev/null &
  ARB_CHILD=$!
  set +m
  while kill -0 "$ARB_CHILD" 2>/dev/null; do
    if [ "$ticks" -ge "$limit" ]; then expired=1; break; fi
    sleep 0.1
    ticks=$((ticks + 1))
  done
  if [ "$expired" -eq 1 ]; then
    arb_kill_group
    return 124
  fi
  wait "$ARB_CHILD"
  rc=$?
  ARB_CHILD=""
  return "$rc"
}

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------
arb_safe() { printf '%s' "${1//[^A-Za-z0-9._-]/_}"; }

arb_st() { sed -n "s/^$1=//p" "$RUN_DIR/state" 2>/dev/null | head -n 1; }

arb_st_all() { sed -n "s/^$1=//p" "$RUN_DIR/state" 2>/dev/null; }

arb_say_removed() { # <kind> <item>
  ARB_REMOVED=$((ARB_REMOVED + 1))
  [ "$ARB_VERBOSE" -eq 1 ] && printf 'ARB_REMOVED_%s=%s\n' "$1" "$2"
  return 0
}

# arb_synced <path>: 0 when the path sits in a sync-provider tree.
arb_synced() {
  local pats="$ARB_SYNCED_PATTERNS|" pat
  while [ -n "$pats" ]; do
    pat="${pats%%|*}"
    pats="${pats#*|}"
    [ -n "$pat" ] || continue
    case "$1/" in *"$pat"*) return 0 ;; esac
  done
  return 1
}

# arb_canon_lexical <abs path>: canonical form without creating anything.
arb_canon_lexical() {
  local p="$1" rest="" b
  while [ ! -d "$p" ]; do
    b="$(basename "$p")"
    rest="/$b$rest"
    p="$(dirname "$p")"
  done
  printf '%s%s' "$(cd "$p" && pwd -P)" "$rest"
}

arb_inside() { # <path> <dir>: 0 when path equals dir or lies below it
  case "$1" in "$2"|"$2"/*) return 0 ;; esac
  return 1
}

# arb_rm_guarded <path>: rm -rf only for paths below this run's run dir.
arb_rm_guarded() {
  [ -n "$RUN_DIR" ] || return 1
  case "$1" in
    ""|/) return 1 ;;
    */../*|*/..) return 1 ;;
    "$RUN_DIR"/*) rm -rf "$1" ;;
    *) return 1 ;;
  esac
}

# arb_branch_match <refs/heads/...>: 0 for arb/<one segment>/<slug>/a|b of this slug.
arb_branch_match() {
  local r="${1#refs/heads/arb/}" x s seg
  [ "$r" != "$1" ] || return 1
  x="${r##*/}"
  case "$x" in a|b) ;; *) return 1 ;; esac
  r="${r%/*}"
  s="${r##*/}"
  [ "$s" = "$SLUG" ] || return 1
  seg="${r%/*}"
  [ "$seg" != "$r" ] || return 1
  [ -n "$seg" ] || return 1
  case "$seg" in */*) return 1 ;; esac
  return 0
}

# arb_registry: "<path><TAB><ref>" for every linked worktree (the main worktree is skipped).
arb_registry() {
  local line path="" ref="" first=1
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) path="${line#worktree }"; ref="" ;;
      "branch "*) ref="${line#branch }" ;;
      "")
        if [ -n "$path" ]; then
          if [ "$first" -eq 1 ]; then first=0; else printf '%s\t%s\n' "$path" "$ref"; fi
        fi
        path=""; ref="" ;;
    esac
  done < <(git -C "$TOP" worktree list --porcelain 2>/dev/null; echo)
}

arb_run_dir_matches() { # <dir>: state names this slug and this toplevel
  [ -f "$1/state" ] || return 1
  grep -qxF "slug=$SLUG" "$1/state" && grep -qxF "top=$TOP" "$1/state"
}

# arb_leftovers: one item per line (branch, worktree path or run dir), sorted, unique.
arb_leftovers() {
  {
    git -C "$TOP" for-each-ref --format='%(refname)' refs/heads/arb/ 2>/dev/null | while IFS= read -r ref; do
      if arb_branch_match "$ref"; then printf '%s\n' "${ref#refs/heads/}"; fi
    done
    arb_registry | while IFS="$TAB" read -r path ref; do
      if [ -n "$ref" ] && arb_branch_match "$ref"; then printf '%s\n' "$path"; fi
    done
    for d in "$ARB_BASE_DIR"/*__"$SLUG"; do
      [ -d "$d" ] || continue
      if arb_run_dir_matches "$d"; then printf '%s\n' "$d"; fi
    done
  } | LC_ALL=C sort -u
}

arb_print_leftovers() { # prints ARB_LEFTOVER lines for $1 (newline list)
  local item
  while IFS= read -r item; do
    [ -n "$item" ] && printf 'ARB_LEFTOVER=%s\n' "$item"
  done <<EOF
$1
EOF
  return 0
}

arb_remedy() {
  echo "leftover arbitration found; if it is not a live build window, run: worktree_arbiter.sh abort --task-path $TASK_PATH --all-runs" >&2
}

# ---------------------------------------------------------------------------
# Worktree and branch removal
# ---------------------------------------------------------------------------
arb_remove_wt() { # <path>
  local p="$1"
  git -C "$TOP" worktree remove --force --force "$p" >/dev/null 2>&1 || arb_rm_guarded "$p" || true
}

# arb_drop_worktrees: every linked worktree under the run dir or on one of the own branches.
arb_drop_worktrees() {
  local path ref hit
  [ -n "$RUN_DIR" ] || return 0
  while IFS="$TAB" read -r path ref; do
    hit=0
    case "$path" in "$RUN_DIR"/*) hit=1 ;; esac
    [ -n "$ref" ] && { [ "$ref" = "refs/heads/$BR_A" ] || [ "$ref" = "refs/heads/$BR_B" ]; } && hit=1
    [ "$hit" -eq 1 ] || continue
    arb_remove_wt "$path"
    arb_say_removed WORKTREE "$path"
  done < <(arb_registry)
  git -C "$TOP" worktree prune >/dev/null 2>&1 || true
}

arb_delete_branch() { # <branch>
  [ -n "$1" ] || return 0
  if git -C "$TOP" show-ref --verify --quiet "refs/heads/$1"; then
    if git -C "$TOP" branch -D "$1" >/dev/null 2>&1; then
      arb_say_removed BRANCH "$1"
    fi
  fi
  return 0
}

arb_drop_branches() {
  local b
  for b in "$BR_A" "$BR_B"; do
    [ -n "$b" ] || continue
    [ "$b" = "$KEEP" ] && continue
    arb_delete_branch "$b"
  done
}

arb_drop_run_dir() {
  [ -n "$RUN_DIR" ] || return 0
  [ -n "$ARB_BASE_DIR" ] || return 0
  case "$RUN_DIR" in
    "$ARB_BASE_DIR"/*__"$SLUG") [ -d "$RUN_DIR" ] && { rm -rf "$RUN_DIR"; ARB_REMOVED=$((ARB_REMOVED + 1)); } ;;
  esac
  return 0
}

# arb_cleanup: idempotent; runs only once the trap is armed.
arb_cleanup() {
  [ "$ARB_ARMED" -eq 1 ] || return 0
  [ "$ARB_REMOVE" -eq 1 ] || return 0
  ARB_REMOVE=0
  arb_kill_group
  arb_drop_worktrees
  arb_drop_branches
  arb_drop_run_dir
  return 0
}

arb_arm() { ARB_ARMED=1; ARB_REMOVE=1; }

# ---------------------------------------------------------------------------
# Shared setup: repo, names, base dir
# ---------------------------------------------------------------------------
arb_need_value() { [ "$2" -ge 2 ] || die 2 E2 "flag $1 requires a value"; }

arb_resolve_repo() { # <exit code on failure>
  local top
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || die "$1" E"$1" "not inside a git work tree"
  TOP="$(cd "$top" && pwd -P)"
}

arb_resolve_names() {
  TASK="$(basename "$TASK_PATH")"
  TASK="${TASK%.md}"
  SAFE_TASK="$(arb_safe "$TASK")"
  SLUG="$(gf_task_slug "$TASK_PATH")"
  [ -n "$SLUG" ] || die 2 E2 "empty task slug"
  case "$SLUG" in .|..) die 3 E3 "unsafe task slug '$SLUG'" ;; esac
  if [ -n "$RUN_ID" ]; then
    SAFE_RUN="$(arb_safe "$RUN_ID")"
    case "$SAFE_RUN" in .|..) die 3 E3 "unsafe run id '$SAFE_RUN'" ;; esac
    BR_A="arb/$SAFE_RUN/$SLUG/a"
    BR_B="arb/$SAFE_RUN/$SLUG/b"
  fi
}

# arb_resolve_base <create 0|1>: sets ARB_BASE_DIR (canonical) or exits 3.
arb_resolve_base() {
  local b canon_pre
  b="${ARB_BASE_ARG:-${ARB_WORKTREE_BASE:-${TMPDIR:-/tmp}/titan-arbiter}}"
  b="${b%/}"
  case "$b" in /*) ;; *) b="$PWD/$b" ;; esac
  case "$b/" in */../*) die 3 E3 "worktree base must not contain a .. component: $b" ;; esac
  if arb_synced "$b"; then die 3 E3 "worktree base is in a sync-provider path: $b"; fi
  canon_pre="$(arb_canon_lexical "$b")"
  if arb_synced "$canon_pre"; then die 3 E3 "worktree base is in a sync-provider path: $canon_pre"; fi
  if arb_inside "$canon_pre" "$TOP"; then die 3 E3 "worktree base is inside the repo: $canon_pre"; fi
  if arb_inside "$canon_pre" "$VAULT_DIR"; then die 3 E3 "worktree base is inside the vault: $canon_pre"; fi
  if [ "$1" -eq 1 ]; then
    mkdir -p "$b" 2>/dev/null || die 2 E2 "cannot create worktree base $b"
    ARB_BASE_DIR="$(cd "$b" && pwd -P)"
    if arb_synced "$ARB_BASE_DIR"; then die 3 E3 "worktree base is in a sync-provider path: $ARB_BASE_DIR"; fi
    if arb_inside "$ARB_BASE_DIR" "$TOP"; then die 3 E3 "worktree base is inside the repo: $ARB_BASE_DIR"; fi
    if arb_inside "$ARB_BASE_DIR" "$VAULT_DIR"; then die 3 E3 "worktree base is inside the vault: $ARB_BASE_DIR"; fi
  else
    ARB_BASE_DIR="$canon_pre"
  fi
  RUN_DIR="$ARB_BASE_DIR/${SAFE_RUN}__$SLUG"
}

arb_persona_gate() {
  [ "$SOURCE_PERSONA" = "Executioner" ] || die 4 E4 "source_persona must be 'Executioner'; got '$SOURCE_PERSONA'"
  "$SCRIPT_DIR/persona_check.sh" Executioner >/dev/null || die 4 E4 "worktree_arbiter requires Executioner persona; persona_check failed"
}

arb_no_git_op() { # exit 3 when a git operation is in progress in $TOP
  local ref gp
  for ref in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
    if git -C "$TOP" rev-parse -q --verify "$ref" >/dev/null 2>&1; then
      die 3 E3 "$ref present: another git operation is in progress"
    fi
  done
  for gp in rebase-merge rebase-apply sequencer; do
    if [ -e "$(git -C "$TOP" rev-parse --git-path "$gp")" ]; then
      die 3 E3 "$gp present: another git operation is in progress"
    fi
  done
}

# ---------------------------------------------------------------------------
# prepare: config, baseline, dirt
# ---------------------------------------------------------------------------
arb_valid_relpath() { # <path>
  local p="$1"
  [ -n "$p" ] || return 1
  case "$p" in /*) return 1 ;; esac
  case "/$p/" in */../*) return 1 ;; esac
  case "$p" in .git*|.vault_link*) return 1 ;; esac
  return 0
}

arb_parse_config() {
  local text line re_setup re_to re_link n_setup=0 n_to=0 rest lock cfg_to="" path
  re_setup='^- Worktree setup: `([^`]+)`[[:space:]]*$'
  re_to='^- Worktree setup timeout: ([1-9][0-9]*)[[:space:]]*$'
  re_link='^- Worktree link: `([^`]+)` when identical:( `[^`]+`)+[[:space:]]*$'
  if [ -n "$CONFIG_FILE" ]; then
    [ -f "$CONFIG_FILE" ] || die 3 E3 "config file not found: $CONFIG_FILE"
    text="$(cat "$CONFIG_FILE")"
  else
    text="$(git -C "$TOP" show "$BASE_SHA:CLAUDE.md" 2>/dev/null)" || text=""
  fi
  text="$(printf '%s\n' "$text" | awk '
    /^## Build & run[[:space:]]*$/ { insec = 1; next }
    insec && /^## / { exit }
    insec { print }
  ')"
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in "- Worktree "*) ;; *) continue ;; esac
    if [[ "$line" =~ $re_setup ]]; then
      n_setup=$((n_setup + 1))
      [ "$n_setup" -le 1 ] || die 3 E3 "duplicate worktree setup line: $line"
      SETUP_CMD="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ $re_to ]]; then
      n_to=$((n_to + 1))
      [ "$n_to" -le 1 ] || die 3 E3 "duplicate worktree setup timeout line: $line"
      cfg_to="${BASH_REMATCH[1]}"
      [ "${#cfg_to}" -le 5 ] && [ "$cfg_to" -le 86400 ] || die 3 E3 "worktree setup timeout out of range 1..86400: $line"
    elif [[ "$line" =~ $re_link ]]; then
      path="${BASH_REMATCH[1]}"
      arb_valid_relpath "$path" || die 3 E3 "invalid worktree link path: $line"
      rest="${line#*when identical:}"
      while [ -n "$rest" ]; do
        rest="${rest#*\`}"
        [ -n "$rest" ] || break
        lock="${rest%%\`*}"
        rest="${rest#*\`}"
        arb_valid_relpath "$lock" || die 3 E3 "invalid worktree link lockfile: $line"
        LINK_LINES="$LINK_LINES$path$TAB$lock
"
      done
    else
      die 3 E3 "unrecognised worktree config line: $line"
    fi
  done <<EOF
$text
EOF
  if [ -n "$SETUP_TIMEOUT_FLAG" ]; then SETUP_TIMEOUT="$SETUP_TIMEOUT_FLAG"
  elif [ -n "$cfg_to" ]; then SETUP_TIMEOUT="$cfg_to"
  else SETUP_TIMEOUT="$ARB_DEFAULT_SETUP_TIMEOUT"
  fi
}

arb_check_baseline() {
  local h repo
  [ -f "$BASELINE" ] || die 3 E3 "baseline not found: $BASELINE"
  repo="$(sed -n 's/^repo: //p' "$BASELINE" | head -n 1)"
  [ "$repo" = "$TOP" ] || die 3 E3 "baseline repo '$repo' is not this repo '$TOP'"
  h="$(sed -n 's/^head: //p' "$BASELINE" | head -n 1)"
  [ -n "$h" ] || die 3 E3 "baseline has no head: line"
  BASE_SHA="$(git -C "$TOP" rev-parse --verify -q "$h^{commit}" 2>/dev/null)" || die 3 E3 "baseline head does not resolve: $h"
  [ "$(git -C "$TOP" rev-parse HEAD)" = "$BASE_SHA" ] || die 3 E3 "main checkout moved since dispatch (HEAD is not the baseline head)"
}

arb_check_dirt() {
  local ent p next_is_origin=0
  while IFS= read -r -d '' ent; do
    if [ "$next_is_origin" -eq 1 ]; then
      p="$ent"; next_is_origin=0
    else
      p="${ent:3}"
      case "${ent:0:2}" in *R*|*C*) next_is_origin=1 ;; esac
    fi
    case "$p" in *$'\n'*|*$'\r'*) die 3 E3 "dirty path contains a newline or carriage return; refusing" ;; esac
    grep -qxF -- "dirty: $p" "$BASELINE" \
      || die 3 E3 "task-owned changes present in the main checkout ($p); roll them back first (task_rollback.sh)"
  done < <(git -C "$TOP" --no-optional-locks status --porcelain=v1 -z --untracked-files=all 2>/dev/null)
}

arb_check_names() {
  local p="arb"
  git check-ref-format --branch "$BR_A" >/dev/null 2>&1 || die 3 E3 "invalid branch name: $BR_A"
  git check-ref-format --branch "$BR_B" >/dev/null 2>&1 || die 3 E3 "invalid branch name: $BR_B"
  for p in arb "arb/$SAFE_RUN" "arb/$SAFE_RUN/$SLUG"; do
    if git -C "$TOP" show-ref --verify --quiet "refs/heads/$p"; then
      die 3 E3 "branch '$p' exists and blocks '$BR_A' (ref name conflict)"
    fi
  done
}

arb_check_task_branch() {
  local tb="task/$SLUG"
  TASK_BRANCH_PRE=0
  if git -C "$TOP" show-ref --verify --quiet "refs/heads/$tb"; then
    [ "$B0" = "$tb" ] || die 3 E3 "$tb already exists and is not the current branch"
    TASK_BRANCH_PRE=1
  fi
}

# ---------------------------------------------------------------------------
# prepare: worktrees and setup
# ---------------------------------------------------------------------------
arb_wt_of() { case "$1" in a) printf '%s' "$WT_A" ;; b) printf '%s' "$WT_B" ;; esac; }
arb_br_of() { case "$1" in a) printf '%s' "$BR_A" ;; b) printf '%s' "$BR_B" ;; esac; }
arb_set_wt() { case "$1" in a) WT_A="$2" ;; b) WT_B="$2" ;; esac; }

arb_make_worktree() { # <x>
  local x="$1" wt br resolved
  wt="$RUN_DIR/$x"
  br="$(arb_br_of "$x")"
  git -C "$TOP" -c core.hooksPath="$RUN_DIR/.nohooks" worktree add -q -b "$br" "$wt" "$BASE_SHA" >/dev/null 2>&1 \
    || die 2 E2 "git worktree add failed for $br"
  if [ ! -e "$wt/.vault_link" ] && [ ! -L "$wt/.vault_link" ]; then
    ln -s "$VAULT_DIR" "$wt/.vault_link" || die 2 E2 "cannot link .vault_link into $wt"
  else
    resolved="$(cd "$wt/.vault_link" 2>/dev/null && pwd -P)" || die 2 E2 "$wt/.vault_link does not resolve"
    [ "$resolved" = "$VAULT_DIR" ] || die 2 E2 "$wt/.vault_link points at $resolved, not the vault"
  fi
  [ -f "$wt/.vault_link/.scripts/run_gateway.sh" ] || die 2 E2 "gateway runner not reachable from $wt"
  arb_set_wt "$x" "$wt"
}

# arb_link_mode_ok <wt>: 0 when link lines exist and every one qualifies.
arb_link_mode_ok() {
  local wt="$1" path lock any=0
  [ -n "$LINK_LINES" ] || return 1
  while IFS="$TAB" read -r path lock; do
    [ -n "$path" ] || continue
    any=1
    [ -e "$TOP/$path" ] || return 1
    [ ! -e "$wt/$path" ] && [ ! -L "$wt/$path" ] || return 1
    [ -f "$TOP/$lock" ] && [ -f "$wt/$lock" ] || return 1
    cmp -s "$TOP/$lock" "$wt/$lock" || return 1
  done <<EOF
$LINK_LINES
EOF
  [ "$any" -eq 1 ]
}

# arb_do_links <wt>: creates the symlinks; 0 ok, 1 failure.
arb_do_links() {
  local wt="$1" path lock done_paths="
"
  while IFS="$TAB" read -r path lock; do
    [ -n "$path" ] || continue
    case "$done_paths" in *"
$path
"*) continue ;; esac
    done_paths="$done_paths$path
"
    mkdir -p "$(dirname "$wt/$path")" 2>/dev/null || return 1
    ln -s "$TOP/$path" "$wt/$path" 2>/dev/null || return 1
  done <<EOF
$LINK_LINES
EOF
  return 0
}


# arb_setup_option <x>: sets SETUP_RESULT. Runs in the main shell so the signal trap can
# reach the active child group.
arb_setup_option() {
  local x="$1" wt rc=0 log
  wt="$(arb_wt_of "$x")"
  log="$RUN_DIR/setup_$x.log"
  if arb_link_mode_ok "$wt"; then
    if arb_do_links "$wt"; then SETUP_RESULT=linked; else SETUP_RESULT="failed:link_failed"; fi
    return 0
  fi
  if [ -z "$SETUP_CMD" ]; then
    SETUP_RESULT=none
    return 0
  fi
  export ARB_OPTION="$x" ARB_WORKTREE="$wt" ARB_MAIN_CHECKOUT="$TOP"
  arb_run_with_timeout "$SETUP_TIMEOUT" "$log" "$wt" bash -c "$SETUP_CMD" || rc=$?
  unset ARB_OPTION ARB_WORKTREE ARB_MAIN_CHECKOUT
  case "$rc" in
    0) SETUP_RESULT=ran ;;
    124) SETUP_RESULT="failed:setup_timeout" ;;
    *)
      SETUP_RESULT="failed:setup_failed"
      tail -n 20 "$log" >&2 2>/dev/null
      ;;
  esac
  return 0
}

arb_drop_option() { # <x>: remove one option's worktree and branch at once
  local x="$1" wt
  wt="$(arb_wt_of "$x")"
  [ "$wt" = none ] || arb_remove_wt "$wt"
  git -C "$TOP" worktree prune >/dev/null 2>&1 || true
  arb_delete_branch "$(arb_br_of "$x")"
  arb_set_wt "$x" none
}

arb_write_state() {
  local tmp x paths path res
  tmp="$(mktemp "$RUN_DIR/.state.XXXXXX")" || die 2 E2 "cannot create state temp file"
  paths="$(printf '%s' "$LINK_LINES" | cut -f1 | sort -u)"
  {
    echo "task_path=$TASK_PATH"
    echo "task=$TASK"
    echo "run_id=$RUN_ID"
    echo "slug=$SLUG"
    echo "top=$TOP"
    echo "base=$BASE_SHA"
    echo "main_branch=$B0"
    echo "task_branch_preexisting=$TASK_BRANCH_PRE"
    echo "wt_a=$WT_A"
    echo "wt_b=$WT_B"
    echo "branch_a=$BRANCH_REC_A"
    echo "branch_b=$BRANCH_REC_B"
    echo "setup_a=$SETUP_A"
    echo "setup_b=$SETUP_B"
    for x in a b; do
      case "$x" in a) res="$SETUP_A" ;; b) res="$SETUP_B" ;; esac
      [ "$res" = linked ] || continue
      while IFS= read -r path; do
        [ -n "$path" ] && echo "link_$x=$path"
      done <<EOF
$paths
EOF
    done
  } > "$tmp" || die 2 E2 "cannot write state"
  mv -f "$tmp" "$RUN_DIR/state" || die 2 E2 "cannot publish state"
}

arb_prepare_lines() { # <final marker>
  echo "ARB_RECORD=$RECORD_FILE"
  echo "ARB_RUN_DIR=$RUN_DIR"
  echo "ARB_BASE=$BASE_SHA"
  echo "ARB_WORKTREE_A=$WT_A"
  echo "ARB_BRANCH_A=$BRANCH_REC_A"
  echo "ARB_SETUP_A=$SETUP_A"
  echo "ARB_WORKTREE_B=$WT_B"
  echo "ARB_BRANCH_B=$BRANCH_REC_B"
  echo "ARB_SETUP_B=$SETUP_B"
  echo "$1"
}

cmd_prepare() {
  local out rc leftovers x
  # 1
  arb_persona_gate
  [ -n "$TASK_PATH" ] && [ -n "$RUN_ID" ] || die 2 E2 "--task-path and --run-id are required"
  case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
  [ -f "$TASK_PATH" ] || die 3 E3 "task file not found: $TASK_PATH"
  arb_resolve_repo 3
  B0="$(git -C "$TOP" symbolic-ref -q --short HEAD 2>/dev/null)" || die 3 E3 "HEAD is detached"
  arb_no_git_op
  arb_resolve_names
  # 2
  [ -n "$BASELINE" ] || BASELINE="$VAULT_DIR/04_Logs/Orchestrator/Baselines/$SAFE_RUN/$SAFE_TASK.baseline"
  arb_check_baseline
  # 3
  arb_check_dirt
  # 4
  arb_check_task_branch
  # 5
  arb_check_names
  arb_parse_config
  arb_resolve_base 1
  [ -n "$RECORD_FILE" ] || RECORD_FILE="$VAULT_DIR/04_Logs/Orchestrator/.arbitration_record.$SAFE_TASK"
  # 6
  rc=0
  out="$("$SCRIPT_DIR/loop_counter.sh" --task "$TASK" --run-id "$RUN_ID" --loop arbitration --max 1 --state-file "$RECORD_FILE" 2>&1)" || rc=$?
  case "$rc" in
    0) ;;
    3)
      leftovers="$(arb_leftovers)"
      echo "ARB_RECORD=$RECORD_FILE"
      arb_print_leftovers "$leftovers"
      [ -z "$leftovers" ] || arb_remedy
      echo "ARB=cap_spent"
      exit 5 ;;
    *) die 2 E2 "arbitration record error: $out" ;;
  esac
  # 7
  leftovers="$(arb_leftovers)"
  if [ -n "$leftovers" ]; then
    arb_print_leftovers "$leftovers"
    arb_remedy
    echo "ARB=leftover"
    exit 3
  fi
  # 8
  mkdir "$RUN_DIR" 2>/dev/null || die 2 E2 "cannot create run dir $RUN_DIR"
  arb_arm
  mkdir "$RUN_DIR/.nohooks" || die 2 E2 "cannot create hooks dir"
  # 9
  for x in a b; do arb_make_worktree "$x"; done
  # 10
  for x in a b; do
    arb_setup_option "$x"
    case "$x" in a) SETUP_A="$SETUP_RESULT" ;; b) SETUP_B="$SETUP_RESULT" ;; esac
    case "$SETUP_RESULT" in failed:*) arb_drop_option "$x" ;; esac
  done
  BRANCH_REC_A="$BR_A"; [ "$WT_A" != none ] || BRANCH_REC_A=none
  BRANCH_REC_B="$BR_B"; [ "$WT_B" != none ] || BRANCH_REC_B=none
  # 11
  if [ "$WT_A" = none ] && [ "$WT_B" = none ]; then
    arb_prepare_lines "ARB=NO_WINNER"
    exit 6
  fi
  arb_write_state
  ARB_REMOVE=0
  arb_prepare_lines "ARB=ready"
  exit 0
}

# ---------------------------------------------------------------------------
# finish
# ---------------------------------------------------------------------------
# arb_commit_option <x> <wt>: commits builder leftovers; 1 with FIN_REASON on failure.
arb_commit_option() {
  local x="$1" wt="$2" br cur link links
  br="$(arb_br_of "$x")"
  cur="$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)" || cur=""
  if [ "$cur" != "$br" ]; then FIN_REASON="branch_moved"; return 1; fi
  links=".vault_link
$(arb_st_all "link_$x")"
  set -- add -A -- .
  while IFS= read -r link; do
    [ -n "$link" ] || continue
    # git refuses an exclude pathspec that names a path its ignore rules already skip
    git -C "$wt" check-ignore -q -- "$link" 2>/dev/null && continue
    set -- "$@" ":(exclude,literal)$link"
  done <<EOF
$links
EOF
  git -C "$wt" "$@" >/dev/null 2>&1 || { FIN_REASON="commit_failed"; return 1; }
  if git -C "$wt" diff --cached --quiet 2>/dev/null; then return 0; fi
  set -- commit -q --no-verify -m "arbiter: option $x build output"
  if [ -z "$(git -C "$wt" config user.email 2>/dev/null)" ]; then
    set -- -c user.name=worktree_arbiter -c user.email=worktree_arbiter@localhost "$@"
  fi
  git -C "$wt" "$@" >/dev/null 2>&1 || { FIN_REASON="commit_failed"; return 1; }
  return 0
}

# arb_land <winner>: 0 landed (LAND_SHA set), 1 refused (LAND_WHY set).
arb_land() {
  local w="$1" br tip cur r tb="task/$SLUG"
  br="$(arb_br_of "$w")"
  tip="$(git -C "$TOP" rev-parse --verify -q "refs/heads/$br^{commit}")" || { LAND_WHY="winner_branch_missing"; return 1; }
  cur="$(git -C "$TOP" symbolic-ref -q --short HEAD 2>/dev/null)" || cur=""
  if [ "$cur" != "$B0" ] || [ "$(git -C "$TOP" rev-parse HEAD)" != "$BASE_SHA" ]; then LAND_WHY="main_moved"; return 1; fi
  for r in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
    if git -C "$TOP" rev-parse -q --verify "$r" >/dev/null 2>&1; then LAND_WHY="main_moved"; return 1; fi
  done
  for r in rebase-merge rebase-apply sequencer; do
    if [ -e "$(git -C "$TOP" rev-parse --git-path "$r")" ]; then LAND_WHY="main_moved"; return 1; fi
  done
  git -C "$TOP" merge-base --is-ancestor "$BASE_SHA" "$tip" 2>/dev/null || { LAND_WHY="main_moved"; return 1; }
  if [ "$B0" = "$tb" ]; then
    git -C "$TOP" merge --ff-only -q "$tip" >/dev/null 2>&1 || { LAND_WHY="ff_refused"; return 1; }
  else
    if git -C "$TOP" show-ref --verify --quiet "refs/heads/$tb"; then LAND_WHY="task_branch_appeared"; return 1; fi
    if ! git -C "$TOP" switch -q --no-track -c "$tb" "$tip" >/dev/null 2>&1; then
      # switch returns a failing post-checkout hook's status after it has already switched
      if [ "$(git -C "$TOP" symbolic-ref -q --short HEAD 2>/dev/null)" = "$tb" ] && [ "$(git -C "$TOP" rev-parse HEAD 2>/dev/null)" = "$tip" ]; then
        echo "git switch reported non-zero but $tb is checked out at the winner tip; treating the landing as done" >&2
      else
        LAND_WHY="switch_refused"
        if git -C "$TOP" show-ref --verify --quiet "refs/heads/$tb"; then
          git -C "$TOP" branch -D "$tb" >/dev/null 2>&1
        fi
        return 1
      fi
    fi
  fi
  LAND_SHA="$(git -C "$TOP" rev-parse HEAD)"
  return 0
}

cmd_finish() {
  local x wt_x st reason score_out score_rc w
  arb_persona_gate
  [ -n "$TASK_PATH" ] && [ -n "$RUN_ID" ] || die 2 E2 "--task-path and --run-id are required"
  case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
  arb_resolve_repo 3
  arb_resolve_names
  arb_resolve_base 0
  [ -f "$RUN_DIR/state" ] || die 3 E3 "no arbitration state for run $RUN_ID of $SLUG (expected $RUN_DIR/state)"
  [ "$(arb_st top)" = "$TOP" ] || die 3 E3 "arbitration state belongs to another repo"
  BASE_SHA="$(arb_st base)"
  B0="$(arb_st main_branch)"
  arb_arm
  set --
  for x in a b; do
    wt_x="$(arb_st "wt_$x")"
    st="$(arb_st "setup_$x")"
    reason=""
    if [ -z "$wt_x" ] || [ "$wt_x" = none ]; then
      reason="${st#failed:}"
      [ "$reason" != "$st" ] || reason="setup_failed"
    else
      FIN_REASON=""
      arb_commit_option "$x" "$wt_x" || reason="$FIN_REASON"
    fi
    if [ -n "$reason" ]; then
      set -- "$@" --failed "$x" "$reason"
    else
      set -- "$@" --option "$x" "$wt_x"
    fi
  done
  score_rc=0
  score_out="$("$SCRIPT_DIR/arbiter_score.sh" --task-path "$TASK_PATH" --base "$BASE_SHA" --orchestrator-mode "$@")" || score_rc=$?
  case "$score_rc" in 0|6) ;; *) die 2 E2 "arbiter_score.sh failed with exit $score_rc" ;; esac
  printf '%s\n' "$score_out"
  w="$(printf '%s\n' "$score_out" | sed -n 's/^WINNER=\([ab]\)$/\1/p' | head -n 1)"
  arb_drop_worktrees
  if [ -z "$w" ]; then
    arb_drop_branches
    echo "ARB=NO_WINNER"
    exit 6
  fi
  if arb_land "$w"; then
    arb_drop_branches
    echo "ARB_LANDED=task/$SLUG $LAND_SHA"
    echo "ARB=landed"
    exit 0
  fi
  KEEP="$(arb_br_of "$w")"
  arb_drop_branches
  echo "landing refused: $LAND_WHY" >&2
  echo "ARB_KEPT=$KEEP"
  echo "ARB=land_refused"
  exit 7
}

# ---------------------------------------------------------------------------
# abort
# ---------------------------------------------------------------------------
cmd_abort_run() {
  arb_arm
  arb_drop_worktrees
  arb_drop_branches
  arb_drop_run_dir
  ARB_REMOVE=0
}

cmd_abort_all() {
  local path ref parents="" d p branches
  while IFS="$TAB" read -r path ref; do
    [ -n "$ref" ] && arb_branch_match "$ref" || continue
    git -C "$TOP" worktree remove --force --force "$path" >/dev/null 2>&1
    if [ ! -e "$path" ]; then
      arb_say_removed WORKTREE "$path"
      parents="$parents$(dirname "$path")
"
    else
      echo "could not remove worktree $path" >&2
    fi
  done < <(arb_registry)
  git -C "$TOP" worktree prune >/dev/null 2>&1 || true
  branches="$(git -C "$TOP" for-each-ref --format='%(refname)' refs/heads/arb/ 2>/dev/null)"
  while IFS= read -r ref; do
    [ -n "$ref" ] && arb_branch_match "$ref" && arb_delete_branch "${ref#refs/heads/}"
  done <<EOF
$branches
EOF
  for d in "$ARB_BASE_DIR"/*__"$SLUG"; do
    [ -d "$d" ] || continue
    if arb_run_dir_matches "$d"; then rm -rf "$d"; ARB_REMOVED=$((ARB_REMOVED + 1)); fi
  done
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$(basename "$p")" in *__"$SLUG") ;; *) continue ;; esac
    if [ -d "$p" ] && arb_run_dir_matches "$p"; then rm -rf "$p"; ARB_REMOVED=$((ARB_REMOVED + 1)); fi
  done <<EOF
$parents
EOF
  git -C "$TOP" worktree prune >/dev/null 2>&1 || true
}

cmd_abort() {
  [ -n "$TASK_PATH" ] || die 2 E2 "--task-path is required"
  if [ "$ALL_RUNS" -eq 1 ] && [ -n "$RUN_ID" ]; then die 2 E2 "give exactly one of --run-id and --all-runs"; fi
  if [ "$ALL_RUNS" -eq 0 ] && [ -z "$RUN_ID" ]; then die 2 E2 "give exactly one of --run-id and --all-runs"; fi
  case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
  arb_resolve_repo 2
  arb_resolve_names
  arb_resolve_base 0
  ARB_VERBOSE=1
  if [ "$ALL_RUNS" -eq 1 ]; then
    cmd_abort_all
  else
    cmd_abort_run
  fi
  if [ "$ARB_REMOVED" -eq 0 ]; then
    echo "ARB=nothing_to_abort"
  else
    echo "ARB=aborted"
  fi
  exit 0
}

# ---------------------------------------------------------------------------
# Argument parsing and dispatch
# ---------------------------------------------------------------------------
[ $# -ge 1 ] || { usage; die 2 E2 "missing subcommand (prepare | finish | abort)"; }
case "$1" in
  -h|--help) usage; exit 0 ;;
  prepare|finish|abort) ARB_CMD="$1"; shift ;;
  *) usage; die 2 E2 "unknown subcommand: $1" ;;
esac

while [ $# -gt 0 ]; do
  case "$1" in
    --task-path)      arb_need_value "$1" $#; TASK_PATH="$2"; shift 2 ;;
    --run-id)         arb_need_value "$1" $#; RUN_ID="$2"; shift 2 ;;
    --source-persona) arb_need_value "$1" $#; SOURCE_PERSONA="$2"; shift 2 ;;
    --baseline)       arb_need_value "$1" $#; BASELINE="$2"; shift 2 ;;
    --worktree-base)  arb_need_value "$1" $#; ARB_BASE_ARG="$2"; shift 2 ;;
    --setup-timeout)  arb_need_value "$1" $#; SETUP_TIMEOUT_FLAG="$2"; shift 2 ;;
    --config)         arb_need_value "$1" $#; CONFIG_FILE="$2"; shift 2 ;;
    --record-file)    arb_need_value "$1" $#; RECORD_FILE="$2"; shift 2 ;;
    --all-runs)       ALL_RUNS=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *) die 2 E2 "unknown arg: $1" ;;
  esac
done

if [ -n "$SETUP_TIMEOUT_FLAG" ]; then
  case "$SETUP_TIMEOUT_FLAG" in
    *[!0-9]*|0*) die 2 E2 "--setup-timeout must be a positive integer" ;;
  esac
  { [ "${#SETUP_TIMEOUT_FLAG}" -le 5 ] && [ "$SETUP_TIMEOUT_FLAG" -le 86400 ]; } || die 2 E2 "--setup-timeout out of range 1..86400"
fi

case "$ARB_CMD" in
  prepare) cmd_prepare ;;
  finish)  cmd_finish ;;
  abort)   cmd_abort ;;
esac
