#!/usr/bin/env bash
# arbiter_score.sh
#
# Objective scorer for the T4 worktree arbiter. Given two competing builds (two git
# worktrees cut from the task's dispatch baseline), it runs the Verification Gateway in
# each viable worktree, one after the other, and ranks the options:
#   1. gateway exit code (only a green gateway makes an option eligible),
#   2. number of changed files outside the spec's Files touched list (fewer wins),
#   3. diff lines, added plus deleted (fewer wins),
#   then a tie goes to option A (ARB_TIE_WINNER).
# A red or failed option never wins; with no eligible option the verdict is NO_WINNER.
#
# Invocation:
#   arbiter_score.sh --task-path <abs> --base <sha> <A-spec> <B-spec>
#                    [--spec-files <file>] [--gateway-runner <exe>] [--orchestrator-mode]
#   Each option spec is `--option <a|b> <worktree dir>` or `--failed <a|b> <reason>`.
#   Each of a and b must appear exactly once. A reason matches ^[a-z_]+$.
#   --spec-files: one repo-relative path per line; replaces extraction from the task file.
#   Default extraction: the task's `## Spec` section, its `Files touched` block (heading
#   level 2 to 4), every line holding [NEW], [EDIT] or [DELETE]; the path is the first
#   backtick span. Absolute paths and paths under .vault_link/ are dropped.
#   --gateway-runner: executable run inside each worktree; default
#   ./.vault_link/.scripts/run_gateway.sh resolved inside that worktree.
#   Runner call: <runner> --task-path <abs> --source-persona Executioner [--orchestrator-mode]
#
# stdout (exactly three lines; diagnostics go to stderr):
#   OPTION=<a|b> status=<ok|failed> reason=<token|-> gateway_exit=<n|-> out_of_spec=<n|->
#       diff_lines=<n|-> changed_files=<n|-> head=<sha|->        (one line per option, a then b)
#   WINNER=<a|b>   or   NO_WINNER
#
# Failure reasons: no_change, off_base, runner_missing, gateway_error, gateway_failed, or
# the token given with --failed. No change and off base are decided before the gateway runs.
#
# Contract: Tool_Registry.md entry deferred to /graduate.
# Persona Gate: none (the gateway runner has its own). Telemetry: none.
# Read-only on the repo and the vault, apart from what the gateway runner does.
#
# Exit codes:
#   0  last line is WINNER=<a|b>
#   6  last line is NO_WINNER
#   2  usage error, a dir that is not its own git toplevel, a base that does not resolve,
#      or an explicit --gateway-runner that is not executable (E2)

set -uo pipefail

ARB_TIE_WINNER=a

die2() { echo "E2: $1" >&2; exit 2; }

usage() {
  echo "Usage: $(basename "$0") --task-path <abs> --base <sha> (--option <a|b> <dir> | --failed <a|b> <reason>) x2 [--spec-files <file>] [--gateway-runner <exe>] [--orchestrator-mode]"
}

TASK_PATH=""; BASE=""; SPEC_FILES=""; RUNNER=""; ORCH=0
KIND_a=""; KIND_b=""; ARG_a=""; ARG_b=""

set_option() { # <kind> <a|b> <arg>
  case "$2" in
    a) [ -z "$KIND_a" ] || die2 "option a given twice"; KIND_a="$1"; ARG_a="$3" ;;
    b) [ -z "$KIND_b" ] || die2 "option b given twice"; KIND_b="$1"; ARG_b="$3" ;;
    *) die2 "option name must be a or b, got '$2'" ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --task-path)  [ $# -ge 2 ] || die2 "--task-path needs a value"; TASK_PATH="$2"; shift 2 ;;
    --base)       [ $# -ge 2 ] || die2 "--base needs a value"; BASE="$2"; shift 2 ;;
    --spec-files) [ $# -ge 2 ] || die2 "--spec-files needs a value"; SPEC_FILES="$2"; shift 2 ;;
    --gateway-runner) [ $# -ge 2 ] || die2 "--gateway-runner needs a value"; RUNNER="$2"; shift 2 ;;
    --orchestrator-mode) ORCH=1; shift ;;
    --option) [ $# -ge 3 ] || die2 "--option needs <a|b> <dir>"; set_option dir "$2" "$3"; shift 3 ;;
    --failed)
      [ $# -ge 3 ] || die2 "--failed needs <a|b> <reason>"
      case "$3" in *[!a-z_]*|"") die2 "--failed reason must match ^[a-z_]+\$: '$3'" ;; esac
      set_option failed "$2" "$3"; shift 3 ;;
    *) usage >&2; die2 "unknown arg: $1" ;;
  esac
done

