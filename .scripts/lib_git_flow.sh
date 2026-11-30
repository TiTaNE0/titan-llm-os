#!/usr/bin/env bash
# lib_git_flow.sh - integration-branch resolution, squash landing, trailer lookup and
# run-branch chain listing (Git flow rules 1, 3, 4, 5).
# Sourced (after lib_epic.sh) by commit_task.sh, integrate_task.sh, migrate_run_chain.sh and
# audit_run_chains.sh. No side effects at source time. bash 3.2 compatible.
# Every function works in the CWD's repository, except gf_chains which takes the toplevel.
# Results go to GF_* globals, error text to GF_ERR; return codes 0 ok, 2 git failure, 3 refusal.
# Decides only from repository and task properties; no run id, session or branch name of a
# particular project enters any rule. Never fetches, pushes, switches or touches the worktree.

_gf_first_line() { printf '%s\n' "$1" | awk 'NF { print; exit }'; }

# gf_default_branch: origin/HEAD, else exactly one of local main or master. Sets GF_DEFAULT.
gf_default_branch() {
  local ref has_main=0 has_master=0
  GF_DEFAULT=""
  if ref="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"; then
    GF_DEFAULT="${ref#origin/}"
    return 0
  fi
  git show-ref --verify --quiet refs/heads/main && has_main=1
  git show-ref --verify --quiet refs/heads/master && has_master=1
  if [[ "$has_main" -eq 1 && "$has_master" -eq 1 ]]; then
    GF_ERR="default branch ambiguous (no origin/HEAD; both main and master exist)"
    return 3
  elif [[ "$has_main" -eq 1 ]]; then
    GF_DEFAULT="main"
  elif [[ "$has_master" -eq 1 ]]; then
    GF_DEFAULT="master"
  else
    GF_ERR="default branch not found (no origin/HEAD, main or master)"
    return 3
  fi
  return 0
}

# _gf_default_ref: ref of the default branch (local head, else its remote-tracking ref).
_gf_default_ref() {
  if git show-ref --verify --quiet "refs/heads/$GF_DEFAULT" \
     || ! git show-ref --verify --quiet "refs/remotes/origin/$GF_DEFAULT"; then
    printf 'refs/heads/%s' "$GF_DEFAULT"
  else
    printf 'refs/remotes/origin/%s' "$GF_DEFAULT"
  fi
}

# gf_base: sets GF_HAS_STAGING, GF_BASE_NAME, GF_BASE_REF. Local refs only, no fetch.
gf_base() {
  GF_HAS_STAGING=0
  if git show-ref --verify --quiet refs/heads/staging; then
    GF_HAS_STAGING=1; GF_BASE_NAME="staging"; GF_BASE_REF="refs/heads/staging"
    return 0
  fi
  if git show-ref --verify --quiet refs/remotes/origin/staging; then
    GF_HAS_STAGING=1; GF_BASE_NAME="staging"; GF_BASE_REF="refs/remotes/origin/staging"
    return 0
  fi
  gf_default_branch || return 3
  GF_BASE_NAME="$GF_DEFAULT"
  GF_BASE_REF="$(_gf_default_ref)"
  if ! git rev-parse --verify -q "$GF_BASE_REF^{commit}" >/dev/null 2>&1; then
    GF_ERR="base ref $GF_BASE_REF does not resolve to a commit (origin/HEAD names a default branch that does not exist; repair it, for example with git remote set-head origin -a)"
    return 3
  fi
  return 0
}

# gf_task_slug <task-path>: basename without .md, characters outside [A-Za-z0-9._-] become '-'.
gf_task_slug() {
  local s
  s="$(basename "$1")"
  s="${s%.md}"
  printf '%s' "${s//[^A-Za-z0-9._-]/-}"
}

