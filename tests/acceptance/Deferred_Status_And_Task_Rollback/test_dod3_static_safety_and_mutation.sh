#!/usr/bin/env bash
# DoD 3 (static safety): task_rollback.sh and dispatch_baseline.sh contain no git stash, whole-tree clean,
# reset --hard, push, forced/bare checkout. The checker is proven non-vacuous on doctored copies, and a
# mutant that drops the baseline exclusion is shown to break the scenario (so the scenario discriminates).
. "$(dirname "$0")/_lib.sh"
RB="$VAULT/.scripts/task_rollback.sh"; DB="$VAULT/.scripts/dispatch_baseline.sh"

# unsafe <file>: print offending non-comment lines
unsafe() {
  grep -v '^[[:space:]]*#' "$1" > "$TMP/nc"
  grep -F -e 'git stash' -e 'git clean' -e 'git reset' -e 'reset --hard' -e 'git push' -e 'checkout -f' "$TMP/nc"
  grep -E 'checkout[[:space:]]+\.([[:space:]]|$)' "$TMP/nc"
  grep -E 'checkout[[:space:]]+--([[:space:]]|$)' "$TMP/nc"
  true
}
for f in "$RB" "$DB"; do
  eq "no unsafe git form in $(basename "$f")" "$(unsafe "$f")" ""
  # other whole-tree / history-rewriting forms
  grep -v '^[[:space:]]*#' "$f" | grep -Eq 'git[^|;&]*[[:space:]](stash|clean|reset|push|restore[[:space:]]+\.|rebase|merge|pull|fetch|gc|prune)([[:space:]]|$)' \
    && bad "$(basename "$f") uses a forbidden git subcommand" || ok "$(basename "$f") uses no stash/clean/reset/push/rebase/merge/pull/gc"
  grep -v '^[[:space:]]*#' "$f" | grep -Eq 'rm[[:space:]]+(-[a-zA-Z]*r[a-zA-Z]*|--recursive)[[:space:]]+[^|;&]*(\$TOP|"\$TOP"|\$PWD|\.\.?/?["[:space:]]|/["[:space:]])' \
    && bad "$(basename "$f") recursively removes a repo directory" || ok "$(basename "$f") never rm -r's the repo or a directory"
done
grep -v '^[[:space:]]*#' "$RB" | grep -q 'checkout HEAD -- ' && ok "the explicit-path 'checkout HEAD -- <p>' form is present" || bad "explicit checkout form missing"
grep -v '^[[:space:]]*#' "$RB" | grep -E 'checkout' | grep -vq 'checkout HEAD -- "\$p"' && bad "a checkout other than the explicit per-path form exists" || ok "every checkout names HEAD and an explicit path"
grep -q "03_Brain" "$RB" && bad "task_rollback.sh mentions 03_Brain" || ok "task_rollback.sh contains no 03_Brain string"
grep -q "03_Brain" "$DB" && bad "dispatch_baseline.sh mentions 03_Brain" || ok "dispatch_baseline.sh contains no 03_Brain string"
grep -v '^[[:space:]]*#' "$RB" | grep -q 'emit_telemetry.sh" task_rollback' && ok "telemetry call (task_rollback) present" || bad "no telemetry call"

# checker non-vacuous: doctored copies are caught
for inj in 'git stash' 'git checkout .' 'git checkout -- a.txt' 'git reset --hard' 'git clean -fd' 'git push origin x' 'git checkout -f'; do
  { cat "$RB"; echo "$inj"; } > "$TMP/doctored"
  [ -n "$(unsafe "$TMP/doctored")" ] && ok "checker catches injected '$inj'" || bad "checker misses injected '$inj'"
done
{ cat "$RB"; echo "# git stash in a comment"; } > "$TMP/commented"
eq "checker ignores comment lines" "$(unsafe "$TMP/commented")" ""

# mutation RED: remove the baseline exclusion; the baseline-dirty files must then be rolled back (scenario detects it)
sed 's|grep -Fxv -f "\$WORK/baseline_set" "\$WORK/changed" > "\$WORK/scope"|cat "$WORK/changed" > "$WORK/scope"|' "$RB" > "$TMP/mut.sh"
cmp -s "$RB" "$TMP/mut.sh" && bad "mutation did not change the script (anchor moved?)" || ok "mutant differs from the original"
new_scenario mut; cp "$TMP/mut.sh" "$V/.scripts/task_rollback.sh"; chmod +x "$V/.scripts/task_rollback.sh"
cp "$R/d.txt" "$S/d.keep"; cp "$R/u_pre.txt" "$S/u.keep"
rb
if cmp -s "$S/d.keep" "$R/d.txt" && cmp -s "$S/u.keep" "$R/u_pre.txt"; then bad "RED: mutant without baseline exclusion still keeps d.txt and u_pre.txt (scenario does not discriminate)"; else ok "RED: mutant without baseline exclusion clobbers d.txt / u_pre.txt"; fi
finish