[ -n "$TASK_PATH" ] || die2 "--task-path is required"
[ -n "$BASE" ] || die2 "--base is required"
[ -n "$KIND_a" ] && [ -n "$KIND_b" ] || die2 "each of a and b must be given exactly once"
case "$BASE" in *[!0-9a-fA-F]*) die2 "--base must be a hex sha: '$BASE'" ;; esac
case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
if [ -n "$SPEC_FILES" ]; then
  [ -f "$SPEC_FILES" ] || die2 "--spec-files not found: $SPEC_FILES"
  case "$SPEC_FILES" in /*) ;; *) SPEC_FILES="$PWD/$SPEC_FILES" ;; esac
fi
if [ -n "$RUNNER" ]; then
  case "$RUNNER" in /*) ;; *) RUNNER="$PWD/$RUNNER" ;; esac
  [ -f "$RUNNER" ] && [ -x "$RUNNER" ] || die2 "--gateway-runner is not an executable file: $RUNNER"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/arbiter_score.XXXXXX")" || die2 "cannot create temp dir"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

# ---------------------------------------------------------------------------
# Spec file list
# ---------------------------------------------------------------------------
extract_spec_list() { # <task file> -> repo-relative paths on stdout
  awk '
    function is_fence(line) { return line ~ /^[[:space:]]*(```|~~~)/ }
    { if (is_fence($0)) fenced = !fenced }
    !fenced && !is_fence($0) && /^##[[:space:]]/ {
      if ($0 ~ /Spec[[:space:]]*$/ || $0 ~ /^##[[:space:]]+Spec:/) { insec = 1; inblk = 0; next }
      if (insec) { insec = 0; inblk = 0 }
    }
    !insec { next }
    !fenced && !is_fence($0) && /^#+[[:space:]]/ {
      match($0, /^#+/); lvl = RLENGTH
      if (inblk && lvl <= blvl) { inblk = 0; done = 1; next }
      if (!done && !inblk && lvl >= 2 && lvl <= 4 && $0 ~ /^#+[[:space:]]+[Ff]iles [Tt]ouched/) {
        inblk = 1; blvl = lvl; next
      }
    }
    inblk && ($0 ~ /\[NEW\]/ || $0 ~ /\[EDIT\]/ || $0 ~ /\[DELETE\]/) {
      s = $0
      i = index(s, "`")
      if (i == 0) next
      s = substr(s, i + 1)
      j = index(s, "`")
      if (j == 0) next
      p = substr(s, 1, j - 1)
      sub(/^\.\//, "", p)
      if (p == "" || substr(p, 1, 1) == "/" || index(p, ".vault_link/") == 1) next
      print p
    }
  ' "$1"
}

SPEC_LIST="$WORK/spec_list"
if [ -n "$SPEC_FILES" ]; then
  cp "$SPEC_FILES" "$SPEC_LIST" || die2 "cannot read --spec-files"
else
  : > "$SPEC_LIST"
  [ -f "$TASK_PATH" ] && extract_spec_list "$TASK_PATH" > "$SPEC_LIST"
fi

# ---------------------------------------------------------------------------
# Per-option scoring
# ---------------------------------------------------------------------------
# Result variables per option x: ST_x RE_x GX_x OS_x DL_x CF_x HD_x
init_failed() { # <x> <reason>
  eval "ST_$1=failed; RE_$1=\"$2\"; GX_$1=-; OS_$1=-; DL_$1=-; CF_$1=-; HD_$1=-"
}

set_result() { # <x> <status> <reason> <gw> <oos> <dl> <cf> <head>
  eval "ST_$1=\"$2\"; RE_$1=\"$3\"; GX_$1=\"$4\"; OS_$1=\"$5\"; DL_$1=\"$6\"; CF_$1=\"$7\"; HD_$1=\"$8\""
}

resolve_dir() { # <x> <dir>: prints the canonical dir, exits 2 unless it is its own toplevel
  local x="$1" d="$2" top
  [ -d "$d" ] || die2 "option $x: not a directory: $d"
  d="$(cd "$d" && pwd -P)" || die2 "option $x: cannot enter $2"
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || die2 "option $x: not a git work tree: $d"
  top="$(cd "$top" && pwd -P)"
  [ "$top" = "$d" ] || die2 "option $x: dir is not its own git toplevel: $d"
  git -C "$d" rev-parse --verify -q "$BASE^{commit}" >/dev/null 2>&1 || die2 "base does not resolve in $d: $BASE"
  printf '%s' "$d"
}

run_gateway() { # <x> <dir> -> sets GW_RC, GW_EXIT ("" when absent); output in $WORK/gw_<x>.out
  local x="$1" d="$2" runner out
  out="$WORK/gw_$x.out"
  GW_RC=0; GW_EXIT=""
  if [ -n "$RUNNER" ]; then
    runner="$RUNNER"
  else
    runner="./.vault_link/.scripts/run_gateway.sh"
  fi
  if [ "$ORCH" -eq 1 ]; then
    (cd "$d" && "$runner" --task-path "$TASK_PATH" --source-persona Executioner --orchestrator-mode) >"$out" 2>&1 </dev/null || GW_RC=$?
  else
    (cd "$d" && "$runner" --task-path "$TASK_PATH" --source-persona Executioner) >"$out" 2>&1 </dev/null || GW_RC=$?
  fi
  GW_EXIT="$(sed -n 's/^GATEWAY_EXIT=\([0-9][0-9]*\)$/\1/p' "$out" | head -n 1)"
}

gw_tail() { # <x>
  tail -n 20 "$WORK/gw_$1.out" 2>/dev/null | sed "s/^/GW_TAIL_$1: /" >&2
}

score_option() { # <x> <dir>
  local x="$1" d head changed cf oos dl p
  d="$(resolve_dir "$x" "$2")" || exit 2
  head="$(git -C "$d" rev-parse --verify -q HEAD 2>/dev/null)" || die2 "option $x: no HEAD in $d"
  if ! git -C "$d" merge-base --is-ancestor "$BASE" "$head" 2>/dev/null; then
    set_result "$x" failed off_base - - - - "$head"
    return 0
  fi
  git -C "$d" diff --name-only --no-renames -z "$BASE" HEAD > "$WORK/changed_$x.z" 2>/dev/null \
    || die2 "option $x: git diff failed"
  cf=0; oos=0
  while IFS= read -r -d '' p; do
    cf=$((cf + 1))
    grep -qxF -- "$p" "$SPEC_LIST" || oos=$((oos + 1))
  done < "$WORK/changed_$x.z"
  dl="$(git -C "$d" diff --numstat --no-renames "$BASE" HEAD 2>/dev/null \
    | awk -F'\t' '{ if ($1 == "-" || $2 == "-") s += 1; else s += $1 + $2 } END { print s + 0 }')"
  if [ "$cf" -eq 0 ]; then
    set_result "$x" failed no_change - 0 0 0 "$head"
    return 0
  fi
  if [ -z "$RUNNER" ] && [ ! -f "$d/.vault_link/.scripts/run_gateway.sh" ]; then
    echo "runner missing in $d/.vault_link/.scripts/run_gateway.sh" >&2
    set_result "$x" failed runner_missing - "$oos" "$dl" "$cf" "$head"
    return 0
  fi
  run_gateway "$x" "$d"
  if [ "$GW_RC" -ne 0 ] || [ -z "$GW_EXIT" ]; then
    gw_tail "$x"
    set_result "$x" failed gateway_error - "$oos" "$dl" "$cf" "$head"
  elif [ "$GW_EXIT" -ne 0 ]; then
    gw_tail "$x"
    set_result "$x" failed gateway_failed "$GW_EXIT" "$oos" "$dl" "$cf" "$head"
  else
    set_result "$x" ok - 0 "$oos" "$dl" "$cf" "$head"
  fi
}

for x in a b; do
  eval "kind=\$KIND_$x; arg=\$ARG_$x"
  if [ "$kind" = failed ]; then
    init_failed "$x" "$arg"
  else
    score_option "$x" "$arg"
  fi
done

# ---------------------------------------------------------------------------
# Output and ranking
# ---------------------------------------------------------------------------
print_option() { # <x>
  local x="$1" st re gx os dl cf hd
  eval "st=\$ST_$x; re=\$RE_$x; gx=\$GX_$x; os=\$OS_$x; dl=\$DL_$x; cf=\$CF_$x; hd=\$HD_$x"
  printf 'OPTION=%s status=%s reason=%s gateway_exit=%s out_of_spec=%s diff_lines=%s changed_files=%s head=%s\n' \
    "$x" "$st" "$re" "$gx" "$os" "$dl" "$cf" "$hd"
}

print_option a
print_option b

if [ "$ST_a" = ok ] && [ "$ST_b" = ok ]; then
  if [ "$OS_a" -lt "$OS_b" ]; then W=a
  elif [ "$OS_a" -gt "$OS_b" ]; then W=b
  elif [ "$DL_a" -lt "$DL_b" ]; then W=a
  elif [ "$DL_a" -gt "$DL_b" ]; then W=b
  else W="$ARB_TIE_WINNER"
  fi
elif [ "$ST_a" = ok ]; then W=a
elif [ "$ST_b" = ok ]; then W=b
else W=""
fi

if [ -n "$W" ]; then
  echo "WINNER=$W"
  exit 0
fi
echo "NO_WINNER"
exit 6
