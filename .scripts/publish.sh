#!/usr/bin/env bash
# publish.sh
#
# Publication atom (Git flow rules 7, 8, 9) and the only script that pushes. Modes:
#   epic    back-merge the base into the epic branch (always a merge), run the full gateway,
#           merge the epic branch into staging with a merge commit, push staging, make sure
#           the single Release PR exists, mark the epic published, delete its branch. A
#           project without staging pushes the epic branch and opens or reuses the PR to the
#           default branch instead; its branch is kept until cleanup.
#   tail    publish standalone commits waiting on local staging (push, Release PR).
#   backup  rule 8 backup push of the epic branch; off unless .vault_project.conf, read from
#           the committed base branch, sets backup_push: on and branch_push_starts_build: no.
#   cleanup delete the branch of an already-published epic (no staging: after its PR is merged).
# Never pushes the default branch, never forces, never merges a PR, never rebases or resets,
# never fetches: it decides from local refs. Every step re-checks git state and is skipped
# when its effect is present, so an identical re-run resumes at the first unfinished step.
# A script cannot spawn subagents: the repair round, the conflict resolution attempt and the
# validator are left to the caller, which re-runs this command (exit 5, 6, 7).
#
# Usage (run from inside the project repo; --project names the vault folder 02_Tasks/<project>):
#   publish.sh --mode epic    --project <name> --epic <name|[[link]]> --source-persona Executioner [--run-id <id>] [--validated <sha>] [--caller-role <role>] [--queue-file <path>]
#   publish.sh --mode tail    --project <name> --source-persona Executioner [--run-id <id>] [--caller-role <role>] [--queue-file <path>]
#   publish.sh --mode backup  --task-path <task.md> --source-persona Executioner [--run-id <id>] [--caller-role <role>] [--queue-file <path>]
#   publish.sh --mode cleanup --project <name> --epic <name|[[link]]> --source-persona Executioner [--caller-role <role>]
#
# Persona Gate: Executioner (--source-persona, then persona_check.sh); worker-class
# --caller-role refused. Telemetry: MANDATORY (success + error), task field = epic or project.
#
# stdout on exit 0, in this order:
#   PUBLISH_MODE=<mode>
#   PUBLISH_STATE=<published|already-published|nothing-to-publish|backed-up|backup-off|not-epic|cleaned|already-cleaned>
#   PUBLISH_BRANCH=<pushed branch|none>
#   RELEASE_PR=<url|none>
#   GATEWAY: <task> exit 0 | GATEWAY_SKIPPED: <task> (n/a) | NOTE: <text>   (0..n)
# On exit 5 stdout holds the GATEWAY lines and the output of the first red gateway after
# `--- GATEWAY OUTPUT <task> ---`. Every non-zero exit prints one stderr line
# `E<n>: <reason>; <remedy>`.
#
# Exit codes: 0 done or no-op; 1 task file, tasks folder or git work tree missing (E1);
#   2 a git or gh step failed, an identical re-run finishes it (E2); 3 refusal, nothing
#   changed (E3); 4 persona or worker refusal (E4); 5 red gateway, repair round available
#   (E5); 6 merge conflict, resolution attempt available (E6); 7 validator required for a
#   hand-resolved back-merge (E7); 8 escalated, a publish_gate entry is queued (E8).
set -uo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --mode <epic|tail|backup|cleanup> --source-persona Executioner
         [--project <name>] [--epic <name>] [--task-path <task.md>] [--run-id <id>]
         [--validated <sha>] [--caller-role <role>] [--queue-file <path>]
EOF
}

MODE=""; PROJECT=""; EPIC_ARG=""; TASK_PATH=""; SOURCE_PERSONA=""; RUN_ID=""; RUN_ID_SET=0
VALIDATED=""; CALLER_ROLE=""; QUEUE_FILE=""
while [[ $# -gt 0 ]]; do
  if [[ $# -lt 2 && "$1" != "-h" && "$1" != "--help" ]]; then echo "E3: missing value for $1; see --help" >&2; exit 3; fi
  case "$1" in
    --mode)           MODE="${2:-}"; shift 2 ;;
    --project)        PROJECT="${2:-}"; shift 2 ;;
    --epic)           EPIC_ARG="${2:-}"; shift 2 ;;
    --task-path)      TASK_PATH="${2:-}"; shift 2 ;;
    --source-persona) SOURCE_PERSONA="${2:-}"; shift 2 ;;
    --run-id)         RUN_ID="${2:-}"; RUN_ID_SET=1; shift 2 ;;
    --validated)      VALIDATED="${2:-}"; shift 2 ;;
    --caller-role)    CALLER_ROLE="${2:-}"; shift 2 ;;
    --queue-file)     QUEUE_FILE="${2:-}"; shift 2 ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "E3: unknown arg: $1; see --help" >&2; exit 3 ;;
  esac
