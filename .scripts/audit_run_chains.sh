#!/usr/bin/env bash
# audit_run_chains.sh
#
# Read-only audit of leftover run-branch chains (local orch/<run>/<slug> branches whose
# work is not yet on the repository's base branch), per repository. Never changes a ref,
# the index or the worktree; runs git with GIT_OPTIONAL_LOCKS=0 and read subcommands only.
# Persona: any. No telemetry.
#
# Usage: audit_run_chains.sh [--repo <path>]... [--search-root <dir>]...
#   No argument audits the git toplevel of the CWD.
#   --repo         audit that repository (its git toplevel).
#   --search-root  audit every direct child directory that is a git toplevel and whose
#                  .vault_link resolves to this vault, plus this vault repository itself.
#
# Output:
#   REPO: <path> base=<base> chains=<n>
#   CHAIN: <path> tip=<branch> sha=<short> branches=<n> ahead=<n>
#   ERROR: <path> <reason>
#   AUDIT: repos=<n> chains=<n> errors=<n>
# Exit: 0 no chain and no error; 1 at least one chain; 2 bad arguments, or errors with no chain.

set -euo pipefail
export GIT_OPTIONAL_LOCKS=0

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
source "$SCRIPT_DIR/lib_epic.sh"
source "$SCRIPT_DIR/lib_git_flow.sh"

usage() {
  echo "Usage: $(basename "$0") [--repo <path>]... [--search-root <dir>]..." >&2
}

REPOS=()
ROOTS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)        [[ $# -ge 2 ]] || { usage; exit 2; }; REPOS+=("$2"); shift 2 ;;
    --search-root) [[ $# -ge 2 ]] || { usage; exit 2; }; ROOTS+=("$2"); shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *)             echo "unknown arg: $1" >&2; usage; exit 2 ;;
  esac
done

if [[ ${#REPOS[@]} -eq 0 && ${#ROOTS[@]} -eq 0 ]]; then
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: $PWD not inside a git work tree"; echo "AUDIT: repos=0 chains=0 errors=1"; exit 2; }
  REPOS+=("$top")
fi

# toplevel_of <dir>: pwd -P of the git toplevel of dir, only when dir itself is that toplevel.
toplevel_of() {
  local d t
  d="$(cd "$1" 2>/dev/null && pwd -P)" || return 1
  t="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || return 1
  t="$(cd "$t" && pwd -P)"
  [[ "$t" == "$d" ]] || return 1
  printf '%s' "$d"
}

TARGETS=()
add_target() {
  local t
  for t in ${TARGETS[@]+"${TARGETS[@]}"}; do [[ "$t" == "$1" ]] && return 0; done
  TARGETS+=("$1")
}

for r in ${REPOS[@]+"${REPOS[@]}"}; do
  if t="$(cd "$r" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)" && [[ -n "$t" ]]; then
    add_target "$(cd "$t" && pwd -P)"
  else
    add_target "$r"
  fi
done
for root in ${ROOTS[@]+"${ROOTS[@]}"}; do
  [[ -d "$root" ]] || { echo "unknown search root: $root" >&2; exit 2; }
  for child in "$root"/*/; do
    [[ -d "$child" ]] || continue
    top="$(toplevel_of "$child")" || continue
    [[ -e "$top/.vault_link" ]] || continue
    link="$(cd "$top/.vault_link" 2>/dev/null && pwd -P)" || continue
    [[ "$link" == "$VAULT_DIR" ]] && add_target "$top"
  done
  if top="$(toplevel_of "$VAULT_DIR")"; then add_target "$top"; fi
done

N_REPOS=0; N_CHAINS=0; N_ERR=0
for repo in "${TARGETS[@]}"; do
  N_REPOS=$((N_REPOS + 1))
  if ! top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; then
    echo "ERROR: $repo not a git work tree"; N_ERR=$((N_ERR + 1)); continue
  fi
  top="$(cd "$top" && pwd -P)"
  res="$(cd "$top" && if gf_base; then printf 'OK %s' "$GF_BASE_NAME"; else printf 'ERR %s' "$GF_ERR"; fi)"
  case "$res" in
    "OK "*) base="${res#OK }" ;;
    *) echo "ERROR: $top ${res#ERR }"; N_ERR=$((N_ERR + 1)); continue ;;
  esac
  lines="$(gf_chains "$top")"
  n=0
  if [[ -n "$lines" ]]; then n="$(printf '%s\n' "$lines" | wc -l | tr -d ' ')"; fi
  echo "REPO: $top base=$base chains=$n"
  if [[ -n "$lines" ]]; then
    while IFS='|' read -r tip sha members ahead; do
      echo "CHAIN: $top tip=$tip sha=$(git -C "$top" rev-parse --short "$sha") branches=$members ahead=$ahead"
    done <<< "$lines"
  fi
  N_CHAINS=$((N_CHAINS + n))
done

echo "AUDIT: repos=$N_REPOS chains=$N_CHAINS errors=$N_ERR"
if [[ "$N_CHAINS" -gt 0 ]]; then exit 1; fi
if [[ "$N_ERR" -gt 0 ]]; then exit 2; fi
exit 0
