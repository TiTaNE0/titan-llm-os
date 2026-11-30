#!/usr/bin/env bash
# DoD 3: human and Orchestrator closes give identical refs; nothing is pushed; auto_integrate_projects is not read.
. "$(dirname "$0")/_lib.sh"
mk_fix() { # <dir> : staging repo with origin, HEAD on staging, dirty x.txt
  mk_repo "$1" "$1.git"; add_staging "$1" push; dirty "$1" x.txt; printf 'fixed\n' > "$1/x.txt"; }
fp() { # <repo> <integ>: comparable fingerprint
  { git -C "$1" for-each-ref --format='%(refname)' | sort; git -C "$1" symbolic-ref HEAD
    git -C "$1" rev-parse "$2^{tree}" "$2^"; git -C "$1" log -1 --format=%s "$2"
    git -C "$1" show --name-only --format= "$2"; } | shasum | cut -d' ' -f1; }
F="$TMP/f"; mk_fix "$F"; cp -R "$F" "$TMP/f_hi"; cp -R "$F" "$TMP/f_h"; cp -R "$F" "$TMP/f_oi"; cp -R "$F" "$TMP/f_o"
for d in f_hi f_h f_oi f_o; do git -C "$TMP/$d" remote set-url origin "$TMP/f.git"; done
ORIGB="$(git -C "$TMP/f.git" for-each-ref | shasum)"
# setup pushes; observe only the closes
rm -f "$TMP/pre_push_fired"; : > "$GIT_CALLS"
for k in h o; do mk_repo "$TMP/n_$k"; done; : > "$GIT_CALLS"
printf 'auto_integrate_projects: [P]\n' > "$V/Orchestrator_Config.yaml"
ct "$TMP/f_hi" T_Epic; eq "human+integrate close" "$RC" 0; it "$TMP/f_hi" T_Epic; eq "integrate exit 0" "$RC" 0
ct "$TMP/f_oi" T_Epic --run-id r9; eq "orch+integrate close" "$RC" 0; it "$TMP/f_oi" T_Epic; eq "integrate exit 0 (orch)" "$RC" 0
printf 'auto_integrate_projects: []\n' > "$V/Orchestrator_Config.yaml"
ct "$TMP/f_h" T_Epic; eq "human close only" "$RC" 0
ct "$TMP/f_o" T_Epic --run-id r9; eq "orch close only" "$RC" 0
A="$(fp "$TMP/f_hi" epic/sandbox)"
eq "human == human only" "$(fp "$TMP/f_h" epic/sandbox)" "$A"
eq "human == orch+integrate" "$(fp "$TMP/f_oi" epic/sandbox)" "$A"
eq "human == orch only" "$(fp "$TMP/f_o" epic/sandbox)" "$A"
has "orch squash carries run line only in body" "$(git -C "$TMP/f_o" log -1 --format=%B epic/sandbox)" "Orchestrator run: r9"

# epic none, no staging: human vs orchestrator
for k in h o; do dirty "$TMP/n_$k" z.txt; printf 'fixed\n' > "$TMP/n_$k/z.txt"; done
ct "$TMP/n_h" T_None; ct "$TMP/n_o" T_None --run-id r9
eq "none/no-staging human == orch refs" "$(fp "$TMP/n_o" task/T_None)" "$(fp "$TMP/n_h" task/T_None)"

# nothing pushed
eq "origin refs unchanged" "$(git -C "$TMP/f.git" for-each-ref | shasum)" "$ORIGB"
[ ! -e "$TMP/pre_push_fired" ] && pass "pre-receive hook never fired" || fail "something was pushed"
CALLS="$(cat "$GIT_CALLS")"
for w in push fetch ls-remote pull; do
  if printf '%s\n' "$CALLS" | grep -Eq "^(-C [^ ]+ )?$w( |$)"; then fail "git $w was invoked"; else pass "no git $w invoked"; fi
done
eq "gh never invoked" "$(cat "$GH_LOG")" ""

# auto_integrate_projects never read by any vault script
if grep -l auto_integrate_projects "$VAULT"/.scripts/*.sh >/dev/null 2>&1; then fail "a script mentions auto_integrate_projects"; else pass "no script mentions auto_integrate_projects"; fi
finish