done

START_TS_MS=$(($(date +%s) * 1000))
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/lib_section.sh"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"
source "$SCRIPT_DIR/lib_git_flow_publish.sh"

LINES=""
TEL_TASK="${PROJECT:-null}"
if [[ -n "$EPIC_ARG" ]]; then TEL_TASK="$(epic_norm "$EPIC_ARG")"; fi
if [[ -z "$EPIC_ARG" && -n "$TASK_PATH" ]]; then TEL_TASK="$(basename "$TASK_PATH" .md)"; fi

emit_tel() { # emit_tel <success|error> <error class|null>
  local end=$(($(date +%s) * 1000))
  "$SCRIPT_DIR/emit_telemetry.sh" publish "$1" $((end - START_TS_MS)) "$2" \
    "${SOURCE_PERSONA:-unknown}" "${TEL_TASK:-null}" 2>/dev/null || true
}

# die <exit> <E-class> <reason; remedy>: gateway lines already collected go to stdout first,
# so a caller sees the gateways ran before the refusal.
die() {
  local msg
  msg="$(printf '%s' "$3" | tr '\n' ' ')"
  if [[ -n "$LINES" ]]; then printf '%s' "$LINES"; fi
  echo "$2: $msg" >&2
  emit_tel error "$2"
  exit "$1"
}

add_line() { LINES="${LINES}$1"$'\n'; }
last_line() { awk 'NF { l = $0 } END { print l }'; }
short() { printf '%s' "${1:0:7}"; }

# finish <state> <branch> <pr>: the exit 0 report.
finish() {
  printf 'PUBLISH_MODE=%s\nPUBLISH_STATE=%s\nPUBLISH_BRANCH=%s\nRELEASE_PR=%s\n' "$MODE" "$1" "$2" "$3"
  if [[ -n "$LINES" ]]; then printf '%s' "$LINES"; fi
  emit_tel success null
  exit 0
}

# ---------------------------------------------------------------------------
# P0 preflight (a) (b)
# ---------------------------------------------------------------------------
CALLER_ROLE_LC="$(printf '%s' "$CALLER_ROLE" | tr '[:upper:]' '[:lower:]')"
case "$CALLER_ROLE_LC" in
  builder|backend-builder|frontend-builder|researcher|story-writer)
    die 4 E4 "publish is coordinator-only; caller role '$CALLER_ROLE' is worker-class; use the coordinator session" ;;
esac
[[ "$SOURCE_PERSONA" == "Executioner" ]] || die 4 E4 "source_persona must be 'Executioner'; got '$SOURCE_PERSONA'; run as Executioner"
"$SCRIPT_DIR/persona_check.sh" "Executioner" >/dev/null 2>&1 \
  || die 4 E4 "publish requires the Executioner persona; persona_check failed; switch persona"
if [[ "$RUN_ID_SET" -eq 1 && -z "$RUN_ID" ]]; then die 3 E3 "--run-id must not be empty; pass an id or omit it"; fi

case "$MODE" in
  epic|cleanup) [[ -n "$PROJECT" && -n "$EPIC_ARG" ]] || die 3 E3 "mode $MODE needs --project and --epic; add them" ;;
  tail)         [[ -n "$PROJECT" ]] || die 3 E3 "mode tail needs --project; add it" ;;
  backup)       [[ -n "$TASK_PATH" ]] || die 3 E3 "mode backup needs --task-path; add it" ;;
  *)            die 3 E3 "--mode must be epic, tail, backup or cleanup; got '$MODE'" ;;
esac

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || die 1 E1 "not inside a git work tree; run from the project repo"
TOP="$(cd "$TOP" && pwd -P)"
cd "$TOP" || die 1 E1 "cannot enter $TOP; run from the project repo"
TASKS_DIR="$VAULT_DIR/02_Tasks/$PROJECT"
if [[ "$MODE" == "backup" ]]; then
  case "$TASK_PATH" in /*) ;; *) TASK_PATH="$PWD/$TASK_PATH" ;; esac
  [[ -f "$TASK_PATH" ]] || die 1 E1 "task file not found: $TASK_PATH; check the path"
else
  [[ -d "$TASKS_DIR" ]] || die 1 E1 "tasks folder not found: $TASKS_DIR; check --project"
fi

git rev-parse --verify -q HEAD >/dev/null 2>&1 || die 3 E3 "HEAD is unborn (no commits yet); nothing to publish"
git symbolic-ref -q --short HEAD >/dev/null 2>&1 || die 3 E3 "HEAD is detached; git switch to a branch, then re-run"
for ref in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
  if git rev-parse -q --verify "$ref" >/dev/null 2>&1; then
    die 3 E3 "$ref present: another git operation is in progress; finish or abort it, then re-run"
  fi
done
for gp in rebase-merge rebase-apply sequencer; do
  if [[ -e "$(git rev-parse --git-path "$gp")" ]]; then
    die 3 E3 "$gp present: another git operation is in progress; finish or abort it, then re-run"
  fi
done
gf_base || die 3 E3 "$GF_ERR; repair the repository refs, then re-run"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

EPIC_NAME=""; SLUG=""; EB=""; MARK_REF=""; M=""
if [[ "$MODE" == "epic" || "$MODE" == "cleanup" ]]; then
  EPIC_NAME="$(epic_norm "$EPIC_ARG")"
  if [[ -z "$EPIC_NAME" || "$EPIC_NAME" == "none" || "$EPIC_NAME" == */* ]]; then
    die 3 E3 "epic '$EPIC_ARG' is not a publishable epic name; pass the epic name or [[link]]"
  fi
  SLUG="$(epic_slug "$EPIC_NAME")" || die 3 E3 "epic '$EPIC_NAME' yields an empty branch slug; pass a valid epic name"
  EB="epic/$SLUG"; MARK_REF="refs/published/epic/$SLUG"
  M="$(gf_published_sha "$SLUG")"
