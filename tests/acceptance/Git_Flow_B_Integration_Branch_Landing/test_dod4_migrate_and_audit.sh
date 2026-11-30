#!/usr/bin/env bash
# DoD 4: migration tool (dry-run default, no commit rewritten) and audit script, in sandbox repos only.
. "$(dirname "$0")/_lib.sh"
mig() { local r="$1"; shift; (cd "$r" && bash "$S/migrate_run_chain.sh" --repo "$r" "$@") >"$TMP/o" 2>"$TMP/e"; RC=$?; OUT="$(cat "$TMP/o")"; ERR="$(cat "$TMP/e")"; }
aud() { (cd "$TMP" && bash "$S/audit_run_chains.sh" "$@") >"$TMP/o" 2>"$TMP/e"; RC=$?; OUT="$(cat "$TMP/o")"; ERR="$(cat "$TMP/e")"; }
chain() { # <repo> <run> <n>: stack n run branches from the current main tip, HEAD back on main
  local i prev=main
  for i in $(seq 1 "$3"); do git -C "$1" switch -q --no-track -c "orch/$2/T$i" "$prev"; printf '%s%s\n' "$2" $i >> "$1/f_$2.txt"; git -C "$1" add -A; git -C "$1" commit -q -m "$2 T$i"; prev="orch/$2/T$i"; done
  git -C "$1" switch -q main
}
R="$TMP/r"; mk_repo "$R"; chain "$R" a 2
ALL="$(git -C "$R" rev-list --all | sort | shasum)"; B="$(snap "$R")"
mig "$R" --epic "Epic - Sandbox"
eq "default is dry-run, exit 0" "$RC" 0; has "MODE dry-run" "$OUT" "MODE: dry-run"; has "PLAN create" "$OUT" "PLAN: create epic/sandbox"
eq "dry-run changes nothing" "$(snap "$R")" "$B"
mig "$R" --epic "Epic - Sandbox" --write
eq "--write without persona is E4" "$RC" 4; eq "write-refusal changes nothing" "$(snap "$R")" "$B"
mig "$R" --epic "Epic - Sandbox" --write --source-persona Executioner --caller-role builder
eq "worker caller role is E4" "$RC" 4; eq "worker refusal changes nothing" "$(snap "$R")" "$B"
mig "$R" --epic none; eq "--epic none E3" "$RC" 3
mig "$R" --epic x --branch epic/x; eq "both args E3" "$RC" 3
mig "$R" --branch feature/x; eq "--branch feature/x E3" "$RC" 3
mig "$R"; eq "neither arg E3" "$RC" 3
mig "$R" --epic "[[Epic - Sandbox|alias]]"; has "alias link resolves" "$OUT" "epic/sandbox"
eq "all refusals changed nothing" "$(snap "$R")" "$B"

# diverged epic branch
git -C "$R" switch -q --no-track -c epic/sandbox main; printf 'd\n' > "$R/dv.txt"; git -C "$R" add dv.txt; git -C "$R" commit -q -m dv; git -C "$R" switch -q main
B2="$(snap "$R")"; mig "$R" --epic "Epic - Sandbox" --write --source-persona Executioner
eq "diverged epic branch E3" "$RC" 3; eq "diverged changed nothing" "$(snap "$R")" "$B2"
git -C "$R" branch -q -D epic/sandbox

# write with HEAD on tip, then idempotent re-run
git -C "$R" switch -q orch/a/T2; TIP="$(rp "$R" HEAD)"
mig "$R" --epic "Epic - Sandbox" --write --source-persona Executioner
eq "write exit 0" "$RC" 0; has "MODE write" "$OUT" "MODE: write"
eq "epic at tip" "$(rp "$R" epic/sandbox)" "$TIP"; eq "HEAD moved" "$(hb "$R")" "epic/sandbox"
eq "members deleted" "$(git -C "$R" for-each-ref refs/heads/orch | wc -l | tr -d ' ')" 0
eq "no commit rewritten (rev-list --all identical)" "$(git -C "$R" rev-list --all | sort | shasum)" "$ALL"
mig "$R" --epic "Epic - Sandbox"; eq "re-run NOTHING exit 0" "$RC" 0; has "NOTHING line" "$OUT" "NOTHING:"
eq "epic/ branch alone is not a chain (audit)" "$( (cd "$R" && bash "$S/audit_run_chains.sh" --repo "$R" | tail -1) )" "AUDIT: repos=1 chains=0 errors=0"

# two tips, --tip, non-tip HEAD
R2="$TMP/r2"; mk_repo "$R2"; chain "$R2" a 2; chain "$R2" b 1
mig "$R2" --epic "Epic - Sandbox" --write --source-persona Executioner
eq "two tips E3" "$RC" 3; has "lists both tips" "$ERR" "orch/a/T2"; has "lists both tips (b)" "$ERR" "orch/b/T1"
git -C "$R2" switch -q orch/a/T1; B3="$(snap "$R2")"
mig "$R2" --epic "Epic - Sandbox" --tip orch/a/T2 --write --source-persona Executioner
eq "HEAD on non-tip member E3" "$RC" 3; has "names the tip" "$ERR" "orch/a/T2"; eq "nothing changed" "$(snap "$R2")" "$B3"
git -C "$R2" switch -q main
mig "$R2" --epic "Epic - Sandbox" --tip orch/a/T2 --write --source-persona Executioner
eq "--tip write exit 0" "$RC" 0
eq "only chosen chain deleted" "$(git -C "$R2" for-each-ref --format='%(refname:short)' refs/heads/orch)" "orch/b/T1"

# audit
SR="$TMP/sr"; mkdir -p "$SR"; mk_repo "$SR/proj_chain"; chain "$SR/proj_chain" a 2
mk_repo "$SR/proj_clean"; mk_repo "$SR/other_repo"
ln -s "$V" "$SR/proj_chain/.vault_link"; ln -s "$V" "$SR/proj_clean/.vault_link"
git -C "$SR/proj_clean" branch -q orch/z/onbase main
mk_repo "$V.repo"; : # vault repo itself is only audited when it is a git toplevel
aud --search-root "$SR"
eq "audit exit 1 with a chain" "$RC" 1
has "CHAIN line format" "$OUT" "CHAIN: $SR/proj_chain tip=orch/a/T2 sha="
has "chain counts" "$OUT" "branches=2 ahead=2"
has "clean project listed" "$OUT" "REPO: $SR/proj_clean base=main chains=0"
hasnt "repo without .vault_link skipped" "$OUT" "other_repo"
hasnt "run branch already on base not reported" "$OUT" "orch/z/onbase"
has "summary line" "$(printf '%s\n' "$OUT" | tail -1)" "AUDIT: repos="
B4="$(snap "$SR/proj_chain")"; : > "$GIT_CALLS"; aud --repo "$SR/proj_chain"; CALLS="$(cat "$GIT_CALLS")"
eq "audit changes nothing" "$(snap "$SR/proj_chain")" "$B4"
BAD="$(printf '%s\n' "$CALLS" | grep -Ev '^(-C [^ ]+ )?(rev-parse|show-ref|for-each-ref|merge-base|rev-list|symbolic-ref) ' | grep -v '^$' | head -3)"
eq "audit invokes read subcommands only" "$BAD" ""
aud --repo "$TMP/not_a_repo"; eq "non-repo with no chain exit 2" "$RC" 2; has "ERROR line" "$OUT" "ERROR: "
aud --bogus; eq "unknown flag exit 2" "$RC" 2
finish
