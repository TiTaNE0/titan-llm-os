#!/usr/bin/env bash
# DoD 5 and scope: nothing under 03_Brain changed, atoms the task must not touch are unchanged, and the
# live Needs_Attention.md is byte-identical (checked by finish()). ACC_SKIP_GATEWAY=1: no nested gateway.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
cd "$VAULT" || exit 1
git rev-parse --verify -q "$RED_REF^{commit}" >/dev/null || fail "RED ref $RED_REF unavailable"
eq "git status clean for 03_Brain" "$(git status --porcelain -- 03_Brain)" ""
eq "no diff in 03_Brain versus HEAD" "$(git diff HEAD --name-only -- 03_Brain)" ""
git rev-parse --verify -q "63f4033^{commit}" >/dev/null || fail "landing commit 63f4033 unavailable"
eq "no 03_Brain change in this task's own commit (63f4033)" "$(git diff "$RED_REF" 63f4033 --name-only -- 03_Brain)" ""
eq "01_Projects untouched" "$(git status --porcelain -- 01_Projects)" ""
eq "resolve_attention.sh untouched" "$(git status --porcelain -- .scripts/resolve_attention.sh)" ""
eq "CODEMAP.md untouched" "$(git status --porcelain -- CODEMAP.md)" ""
eq "no new file under .scripts other than the sweep atom (untracked)" "$(git status --porcelain -- .scripts | grep '^??' | sed 's/^?? //')" ".scripts/sweep_attention.sh"
[ -x .scripts/sweep_attention.sh ] && pass "sweep atom is executable" || fail "sweep atom not executable"
for f in queue_attention stale_lock_scan sweep_attention; do /bin/bash -n ".scripts/$f.sh" && pass "bash -n $f" || fail "bash -n $f"; done
[ -x tests/test_attention_human_only.sh ] && pass "gateway test is executable" || fail "gateway test not executable"
case "$(sed -n 1,40p tests/test_attention_human_only.sh)" in *mktemp*) pass "gateway test builds mktemp fixtures" ;; *) fail "gateway test does not mention mktemp near the top" ;; esac
finish