fi

D_NAME=""; D_REF=""
if [[ "$MODE" != "backup" ]]; then
  gf_default_branch || die 3 E3 "$GF_ERR; repair the repository refs, then re-run"
  D_NAME="$GF_DEFAULT"; D_REF="$(_gf_default_ref)"
fi

# escalate <reason>: queue publish_gate, always return E8.
QNAME="$EPIC_NAME"
escalate() {
  local reason="$1" note="queued publish_gate; resolve it by hand, then re-run publish.sh"
  local qa=(--task "[[${QNAME:-$PROJECT}]]" --state publish_gate --source orchestrator
            --run-id "${RUN_ID:-null}" --reason "$reason" --source-persona Executioner)
  if [[ -n "$QUEUE_FILE" ]]; then qa+=(--queue-file "$QUEUE_FILE"); fi
  "$SCRIPT_DIR/queue_attention.sh" "${qa[@]}" >/dev/null 2>&1 || note="$note (queue write failed)"
  die 8 E8 "$reason; $note"
}

# panel_once <state-file name> <key>: 0 on the first call for the key, 3 once it is spent.
panel_once() {
  local rc=0
  "$SCRIPT_DIR/panel_guard.sh" --task "$2" --run-id publish \
    --state-file "$VAULT_DIR/04_Logs/Orchestrator/$1" >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0) return 0 ;;
    3) return 3 ;;
    *) die 2 E2 "panel guard failed (exit $rc) for $2; re-run" ;;
  esac
}

# push_branch <branch>: P6. Never forced, never the default branch.
push_branch() {
  local br="$1" out rc=0
  out="$(git push origin "refs/heads/$br:refs/heads/$br" 2>&1)" || rc=$?
  [[ "$rc" -eq 0 ]] && return 0
  case "$out" in
    *"[rejected]"*) escalate "push of $br rejected; the remote has commits the local branch lacks: git fetch origin $br, git merge --no-ff origin/$br into $br (a sync merge), then re-run" ;;
  esac
  die 2 E2 "push of $br failed: $(printf '%s\n' "$out" | last_line); re-run the identical command"
}

# ---------------------------------------------------------------------------
# Backup mode (rule 8)
# ---------------------------------------------------------------------------
# conf_get <key>: first value of the key in $CONF (key: value lines, # comments)
conf_get() {
  printf '%s\n' "$CONF" | awk -v k="$1" '
    { sub(/\r$/, "") }
    /^[ \t]*#/ { next }
    { i = index($0, ":"); if (!i) next
      key = substr($0, 1, i - 1); val = substr($0, i + 1)
      sub(/^[ \t]+/, "", key); sub(/[ \t]+$/, "", key)
      sub(/^[ \t]+/, "", val); sub(/[ \t]+$/, "", val)
      if (key == k) { print val; exit } }'
}

run_backup() {
  gf_resolve "$TASK_PATH" || die 3 E3 "$GF_ERR; fix the task epic field"
  [[ "$GF_KIND" == "epic" ]] || finish not-epic none none
  EB="$GF_INTEG"; QNAME="$GF_EPIC"; TEL_TASK="$GF_EPIC"
  git show-ref --verify --quiet "refs/heads/$EB" || die 3 E3 "epic branch $EB does not exist; nothing to back up"
  CONF="$(git show "$GF_BASE_REF:.vault_project.conf" 2>/dev/null)" || CONF=""
  if [[ -z "$CONF" ]]; then
    add_line "NOTE: backup push off (no .vault_project.conf on $GF_BASE_NAME)"; finish backup-off none none
  fi
  if [[ "$(conf_get backup_push)" != "on" ]]; then
    add_line "NOTE: backup push off (backup_push is not on)"; finish backup-off none none
  fi
  if [[ "$(conf_get branch_push_starts_build)" != "no" ]]; then
    add_line "NOTE: backup push off (branch_push_starts_build is not no)"; finish backup-off none none
  fi
  git remote get-url origin >/dev/null 2>&1 || die 3 E3 "no remote named origin; add it, then re-run"
  push_branch "$EB"
  finish backed-up "$EB" none
}
if [[ "$MODE" == "backup" ]]; then run_backup; fi

