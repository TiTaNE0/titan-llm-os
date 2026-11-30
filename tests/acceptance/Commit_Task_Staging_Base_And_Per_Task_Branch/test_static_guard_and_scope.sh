#!/usr/bin/env bash
# DoD 3/4: no push/merge/stash/reset/checkout in code lines; bash 3.2 syntax; scope of change.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
cd "$VAULT"
/bin/bash -n .scripts/commit_task.sh && pass "bash 3.2 parses" || fail "syntax"
if grep -v '^[[:space:]]*#' .scripts/commit_task.sh | sed -e 's/rebase-merge//g' -e 's/merge-base//g' | grep -nEw 'push|merge|stash|reset|fetch|ls-remote|checkout'; then fail "forbidden verb in code line"; else pass "no forbidden verbs"; fi
USAGE="$(sed -n '/^usage()/,/^}/p' .scripts/commit_task.sh)"
case "$USAGE" in *'task/<slug>'*) case "$USAGE" in *'epic/'*) pass "usage text describes the integration branch";; *) fail "usage text lacks epic/";; esac;; *) fail "usage text lacks task/<slug>";; esac
if git diff --name-only HEAD -- 03_Brain | grep -v '^03_Brain/Tool_Registry.md$' | grep .; then fail "03_Brain changed"; else pass "no builder change in 03_Brain"; fi
finish
