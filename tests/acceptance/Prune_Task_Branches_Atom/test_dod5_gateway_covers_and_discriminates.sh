#!/usr/bin/env bash
# DoD 5: tests/test_prune_task_branches.sh on temp repos covers merged, squash-integrated with trailer, unintegrated,
# a reused slug with a new tip, current branch, worktree branch and dry-run. Proved by mutation: a sandbox copy of
# the gateway + atom is green on the real atom and goes red when each protection/rule is disabled. Also bash 3.2
# compatibility of the atom (no declare -A, mapfile, readarray) and syntax.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
GW="$VAULT/tests/test_prune_task_branches.sh"
[ -f "$GW" ] && ok "gateway exists" || { bad "gateway missing"; finish; }
bash -n "$GW" && ok "gateway parses" || bad "gateway syntax"
bash -n "$ATOM" && ok "atom parses (bash -n)" || bad "atom syntax"
eq "atom shebang" "$(head -1 "$ATOM")" "#!/usr/bin/env bash"
eq "atom has set -euo pipefail" "$(grep -c '^set -euo pipefail' "$ATOM")" 1
eq "atom avoids bash 4 constructs" "$(grep -Ec 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+,,\}|\$\{[A-Za-z_]+\^\^\}' "$ATOM")" 0
eq "atom has no push/fetch call" "$(grep -Ec 'git[^|]*(push|fetch|pull|remote update)' "$ATOM")" 0
eq "atom deletes only via one update-ref --no-deref -d compare-and-swap" "$(grep -v '^#' "$ATOM" | grep -c 'update-ref .*-d ')" 1
eq "the delete call never dereferences a symbolic ref" "$(grep -v '^#' "$ATOM" | grep -c 'update-ref --no-deref -d')" 1
eq "the delete call carries the verified old sha" "$(grep -c 'update-ref --no-deref -d "\$ref" "\$sha"' "$ATOM")" 1
eq "symbolic refs are read from for-each-ref" "$(grep -c "%(symref)" "$ATOM")" 1
eq "atom does not use branch -D" "$(grep -c 'branch -D' "$ATOM")" 0
eq "atom ignores SIGPIPE" "$(grep -c "^trap '' PIPE\$" "$ATOM")" 1

mksand() {
  mkdir -p "$1/tests" "$1/.scripts"
  cp "$GW" "$1/tests/"; cp "$VAULT/.scripts/prune_task_branches.sh" "$VAULT/.scripts/lib_epic.sh" "$VAULT/.scripts/lib_git_flow.sh" "$1/.scripts/"
}
run_gw() { (cd "$1" && /bin/bash tests/test_prune_task_branches.sh 2>&1); }
mksand "$TMP/sb0"; O="$(run_gw "$TMP/sb0")"; rc=$?
eq "gateway green on the real atom" "$rc" 0
mutate() { # <name> <sed-expr> [more sed-expr]
  mksand "$TMP/$1"; sed -E -e "$2" -e "${3:-s/^\$//}" "$TMP/$1/.scripts/prune_task_branches.sh" > "$TMP/$1.mut"; cat "$TMP/$1.mut" > "$TMP/$1/.scripts/prune_task_branches.sh"
  if cmp -s "$TMP/$1/.scripts/prune_task_branches.sh" "$VAULT/.scripts/prune_task_branches.sh"; then bad "RED $1: mutation did not apply"; return; fi
  local o r; o="$(run_gw "$TMP/$1")"; r=$?
  if [ "$r" -ne 0 ]; then ok "RED $1: gateway fails (exit $r)"; else bad "RED $1: gateway still green"; fi
}
mutate m_current 's/if \[\[ "\$ref" == "\$CURRENT" \]\]; then/if false; then/'
mutate m_worktree 's/if wt="\$\(worktree_of "\$ref"\)"; then/if false; then/'
mutate m_merged 's/git merge-base --is-ancestor "\$sha" "\$BASE_SHA"/false/'
mutate m_squash 's/if short="\$\(squash_landed "\$name" "\$sha"\)"; then/if false; then/'
mutate m_reused 's/grep -Fxq "Task-Commit: \$2"/grep -Fq "Task-Commit: "/' 's/--grep="Task-Commit: \$2"/--grep="Task-Commit: "/'
mutate m_name 's/grep -Fxq "Task-Branch: \$1"/true/'
mutate m_dryrun 's/elif \[\[ "\$DRY" -eq 1 \]\]; then/elif false; then/'
mutate m_outside 's/orch\/\?\*\|task\/\?\*\) ;;/*) ;;/'
mutate m_divider 's/ --no-divider//'
mutate m_tree 's/\[\[ "\$\(git rev-parse "\$c\^\{tree\}"\)" == "\$tree" \]\] \|\| continue/true/'
mutate m_cas 's/-d "\$ref" "\$sha"/-d "$ref"/'
mutate m_noderef 's/update-ref --no-deref -d/update-ref -d/'
mutate m_symref 's/if \[\[ -n "\$symref" \]\]; then/if false; then/'
mutate m_restore 's/git -c core.hooksPath=\/dev\/null update-ref "\$1" "\$3" ""/false/'
mutate m_wtrecheck 's/if wt="\$\(worktree_of "\$ref"\)"; then$/if false; then/'
mutate m_closed 's/^stdout_dead\(\) \{ die 2 .*$/stdout_dead() { return 0; }/'
mutate m_probe 's/^  \[\[ -e \/dev\/stdout \]\] \|\| return 1$/  :/'
mutate m_trap "s/^trap '' PIPE\$/:/"
mutate m_firstparent 's/git log --format=%H --fixed-strings/git log --first-parent --format=%H --fixed-strings/'
finish