# ---------------------------------------------------------------------------
# P0 (c) (d) (e)
# ---------------------------------------------------------------------------
gf_clean_tree || die 3 E3 "$GF_ERR"
git remote get-url origin >/dev/null 2>&1 || die 3 E3 "no remote named origin; add it, then re-run"
command -v gh >/dev/null 2>&1 || die 3 E3 "gh not found on PATH; install it, then re-run"

if [[ "$GF_HAS_STAGING" -eq 1 ]]; then
  git show-ref --verify --quiet refs/heads/staging \
    || die 3 E3 "local staging branch missing; git branch --no-track staging origin/staging"
  if git show-ref --verify --quiet refs/remotes/origin/staging \
     && ! git merge-base --is-ancestor refs/remotes/origin/staging refs/heads/staging 2>/dev/null; then
    die 3 E3 "local staging lacks commits of origin/staging: git fetch origin staging, merge origin/staging into staging, re-run"
  fi
fi

# ---------------------------------------------------------------------------
# Gateway set helpers
# ---------------------------------------------------------------------------
# epic_task_files <dir>...: task files of the epic that are not epic files.
epic_task_files() {
  local d f raw t
  for d in "$@"; do
    [[ -d "$d" ]] || continue
    for f in "$d"/*.md; do
      [[ -f "$f" ]] || continue
      raw="$(epic_raw "$f" 2>/dev/null)" || continue
      [[ "$(epic_norm "$raw")" == "$EPIC_NAME" ]] || continue
      t="$(fm_field "$f" type 2>/dev/null || true)"
      [[ "$t" == "epic" ]] && continue
      printf '%s\n' "$f"
    done
  done
}

archive_dirs() {
  local d
  for d in "$VAULT_DIR"/99_Archive/Tasks/*/"$PROJECT"; do
    [[ -d "$d" ]] && printf '%s\n' "$d"
  done
  return 0
}

# open_epic_task: first task of the epic (sorted) whose status is not done, as "name|status".
open_epic_task() {
  local f st
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    st="$(fm_field "$f" status 2>/dev/null || true)"
    if [[ "$st" != "done" ]]; then
      printf '%s|%s' "$(basename "$f" .md)" "${st:-unknown}"
      return 0
    fi
  done < <(epic_task_files "$TASKS_DIR" | LC_ALL=C sort)
  return 1
}

