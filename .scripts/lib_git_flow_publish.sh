#!/usr/bin/env bash
# lib_git_flow_publish.sh - trial merge in memory, clean-tree check and published-epic marker
# lookup (Git flow rules 6, 7, 9).
# Sourced (after lib_epic.sh and lib_git_flow.sh) by drift_check.sh, publish.sh and
# epic_switch_check.sh. No side effects at source time. bash 3.2 compatible.
# Kept apart from lib_git_flow.sh on purpose: that file is pinned to hold no merge-tree, no
# merge and no push, because landing a task is ref-only. Everything here reads the repository
# or works on a throw-away object directory; nothing writes a ref, the index or the worktree.
# Results go to GF_* globals, error text to GF_ERR; return codes 0 ok, 2 git failure or
# unsupported git, 3 refusal.

# gf_trial_merge <ours-ref> <theirs-ref>: merge in memory. Sets GF_TRIAL (clean|conflict) and
# GF_TRIAL_FILES (first three conflicted paths). New objects land in a temp directory that is
# removed before returning, so the project repository is not changed.
gf_trial_merge() {
  local ours="$1" theirs="$2" ver maj min common tmp out rc
  ver="$(git version | awk '{print $3}')"
  maj="${ver%%.*}"; min="${ver#*.}"; min="${min%%.*}"
  GF_TRIAL=""; GF_TRIAL_FILES=""
  if ! [[ "$maj" =~ ^[0-9]+$ && "$min" =~ ^[0-9]+$ ]] || [[ "$maj" -lt 2 ]] \
     || [[ "$maj" -eq 2 && "$min" -lt 38 ]]; then
    GF_ERR="git $ver lacks merge-tree --write-tree (needs 2.38)"
    return 2
  fi
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || {
    GF_ERR="cannot resolve the git directory"; return 2
  }
  tmp="$(mktemp -d)" || { GF_ERR="cannot create a temp directory"; return 2; }
  mkdir -p "$tmp/objects"
  rc=0
  out="$(GIT_OPTIONAL_LOCKS=0 GIT_OBJECT_DIRECTORY="$tmp/objects" \
         GIT_ALTERNATE_OBJECT_DIRECTORIES="$common/objects" \
         git merge-tree --write-tree --name-only --no-messages "$ours" "$theirs" 2>/dev/null)" || rc=$?
  rm -rf "$tmp"
  case "$rc" in
    0) GF_TRIAL="clean" ;;
    1) GF_TRIAL="conflict"
       GF_TRIAL_FILES="$(printf '%s\n' "$out" | awk 'NR > 1 && NF { n++; if (n <= 3) s = s (n > 1 ? ", " : "") $0 } END { print s }')" ;;
    *) GF_ERR="git merge-tree failed (exit $rc) for $ours and $theirs"; return 2 ;;
  esac
  return 0
}

# gf_clean_tree: 0 when index, tracked files and non-ignored untracked files are all clean.
gf_clean_tree() {
  local out first
  out="$(GIT_OPTIONAL_LOCKS=0 git status --porcelain=v1 --untracked-files=normal 2>/dev/null)" || {
    GF_ERR="git status failed"; return 2
  }
  [[ -z "$out" ]] && return 0
  first="$(printf '%s\n' "$out" | awk 'NR == 1 { print substr($0, 4); exit }')"
  GF_ERR="working tree not clean ($first): commit, or remove untracked files that are not ignored"
  return 3
}

# gf_published_sha <slug>: sha of refs/published/epic/<slug>, nothing when absent.
gf_published_sha() {
  git rev-parse --verify -q "refs/published/epic/$1" 2>/dev/null || true
  return 0
}