# gf_resolve <task-path>: integration branch of the task (see header of the Git flow epic).
# Sets GF_EPIC GF_SLUG GF_TASK_BRANCH GF_KIND GF_INTEG GF_INTEG_EXISTS GF_START_REF GF_CUT
# GF_SWITCH_TARGET. Return 3 with GF_ERR on a bad epic field or an unresolved default branch.
gf_resolve() {
  local task="$1" raw eslug
  GF_EPIC=""; GF_KIND=""; GF_INTEG=""; GF_INTEG_EXISTS=0; GF_START_REF=""; GF_CUT=""; GF_SWITCH_TARGET=""
  GF_SLUG="$(gf_task_slug "$task")"
  GF_TASK_BRANCH="task/$GF_SLUG"
  if ! raw="$(epic_raw "$task")"; then
    GF_ERR="epic field missing in $task (Git flow rule 2: set epic: [[<epic>]] or epic: none)"
    return 3
  fi
  GF_EPIC="$(epic_norm "$raw")"
  if [[ -z "$GF_EPIC" || "$GF_EPIC" == "{{epic}}" || "$GF_EPIC" == */* ]]; then
    GF_ERR="epic field invalid ('$raw') in $task (Git flow rule 2: set epic: [[<epic>]] or epic: none)"
    return 3
  fi
  gf_base || return 3
  if [[ "$GF_EPIC" != "none" ]]; then
    eslug="$(epic_slug "$GF_EPIC")" || {
      GF_ERR="epic field '$GF_EPIC' yields an empty branch slug in $task (Git flow rule 2: set epic: [[<epic>]] or epic: none)"
      return 3
    }
    GF_KIND="epic"; GF_INTEG="epic/$eslug"; GF_START_REF="$GF_BASE_REF"
  elif [[ "$GF_HAS_STAGING" -eq 1 ]]; then
    GF_KIND="staging"; GF_INTEG="staging"; GF_START_REF="refs/remotes/origin/staging"
  else
    GF_KIND="own"; GF_INTEG="$GF_TASK_BRANCH"; GF_START_REF="$(_gf_default_ref)"
  fi
  if git show-ref --verify --quiet "refs/heads/$GF_INTEG"; then GF_INTEG_EXISTS=1; fi
  if [[ "$GF_INTEG_EXISTS" -eq 1 ]]; then
    GF_CUT="$(git rev-parse "refs/heads/$GF_INTEG")"
  else
    GF_CUT="$(git rev-parse "$GF_START_REF" 2>/dev/null)" || {
      GF_ERR="start point $GF_START_REF of $GF_INTEG not found"; return 3
    }
  fi
  if [[ "$GF_INTEG_EXISTS" -eq 1 || "$GF_KIND" == "staging" ]]; then
    GF_SWITCH_TARGET="$GF_INTEG"
  elif [[ "$GF_KIND" == "epic" ]]; then
    GF_SWITCH_TARGET="$GF_BASE_NAME"
  else
    GF_SWITCH_TARGET="$GF_DEFAULT"
  fi
  return 0
}

# gf_landed_by_commit <integ-ref> <full-sha>: newest first-parent commit with the exact line.
gf_landed_by_commit() {
  local cand
  while IFS= read -r cand; do
    [[ -n "$cand" ]] || continue
    if git show -s --format=%B "$cand" | grep -Fxq "Task-Commit: $2"; then
      printf '%s\n' "$cand"; return 0
    fi
  done < <(git log --first-parent --fixed-strings --grep="Task-Commit: $2" --format=%H "$1" 2>/dev/null)
  return 0
}

# gf_landed_by_branch <integ-ref> <slug>: newest first-parent commit whose Task-Branch trailer is
# task/<slug> or orch/<one segment>/<slug>; GF_LANDED_BRANCH holds the trailer value.
gf_landed_by_branch() {
  local cand line val seg
  GF_LANDED_BRANCH=""
  while IFS= read -r cand; do
    [[ -n "$cand" ]] || continue
    while IFS= read -r line; do
      case "$line" in "Task-Branch: "*) ;; *) continue ;; esac
      val="${line#Task-Branch: }"
      if [[ "$val" == "task/$2" ]]; then
        GF_LANDED_BRANCH="$val"; printf '%s\n' "$cand"; return 0
      fi
      case "$val" in
        orch/*/"$2")
          seg="${val#orch/}"; seg="${seg%/"$2"}"
          if [[ -n "$seg" && "$seg" != */* ]]; then
            GF_LANDED_BRANCH="$val"; printf '%s\n' "$cand"; return 0
          fi ;;
      esac
    done < <(git show -s --format=%B "$cand")
  done < <(git log --first-parent --fixed-strings --grep="$2" --format=%H "$1" 2>/dev/null)
  return 0
}

# gf_worktree_conflict <branch>: 0 with GF_ERR when checked out in another worktree.
gf_worktree_conflict() {
  local top wt_path="" line wt_norm
  top="$(cd "$(git rev-parse --show-toplevel)" && pwd -P)"
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) wt_path="${line#worktree }" ;;
      "branch refs/heads/$1")
        wt_norm="$(cd "$wt_path" 2>/dev/null && pwd -P || printf '%s' "$wt_path")"
        if [[ "$wt_norm" != "$top" ]]; then
          GF_ERR="$1 is checked out in another worktree: $wt_path"
          return 0
        fi ;;
    esac
  done < <(git worktree list --porcelain)
  return 1
}

# _gf_members: lines "<branch> <sha>" of local orch/<seg>/<slug> branches not yet on the base.
_gf_members() {
  local base_sha ref name sha
  base_sha="$(git rev-parse "$GF_BASE_REF")"
  while IFS= read -r ref; do
    name="${ref#refs/heads/}"
    case "${name#orch/}" in */*/*|"") continue ;; */*) ;; *) continue ;; esac
    sha="$(git rev-parse "$ref")"
    git merge-base --is-ancestor "$sha" "$base_sha" && continue
    printf '%s %s\n' "$name" "$sha"
  done < <(git for-each-ref --format='%(refname)' refs/heads/orch/ | sort)
}

# gf_chains <repo-toplevel>: one "tip|fullsha|members|ahead" line per leftover chain.
gf_chains() {
  ( cd "$1" || exit 3
    gf_base || exit 3
    _gf_chains_here )
}

_gf_chains_here() {
  local mem names=() shas=() i j n tipsha tipname members ahead base_sha dup
  mem="$(_gf_members)"
  [[ -n "$mem" ]] || return 0
  base_sha="$(git rev-parse "$GF_BASE_REF")"
  while read -r name sha; do names+=("$name"); shas+=("$sha"); done <<< "$mem"
  n=${#names[@]}
  for ((i = 0; i < n; i++)); do
    dup=0
    for ((j = 0; j < n; j++)); do
      [[ "${shas[$i]}" == "${shas[$j]}" ]] && continue
      if git merge-base --is-ancestor "${shas[$i]}" "${shas[$j]}"; then dup=1; break; fi
    done
    [[ "$dup" -eq 0 ]] || continue
    # first member (sorted) of each tip sha names the tip
    for ((j = 0; j < i; j++)); do
      [[ "${shas[$j]}" == "${shas[$i]}" ]] && { dup=1; break; }
    done
    [[ "$dup" -eq 0 ]] || continue
    tipname="${names[$i]}"; tipsha="${shas[$i]}"; members=0
    for ((j = 0; j < n; j++)); do
      if [[ "${shas[$j]}" == "$tipsha" ]] || git merge-base --is-ancestor "${shas[$j]}" "$tipsha"; then
        members=$((members + 1))
      fi
    done
    ahead="$(git rev-list --count "$base_sha..$tipsha")"
    printf '%s|%s|%s|%s\n' "$tipname" "$tipsha" "$members" "$ahead"
  done
}

# gf_chain_members <repo-toplevel> <tip-branch>: member branch names of the chain with that tip.
gf_chain_members() {
  ( cd "$1" || exit 3
    gf_base || exit 3
    local tipsha name sha
    tipsha="$(git rev-parse "refs/heads/$2")"
    _gf_members | while read -r name sha; do
      if [[ "$sha" == "$tipsha" ]] || git merge-base --is-ancestor "$sha" "$tipsha"; then
        printf '%s\n' "$name"
      fi
    done )
}

_gf_lf() { # _gf_lf <n> <git output>
  GF_ERR="landing step $1 failed: $(_gf_first_line "$2"); re-run"
  return 2
}

# gf_land <task-branch> <integ> <start-ref> <body-file>
# Squashes the task branch onto the integration branch with ref-only operations. Sets
# GF_LAND_STATE (integrated|already-integrated), GF_LAND_SHA, GF_LAND_CREATED. 0, 3 or 2.
gf_land() {
  local b="$1" integ="$2" start="$3" body="$4"
  local tip ti="" parent head landed="" out new
  GF_LAND_STATE=""; GF_LAND_SHA=""; GF_LAND_CREATED=0
  tip="$(git rev-parse "refs/heads/$b")"
  if git show-ref --verify --quiet "refs/heads/$integ"; then
    ti="$(git rev-parse "refs/heads/$integ")"; parent="$ti"
  else
    parent="$(git rev-parse "$start")"
  fi
  head="$(git symbolic-ref -q --short HEAD 2>/dev/null || true)"
  # P1
  if gf_worktree_conflict "$integ"; then return 3; fi
  # P2
  if [[ -n "$ti" ]]; then
    if git merge-base --is-ancestor "$tip" "$ti"; then
      landed="$ti"
    else
      landed="$(gf_landed_by_commit "refs/heads/$integ" "$tip")"
    fi
  fi
  if [[ -n "$landed" ]]; then
    GF_LAND_STATE="already-integrated"; GF_LAND_SHA="$landed"
    if [[ "$head" != "$b" ]]; then
      _gf_land_delete "$b" || return 2
      return 0
    fi
    if [[ "$(git rev-parse "$ti^{tree}")" == "$(git rev-parse "HEAD^{tree}")" ]]; then
      _gf_land_finish "$b" "$integ" || return 2
      return 0
    fi
    GF_ERR="$b already landed on $integ and $integ has moved on; run git switch $integ, then re-run"
    return 3
  fi
  # P3
  if [[ "$head" != "$b" ]]; then
    GF_ERR="HEAD is not on $b; run git switch $b, then re-run"
    return 3
  fi
  # P4
  if ! git merge-base --is-ancestor "$parent" "$tip"; then
    GF_ERR="$b is not based on the tip of $integ ($(git rev-parse --short "$parent")); it was built on a different base: rebuild it on $integ"
    return 3
  fi
  if [[ "$(git rev-parse "$tip^{tree}")" == "$(git rev-parse "$parent^{tree}")" ]]; then
    GF_ERR="squash adds no change to $integ ($b)"
    return 3
  fi
  { printf '%s\n\n' "$(cat "$body")"
    printf 'Task-Branch: %s\nTask-Commit: %s\n' "$b" "$tip"
  } > "$body.msg"
  out="$(git commit-tree "$tip^{tree}" -p "$parent" -F "$body.msg" 2>&1)" || { _gf_lf 0 "$out"; return 2; }
  new="$out"
  out="$(git update-ref "refs/heads/$integ" "$new" "$ti" 2>&1)" || { _gf_lf 1 "$out"; return 2; }
  [[ -n "$ti" ]] || GF_LAND_CREATED=1
  GF_LAND_STATE="integrated"; GF_LAND_SHA="$new"
  _gf_land_finish "$b" "$integ" || return 2
  return 0
}

# _gf_land_finish <task-branch> <integ>: steps (ii) and (iii).
_gf_land_finish() {
  local out
  out="$(git symbolic-ref HEAD "refs/heads/$2" 2>&1)" || { _gf_lf 2 "$out"; return 2; }
  _gf_land_delete "$1"
}

# _gf_land_delete <task-branch>: step (iii).
_gf_land_delete() {
  local out
  out="$(git branch -D "$1" 2>&1)" || { _gf_lf 3 "$out"; return 2; }
  return 0
}