# task_for_slug <slug>: sets TFOUND; returns 0 for exactly one file, 1 for none, 2 for several.
task_for_slug() {
  local slug="$1" f n=0 d
  TFOUND=""
  while IFS= read -r d; do
    [[ -n "$d" ]] || continue
    for f in "$d"/*.md; do
      [[ -f "$f" ]] || continue
      if [[ "$(gf_task_slug "$f")" == "$slug" ]]; then n=$((n + 1)); TFOUND="$f"; fi
    done
  done < <(printf '%s\n' "$TASKS_DIR"; archive_dirs)
  [[ "$n" -eq 1 ]] && return 0
  [[ "$n" -eq 0 ]] && return 1
  return 2
}

# is_sync_merge <commit>: exactly the commit the documented remedy makes (git merge origin/staging
# on staging): two parents, the second reachable from origin/staging, no Task-Branch or
# Epic-Branch trailer. Anything else still needs its trailer.
is_sync_merge() {
  local line p1 p2 extra
  git show-ref --verify --quiet refs/remotes/origin/staging || return 1
  line="$(git rev-list --parents -n 1 "$1")"
  read -r _ p1 p2 extra <<< "$line"
  [[ -n "$p2" && -z "$extra" ]] || return 1
  git merge-base --is-ancestor "$p2" refs/remotes/origin/staging 2>/dev/null || return 1
  ! git show -s --format=%B "$1" | grep -q '^\(Task-Branch\|Epic-Branch\): '
}

# staging_task_files <range>: task file named by the Task-Branch trailer of each first-parent
# commit; Epic-Branch commits and sync merges are skipped (their gateway ran when that epic was
# published, or they hold no task).
staging_task_files() {
  local range="$1" c body slug rc what
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    if is_sync_merge "$c"; then continue; fi
    body="$(git show -s --format=%B "$c")"
    if printf '%s\n' "$body" | grep -q '^Epic-Branch: '; then continue; fi
    slug="$(printf '%s\n' "$body" | sed -n 's/^Task-Branch: task\///p' | head -n 1)"
    if [[ -z "$slug" ]]; then
      die 3 E3 "commit $(short "$c") on staging maps to no single task (no Task-Branch trailer); publish it through a task (rule 10)"
    fi
    rc=0; task_for_slug "$slug" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      what="several"; [[ "$rc" -eq 1 ]] && what="no"
      die 3 E3 "commit $(short "$c") on staging maps to no single task (task/$slug matches $what task files); publish it through a task (rule 10)"
    fi
    printf '%s\n' "$TFOUND"
  done < <(git rev-list --first-parent "$range")
}

# ---------------------------------------------------------------------------
# P0 (f) (f2) (g) (h) (i)
# ---------------------------------------------------------------------------
E_REF="refs/heads/$EB"
E_EXISTS=0; E_TIP=""
if [[ -n "$EB" ]] && git show-ref --verify --quiet "$E_REF"; then
  E_EXISTS=1; E_TIP="$(git rev-parse "$E_REF")"
fi

if [[ "$MODE" == "epic" || "$MODE" == "cleanup" ]]; then
  if [[ -n "$M" ]]; then
    if [[ "$E_EXISTS" -eq 0 ]]; then
      if [[ "$MODE" == "epic" ]]; then finish already-published none none; fi
      finish already-cleaned none none
    fi
    if [[ "$E_TIP" != "$M" ]]; then
      die 3 E3 "epic $EPIC_NAME was published at $(short "$M"); $EB holds new work; a published epic is never reopened (rule 9): put the change in a new task"
    fi
    if [[ "$MODE" == "epic" && "$GF_HAS_STAGING" -eq 0 ]]; then finish already-published none none; fi
  elif [[ "$MODE" == "cleanup" ]]; then
    die 3 E3 "epic $EPIC_NAME is not published; cleanup runs only after publication (rule 9): run publish.sh --mode epic first"
  fi
fi

EPIC_TASKS=""; GW_FILES=""; RESUME_P9=0
if [[ "$MODE" == "epic" && -n "$M" ]]; then
  RESUME_P9=1
elif [[ "$MODE" == "epic" ]]; then
  [[ "$E_EXISTS" -eq 1 ]] || die 3 E3 "epic branch $EB does not exist; nothing to publish"
  OPEN="$(open_epic_task || true)"
  if [[ -n "$OPEN" ]]; then
    die 3 E3 "task ${OPEN%%|*} of epic $EPIC_NAME is ${OPEN##*|}; publish after every task is closed"
  fi
  EPIC_TASKS="$( { epic_task_files "$TASKS_DIR"; while IFS= read -r d; do epic_task_files "$d"; done < <(archive_dirs); } | LC_ALL=C sort -u)"
fi

# Standalone commits on staging: origin/staging, else the default branch, is the lower bound.
RANGE_BASE=""
if [[ "$GF_HAS_STAGING" -eq 1 ]]; then
  if git show-ref --verify --quiet refs/remotes/origin/staging; then RANGE_BASE="refs/remotes/origin/staging"; else RANGE_BASE="$D_REF"; fi
fi

# P0(i): with nothing ahead of origin/staging, "nothing to publish" needs a second fact: no
# commit beyond the default branch, or the Release PR exists (open, or merged with the staging tip as head). Otherwise the run is a PR resume.
TAIL_RESUME=0
if [[ "$MODE" == "tail" ]]; then
  [[ "$GF_HAS_STAGING" -eq 1 ]] || die 3 E3 "tail mode needs a staging branch; this project has none"
  if [[ "$(git rev-list --count "$RANGE_BASE..refs/heads/staging")" -eq 0 ]]; then
    git merge-base --is-ancestor refs/heads/staging "$D_REF" 2>/dev/null && finish nothing-to-publish none none
    OPEN_PRS="$(gh pr list --head staging --base "$D_NAME" --state open --json url --jq '.[].url' 2>"$WORK/gh.err")" \
      || die 2 E2 "gh pr list failed: $(last_line < "$WORK/gh.err"); re-run the identical command"
    [[ -z "$(printf '%s\n' "$OPEN_PRS" | awk 'NF')" ]] || finish nothing-to-publish none none
    MERGED_OIDS="$(gh pr list --head staging --base "$D_NAME" --state merged --json headRefOid --jq '.[].headRefOid' 2>"$WORK/gh.err")" \
      || die 2 E2 "gh pr list failed: $(last_line < "$WORK/gh.err"); re-run the identical command"
    printf '%s\n' "$MERGED_OIDS" | grep -qx "$(git rev-parse refs/heads/staging)" && finish nothing-to-publish none none
    TAIL_RESUME=1
  fi
fi

E_IN_B=0
if [[ "$MODE" == "epic" && "$GF_HAS_STAGING" -eq 1 && "$E_EXISTS" -eq 1 ]] \
   && git merge-base --is-ancestor "$E_REF" refs/heads/staging 2>/dev/null; then
  E_IN_B=1
fi

if [[ ( "$MODE" == "tail" && "$TAIL_RESUME" -eq 0 ) || ( "$MODE" == "epic" && "$RESUME_P9" -eq 0 && "$E_IN_B" -eq 0 ) ]]; then
  STAGING_TASKS=""
  if [[ "$GF_HAS_STAGING" -eq 1 ]]; then
    STAGING_TASKS="$(staging_task_files "$RANGE_BASE..refs/heads/staging")" || exit $?
  fi
  GW_FILES="$( { printf '%s\n' "$EPIC_TASKS"; printf '%s\n' "$STAGING_TASKS"; } | awk 'NF' | LC_ALL=C sort -u)"
  [[ -n "$GW_FILES" ]] || die 3 E3 "nothing to gate; no task of this publication has a gateway"
fi

# ---------------------------------------------------------------------------
# P1 position HEAD
# ---------------------------------------------------------------------------
position_head() {
  local target cur out
  if [[ "$MODE" == "tail" ]]; then target="staging"
  elif [[ "$GF_HAS_STAGING" -eq 1 ]] && git merge-base --is-ancestor "$E_REF" refs/heads/staging 2>/dev/null; then target="staging"
  else target="$EB"; fi
  cur="$(git symbolic-ref -q --short HEAD 2>/dev/null || true)"
  [[ "$cur" == "$target" ]] && return 0
  if [[ "$cur" == "$EB" && "$target" == "staging" \
        && "$(git rev-parse "$E_REF^{tree}")" == "$(git rev-parse "refs/heads/staging^{tree}")" ]]; then
    out="$(git symbolic-ref HEAD refs/heads/staging 2>&1)" \
      || die 2 E2 "position failed: $(printf '%s\n' "$out" | last_line); re-run"
    return 0
  fi
  out="$(git switch -q "$target" 2>&1)" \
    || die 2 E2 "position failed: $(printf '%s\n' "$out" | last_line); re-run"
}

# ---------------------------------------------------------------------------
# P2 back-merge, P3 gateway, P4 validator, P5 merge into staging
# ---------------------------------------------------------------------------
if [[ "$GF_HAS_STAGING" -eq 1 ]]; then BASE_REF_M="refs/heads/staging"; BASE_NAME_M="staging"
else BASE_REF_M="$D_REF"; BASE_NAME_M="$D_NAME"; fi

e_in_staging() {
  [[ "$GF_HAS_STAGING" -eq 1 ]] && git merge-base --is-ancestor "$E_REF" refs/heads/staging 2>/dev/null
}

back_merge() {
  local btip out
  btip="$(git rev-parse "$BASE_REF_M")"
  git merge-base --is-ancestor "$btip" "$E_REF" 2>/dev/null && return 0
  e_in_staging && return 0
  gf_trial_merge "$E_REF" "$BASE_REF_M" || die 2 E2 "trial merge failed: $GF_ERR; re-run"
  if [[ "$GF_TRIAL" == "conflict" ]]; then
    if panel_once .publish_conflict "$EB@$btip"; then
      die 6 E6 "$BASE_NAME_M conflicts with $EB in $GF_TRIAL_FILES; one resolution attempt: git switch $EB, git merge --no-ff $BASE_NAME_M, resolve, git commit, then re-run publish.sh (it runs the full gateway, then the validator is required)"
    fi
    escalate "$BASE_NAME_M still conflicts with $EB in $GF_TRIAL_FILES after the one resolution attempt"
  fi
  out="$(git merge --no-ff --no-edit -m "Merge $BASE_NAME_M into $EB" "$BASE_REF_M" 2>&1)" \
    || die 2 E2 "back-merge failed: $(printf '%s\n' "$out" | last_line); if a merge is in progress run git merge --abort, then re-run"
}

# gateway_cmd_is_na <task-file>: 0 when the Test Command starts with n/a.
gateway_cmd_is_na() {
  local line
  line="$(awk "$SECTION_AWK"'
    /^## / && /Verification Gateway/ { in_gw=1; next }
    in_gw && sec_is_template($0)     { in_gw=0 }
    in_gw && /\*\*Test Command:\*\*/ {
      sub(/.*\*\*Test Command:\*\*[[:space:]]*/, "")
      print; exit
    }' "$1")"
  if [[ "$line" == '`'*'`' ]]; then line="${line#\`}"; line="${line%\`}"; fi
  line="$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]')"
  [[ "$line" == n/a* ]]
}

