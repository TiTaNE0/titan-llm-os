#!/usr/bin/env bash
# DoD 6 (no project name outside fixtures/evidence comments) and static hygiene of the new/changed scripts.
. "$(dirname "$0")/_lib.sh"
SC="commit_task integrate_task lib_git_flow migrate_run_chain audit_run_chains lib_epic"
for s in $SC; do
  f="$VAULT/.scripts/$s.sh"
  /bin/bash -n "$f" && pass "$s parses under /bin/bash" || fail "$s syntax"
  eq "$s shebang" "$(head -1 "$f")" "#!/usr/bin/env bash"
done
# forbidden operations in the five Git-flow scripts (comments excluded)
for s in commit_task integrate_task lib_git_flow migrate_run_chain audit_run_chains; do
  code="$(grep -v '^[[:space:]]*#' "$VAULT/.scripts/$s.sh" | sed -e 's/rebase-merge//g' -e 's/merge-base//g')"
  for w in 'git push' 'git fetch' 'ls-remote' 'git pull' 'git reset' 'git stash' 'git clean' 'git rebase' 'git merge ' 'merge-tree' '--no-verify' '--detach' 'gh pr' 'gh auth'; do
    if printf '%s\n' "$code" | grep -Fq -- "$w"; then fail "$s contains [$w]"; else pass "$s has no [$w]"; fi
  done
  printf '%s\n' "$code" | grep -E -- '--force' | grep -vq -- '--force-remove' && fail "$s contains --force" || pass "$s no --force"
  if [ "$s" != commit_task ]; then
    printf '%s\n' "$code" | grep -v 'GF_ERR=' | grep -v 'echo' | grep -v 'die ' | grep -Eq '(^|[^a-z-])(switch|checkout) ' && fail "$s invokes switch/checkout" || pass "$s does not invoke switch/checkout"
  fi
done
# bash-4 constructs
if grep -Eq 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|\|&' "$VAULT"/.scripts/{commit_task,integrate_task,lib_git_flow,migrate_run_chain,audit_run_chains,lib_epic}.sh; then fail "bash-4 construct found"; else pass "no bash-4 constructs"; fi

# epic_slug table
. "$VAULT/.scripts/lib_epic.sh"
slug() { epic_slug "$1" 2>/dev/null; }
eq "slug: Epic - Git flow on epic branches" "$(slug 'Epic - Git flow on epic branches')" "git-flow-on-epic-branches"
eq "slug: Epicure" "$(slug 'Epicure')" "epicure"; eq "slug: Epic" "$(slug 'Epic')" "epic"
epic_slug "Привет" >/dev/null 2>&1; eq "slug: non-ASCII only returns 1" "$?" 1

# BEGIN-FIXTURE denylist (names the scan must not find; kept only here)
DENY="stagepass road-assist TiTan_LLM_OS nearest-address-codes Intuiscale couriers-notes couriers-social titan-proxy-bot titan-proxy-landings voice-bot mashov-tracker memcyco-scheduling vercel netlify heroku railway cloudflare"
# END-FIXTURE denylist
PAT="$(printf '%s' "$DENY" | tr -s ' ' '\n' | sed 's/[][\.*^$]/\\&/g' | paste -sd'|' -)"
FILES=".scripts/commit_task.sh .scripts/integrate_task.sh .scripts/lib_epic.sh .scripts/lib_git_flow.sh .scripts/migrate_run_chain.sh .scripts/audit_run_chains.sh tests/test_git_flow_integration_branch.sh tests/test_commit_task.sh tests/acceptance_commit_task.sh tests/test_integrate_task.sh tests/test_worker_role_boundary.sh tests/test_section_extent.sh"
for d in Close_Commit_Task_Tests Commit_Task_Staging_Base_And_Per_Task_Branch Integrate_Task_Squash_Atom Commit_Task_Code_Fence_Awareness Worker_Role_Boundary; do
  for f in "$VAULT"/tests/acceptance/$d/*.sh; do case "$f" in */run_all.sh) continue;; esac; FILES="$FILES ${f#$VAULT/}"; done
done
HITS=""
for rel in $FILES; do
  [ -f "$VAULT/$rel" ] || { fail "missing $rel"; continue; }
  while IFS= read -r l; do
    t="$(printf '%s' "${l#*:}" | sed 's/^[[:space:]]*//')"
    case "$t" in \#*) continue;; esac
    HITS="$HITS$rel: $t
"
  done < <(grep -inE -- "(^|[^A-Za-z0-9])($PAT)([^A-Za-z0-9]|$)" "$VAULT/$rel" || true)
done
HITS="$(printf '%s' "$HITS" | grep -v "claude-agent-kit" || true)"
eq "no project/hosting name outside comments in task files" "$HITS" ""
eq "03_Brain and 01_Projects have no changes" "$(git -C "$VAULT" status --porcelain -- 03_Brain 01_Projects)" ""
finish
