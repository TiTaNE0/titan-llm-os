#!/usr/bin/env bash
# DoD 2: the fresh-session / new-run-id-per-tick case with unpublished staging work closes cleanly.
. "$(dirname "$0")/_lib.sh"
R="$TMP/r"; mk_repo "$R" "$TMP/o.git"; add_staging "$R" push
printf 'u\n' > "$R/u.txt"; git -C "$R" add u.txt; git -C "$R" commit -q -m unpublished-staging-work
STG="$(rp "$R" staging)"; ORIG="$(rp "$R" origin/staging)"
for n in 1 2 3; do
  git -C "$R" switch -q --no-track -c "orch/run-1/T$n" "$( [ $n = 1 ] && echo staging || echo orch/run-1/T$((n-1)) )"
  printf 'c%s\n' $n >> "$R/x.txt"; git -C "$R" commit -q -am "T$n"
done
T3="$(rp "$R" orch/run-1/T3)"
dirty "$R" x.txt; B="$(snap "$R")"; ALLB="$(git -C "$R" rev-list --all | sort | shasum)"

ct "$R" T_Epic --run-id run-2
eq "pre-migration close refused exit 3" "$RC" 3
has "refusal names the migration tool" "$ERR" "migrate_run_chain.sh"
eq "refusal leaves stdout empty" "$OUT" ""
eq "refusal changed nothing" "$(snap "$R")" "$B"

(cd "$R" && bash "$S/audit_run_chains.sh" --repo "$R") > "$TMP/a" 2>&1; ARC=$?
eq "audit exit 1" "$ARC" 1
eq "audit one CHAIN line" "$(grep -c '^CHAIN:' "$TMP/a")" 1
has "audit chain has 3 branches" "$(cat "$TMP/a")" "branches=3"

(cd "$R" && bash "$S/migrate_run_chain.sh" --repo "$R" --epic "Epic - Sandbox") > "$TMP/m" 2>&1; MRC=$?
eq "migrate dry-run exit 0" "$MRC" 0
has "dry-run says dry-run" "$(cat "$TMP/m")" "MODE: dry-run"
eq "dry-run changed nothing" "$(snap "$R")" "$B"

(cd "$R" && bash "$S/migrate_run_chain.sh" --repo "$R" --epic "Epic - Sandbox" --write --source-persona Executioner) > "$TMP/m" 2>&1; MRC=$?
eq "migrate --write exit 0" "$MRC" 0
eq "epic branch at old chain tip" "$(rp "$R" epic/sandbox)" "$T3"
eq "run branches gone" "$(git -C "$R" for-each-ref refs/heads/orch | wc -l | tr -d ' ')" 0
eq "HEAD on epic branch" "$(hb "$R")" "epic/sandbox"
eq "no commit created or rewritten" "$(git -C "$R" rev-list --all | sort | shasum)" "$ALLB"
eq "dirty edit untouched" "$(git -C "$R" status --porcelain)" " M x.txt"
(cd "$R" && bash "$S/audit_run_chains.sh" --repo "$R") > "$TMP/a" 2>&1; eq "re-audit exit 0" "$?" 0

ct "$R" T_Epic --run-id run-2
eq "T4 close exit 0" "$RC" 0
eq "T4 squash parent is old chain tip" "$(rp "$R" epic/sandbox^)" "$T3"
dirty "$R" x.txt; ct "$R" T_Epic2 --run-id run-3
eq "T5 (fresh run id) exit 0" "$RC" 0
eq "T5 stacks on T4 squash" "$(nparents "$R" epic/sandbox)" 1
eq "local staging unchanged" "$(rp "$R" staging)" "$STG"
eq "origin staging unchanged" "$(rp "$R" origin/staging)" "$ORIG"
it "$R" T_Epic
eq "old Step 4.7 replay exit 0" "$RC" 0
has "replay already-integrated" "$OUT" "INTEGRATE_STATE=already-integrated"
finish