# run_gateways <repair budget key>: each task of GW_FILES in sorted order, stops at the first red.
run_gateways() {
  local key="$1" f name out err rc gx ran=0 gw_flag=""
  [[ -n "$RUN_ID" ]] && gw_flag="--orchestrator-mode"
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    name="$(basename "$f" .md)"
    if gateway_cmd_is_na "$f"; then add_line "GATEWAY_SKIPPED: $name (n/a)"; continue; fi
    rc=0
    out="$("$SCRIPT_DIR/run_gateway.sh" --task-path "$f" --source-persona Executioner $gw_flag 2>"$WORK/gw.err")" || rc=$?
    err="$(last_line < "$WORK/gw.err")"
    [[ "$rc" -ne 4 ]] || die 4 E4 "gateway of $name refused on persona: $err; run as Executioner"
    [[ "$rc" -eq 0 ]] || die 3 E3 "gateway of $name not runnable: $err; fix its Test Command"
    gx="$(printf '%s\n' "$out" | sed -n 's/^GATEWAY_EXIT=//p' | head -n 1)"
    ran=$((ran + 1))
    if [[ "$gx" == "0" ]]; then add_line "GATEWAY: $name exit 0"; continue; fi
    printf '%s' "$LINES"; LINES=""
    printf 'GATEWAY: %s exit %s\n--- GATEWAY OUTPUT %s ---\n' "$name" "$gx" "$name"
    printf '%s\n' "$out" | awk '/^--- GATEWAY OUTPUT ---$/ { f = 1; next } f'
    if panel_once .publish_repair "$key"; then
      die 5 E5 "gateway red for $name; one repair round: convene the failure panel on the output above, land the fix as a task of ${EPIC_NAME:-the project (epic: none)} through the normal close, then re-run publish.sh"
    fi
    escalate "gateway of $name is still red after the one repair round"
  done <<< "$GW_FILES"
  [[ "$ran" -ge 1 ]] || die 3 E3 "no gateway ran (every Test Command is n/a); give a task of this publication a runnable gateway"
}

# validator_gate: every first-parent merge on E since its fork from the base is examined, not only
# the newest. A hand-resolved one (its parents do not merge cleanly) needs --validated <epic tip>.
validator_gate() {
  local btip etip c line p1 p2 extra hand=""
  btip="$(git rev-parse "$BASE_REF_M")"; etip="$(git rev-parse "$E_REF")"
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    line="$(git rev-list --parents -n 1 "$c")"
    read -r _ p1 p2 extra <<< "$line"
    [[ -n "$p2" && -z "$extra" ]] || continue
    gf_trial_merge "$p1" "$p2" || die 2 E2 "trial merge failed: $GF_ERR; re-run"
    if [[ "$GF_TRIAL" == "conflict" ]]; then hand="$c"; break; fi
  done < <(git rev-list --first-parent --merges "$BASE_REF_M..$E_REF")
  [[ -n "$hand" ]] || return 0
  [[ "$VALIDATED" == "$etip" ]] && return 0
  die 7 E7 "$EB holds a hand-resolved merge of $BASE_NAME_M $(short "$hand"); run the validator on $(short "$btip")..$(short "$etip"), then re-run with --validated $etip"
}

merge_into_staging() {
  local btip etip new out msg="$WORK/merge.msg"
  etip="$(git rev-parse "$E_REF")"
  git merge-base --is-ancestor "$etip" refs/heads/staging 2>/dev/null && return 0
  btip="$(git rev-parse refs/heads/staging)"
  git merge-base --is-ancestor "$btip" "$etip" 2>/dev/null || die 3 E3 "staging moved during publication; re-run"
  printf 'Merge %s into staging\n\nEpic: %s\nEpic-Branch: %s\n' "$EB" "$EPIC_NAME" "$EB" > "$msg"
  new="$(git commit-tree "$etip^{tree}" -p "$btip" -p "$etip" -F "$msg" 2>"$WORK/ct.err")" \
    || die 2 E2 "merge commit failed (P5a): $(last_line < "$WORK/ct.err"); nothing changed, re-run"
  out="$(git update-ref refs/heads/staging "$new" "$btip" 2>&1)" \
    || die 2 E2 "staging update failed (P5b): $(printf '%s\n' "$out" | last_line); staging unchanged, re-run"
  out="$(git symbolic-ref HEAD refs/heads/staging 2>&1)" \
    || die 2 E2 "HEAD move failed (P5c): $(printf '%s\n' "$out" | last_line); staging holds the merge, re-run"
}

# ---------------------------------------------------------------------------
# P7 PR, P8 marker, P9 cleanup
# ---------------------------------------------------------------------------
# ensure_pr <head> <title> <body>: sets PR_URL; lists first, so a re-run never opens a second PR.
ensure_pr() {
  local head="$1" urls n out
  urls="$(gh pr list --head "$head" --base "$D_NAME" --state open --json url --jq '.[].url' 2>"$WORK/gh.err")" \
    || die 2 E2 "gh pr list failed: $(last_line < "$WORK/gh.err"); re-run the identical command"
  urls="$(printf '%s\n' "$urls" | awk 'NF')"
  n="$(printf '%s' "$urls" | awk 'NF' | wc -l | tr -d ' ')"
  if [[ "$n" -ge 2 ]]; then die 3 E3 "more than one open PR from $head to $D_NAME; close the extras"; fi
  if [[ "$n" -eq 1 ]]; then PR_URL="$urls"; return 0; fi
  out="$(gh pr create --head "$head" --base "$D_NAME" --title "$2" --body "$3" 2>"$WORK/gh.err")" \
    || die 2 E2 "gh pr create failed: $(last_line < "$WORK/gh.err"); if the Release PR was already merged, local $D_NAME may be behind origin/$D_NAME: update it from the remote, then re-run"
  PR_URL="$(printf '%s\n' "$out" | last_line)"
}

mark_published() {
  local etip out
  etip="$(git rev-parse "$E_REF")"
  [[ "$M" == "$etip" ]] && return 0
  out="$(git update-ref "$MARK_REF" "$etip" "" 2>&1)" \
    || die 2 E2 "marker update failed (P8): $(printf '%s\n' "$out" | last_line); re-run the identical command"
  M="$etip"
}

cleanup_epic() {
  local out merged
  if [[ "$(git symbolic-ref -q --short HEAD 2>/dev/null || true)" == "$EB" ]]; then
    die 3 E3 "HEAD is on $EB; run git switch $BASE_NAME_M, then re-run"
  fi
  if [[ "$GF_HAS_STAGING" -eq 0 && "$MODE" == "cleanup" ]]; then
    merged="$(gh pr list --head "$EB" --base "$D_NAME" --state merged --json headRefOid --jq '.[].headRefOid' 2>"$WORK/gh.err")" \
      || die 2 E2 "gh pr list failed: $(last_line < "$WORK/gh.err"); re-run the identical command"
    printf '%s\n' "$merged" | grep -qxF "$M" \
      || die 3 E3 "PR of $EB is not merged; run cleanup after it is merged"
  fi
  if git show-ref --verify --quiet "refs/remotes/origin/$EB"; then
    out="$(git push origin --delete "refs/heads/$EB" 2>&1)" \
      || die 2 E2 "remote branch delete failed (P9a): $(printf '%s\n' "$out" | last_line); re-run the identical command"
  fi
  if git show-ref --verify --quiet "$E_REF"; then
    out="$(git branch -D "$EB" 2>&1)" \
      || die 2 E2 "local branch delete failed (P9b): $(printf '%s\n' "$out" | last_line); re-run the identical command"
  fi
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
PR_URL="none"
if [[ "$MODE" == "cleanup" ]]; then
  cleanup_epic
  finish cleaned none none
fi

if [[ "$MODE" == "tail" && "$TAIL_RESUME" -eq 1 ]]; then
  ensure_pr staging "Release: staging -> $D_NAME" "Opened by publish.sh (tail mode); standalone commits on staging"
  finish published staging "$PR_URL"
fi

if [[ "$MODE" == "tail" ]]; then
  position_head
  TIP_ORIGIN="none"
  if git show-ref --verify --quiet refs/remotes/origin/staging; then TIP_ORIGIN="$(git rev-parse refs/remotes/origin/staging)"; fi
  run_gateways "staging@$TIP_ORIGIN"
  push_branch staging
  ensure_pr staging "Release: staging -> $D_NAME" "Opened by publish.sh (tail mode); standalone commits on staging"
  finish published staging "$PR_URL"
fi

position_head
if [[ "$RESUME_P9" -eq 0 ]]; then
  back_merge
  if ! e_in_staging; then
    run_gateways "$EB@$(git rev-parse "$BASE_REF_M")"
    validator_gate
  fi
fi
if [[ "$GF_HAS_STAGING" -eq 1 ]]; then
  if [[ "$RESUME_P9" -eq 0 ]]; then merge_into_staging; position_head; fi
  PUSHED="staging"; PR_HEAD="staging"
  PR_TITLE="Release: staging -> $D_NAME"
  PR_BODY="Opened by publish.sh; epic $EPIC_NAME"
else
  PUSHED="$EB"; PR_HEAD="$EB"
  PR_TITLE="Epic: $EPIC_NAME"
  PR_BODY="Opened by publish.sh; epic $EPIC_NAME; tasks: $(printf '%s\n' "$EPIC_TASKS" | awk 'NF { n = $0; sub(/.*\//, "", n); sub(/\.md$/, "", n); s = s (s ? ", " : "") n } END { print s }')"
fi
push_branch "$PUSHED"
ensure_pr "$PR_HEAD" "$PR_TITLE" "$PR_BODY"
mark_published
if [[ "$GF_HAS_STAGING" -eq 1 ]]; then cleanup_epic; fi
finish published "$PUSHED" "$PR_URL"
