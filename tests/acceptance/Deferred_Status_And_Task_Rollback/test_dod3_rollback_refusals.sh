#!/usr/bin/env bash
# DoD 3 + 5 (refusals): every refusal path leaves the repo exactly as it was (work tree, index, HEAD, refs, stash,
# postmortem dir), prints nothing on stdout, and uses the documented exit code. Each fault has a positive
# control: undo only the fault and the same rollback succeeds. Temp vaults and repos only.
. "$(dirname "$0")/_lib.sh"
mkshims
# Self-test of the checker: snap must notice a one-byte edit, a new untracked file, and a git add.
new_scenario selftest
gitc "$R" update-index -q --refresh; snap "$R" "$PM" > "$S/s0"
printf 'Q' >> "$R/out.txt"; snap "$R" "$PM" > "$S/s1"; cmp -s "$S/s0" "$S/s1" && bad "snap missed a one-byte edit" || ok "snap sees a one-byte edit"
cp "$S/pre/out.txt" "$R/out.txt"; snap "$R" "$PM" > "$S/s1"; cmp -s "$S/s0" "$S/s1" && ok "snap equal again after restoring" || bad "snap unstable"
printf 'x' > "$R/brand_new.txt"; snap "$R" "$PM" > "$S/s1"; cmp -s "$S/s0" "$S/s1" && bad "snap missed a new file" || ok "snap sees a new untracked file"
rm "$R/brand_new.txt"; gitc "$R" add a.txt; snap "$R" "$PM" > "$S/s1"; cmp -s "$S/s0" "$S/s1" && bad "snap missed a git add" || ok "snap sees a git add"
IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1

# refuse <name> <expected rc> <stderr substring|-> <pre-refresh fault> <post-refresh fault> <undo> <fault env> <bad args...>
refuse() {
  local name="$1" want="$2" msg="$3" pre="$4" post="$5" undo="$6" fenv="$7"; shift 7
  new_scenario "r_$name"; cp "$(ls "$V"/04_Logs/Orchestrator/Baselines/run-1/TaskX.baseline 2>/dev/null)" "$S/bl.orig" 2>/dev/null
  eval "$pre"; gitc "$R" update-index -q --refresh; eval "$post"
  snap "$R" "$PM" > "$S/snap.before"
  FAULT="$fenv" rbs "$@"
  snap "$R" "$PM" > "$S/snap.after"
  eq "[$name] exit code $want" "$RC" "$want"
  eq "[$name] stdout empty" "$OUT" ""
  [ "$msg" = "-" ] || has "[$name] stderr says why" "$ERR" "$msg"
  if diff "$S/snap.before" "$S/snap.after" >"$S/snap.diff"; then ok "[$name] repo and postmortem dir unchanged"; else bad "[$name] state changed: $(head -5 "$S/snap.diff" | tr '\n' '|')"; fi
  # positive control: remove only the fault
  eval "$undo"
  FAULT="" rbs
  eq "[$name] control: without the fault the rollback exits 0" "$RC" 0
}

BL() { echo "$V/04_Logs/Orchestrator/Baselines/run-1/TaskX.baseline"; }
refuse no_baseline 3 "no dispatch baseline" 'rm -f "$(BL)"' : 'mkdir -p "$(dirname "$(BL)")"; cp "$S/bl.orig" "$(BL)"' ""
refuse run_id_mismatch 3 "another run" 'sed -i.bak "s/^run_id: run-1/run_id: run-OTHER/" "$(BL)"; rm -f "$(BL).bak"' : 'cp "$S/bl.orig" "$(BL)"' ""
refuse task_mismatch 3 "another task" 'sed -i.bak "s/^task: TaskX/task: TaskOTHER/" "$(BL)"; rm -f "$(BL).bak"' : 'cp "$S/bl.orig" "$(BL)"' ""
refuse missing_head 3 "malformed" 'sed -i.bak "/^head: /d" "$(BL)"; rm -f "$(BL).bak"' : 'cp "$S/bl.orig" "$(BL)"' ""
refuse bad_header 3 "malformed" 'sed -i.bak "1s/.*/# something else/" "$(BL)"; rm -f "$(BL).bak"' : 'cp "$S/bl.orig" "$(BL)"' ""
refuse other_repo 3 "another repo" 'sed -i.bak "s|^repo: .*|repo: /nowhere/else|" "$(BL)"; rm -f "$(BL).bak"' : 'cp "$S/bl.orig" "$(BL)"' ""
refuse head_moved 3 "HEAD moved" 'gitc "$R" commit -q --allow-empty -m later' : 'gitc "$R" reset -q --soft HEAD~1' ""
refuse merge_head 3 "MERGE_HEAD" : 'cp "$R/.git/refs/heads/$(gitc "$R" rev-parse --abbrev-ref HEAD)" "$R/.git/MERGE_HEAD"' 'rm -f "$R/.git/MERGE_HEAD"' ""
refuse index_lock 3 "index.lock" : ': > "$R/.git/index.lock"' 'rm -f "$R/.git/index.lock"' ""
refuse rebase_dir 3 "rebase" : 'mkdir "$R/.git/rebase-merge"' 'rmdir "$R/.git/rebase-merge"' ""
refuse pm_dir_is_file 3 "cannot write patch" : ': > "$S/pmfile"' ': > /dev/null' "" --postmortem-dir "$TMP/r_pm_dir_is_file/pmfile"
[ -f "$TMP/r_pm_dir_is_file/pmfile" ] && ok "[pm_dir_is_file] the regular file is still a regular file" || bad "pmfile gone"
if [ "$IS_ROOT" = 0 ]; then
  refuse pm_dir_readonly 3 "cannot write patch" : 'mkdir -p "$PM"; chmod 555 "$PM"' 'chmod 755 "$PM"' ""
else echo "skip: read-only postmortem dir (running as root)"; fi
refuse apply_check_fails 3 "verification failed" : : : applycheck
refuse wrong_persona 4 "Executioner" : : : "" --source-persona Architect
refuse worker_caller_role 4 "worker-class" : : : "" --caller-role builder
refuse missing_run_id 3 "missing" : : : "" --run-id ""
refuse task_file_missing 1 "task file not found" : : : "" --task-path "$TMP/nope.md"

# newline in a path name: guarded before any line-based processing
new_scenario nl
printf 'victim-orig\n' > "$R/victim.log"
printf 'u\n' > "$R/$(printf 'victim.log\nx.txt')"
gitc "$R" update-index -q --refresh
snap "$R" "$PM" > "$S/snap.before"
rb
snap "$R" "$PM" > "$S/snap.after"
eq "[newline] exit code 3" "$RC" 3
eq "[newline] stdout empty" "$OUT" ""
has "[newline] stderr names newline" "$ERR" "newline"
diff "$S/snap.before" "$S/snap.after" >/dev/null && ok "[newline] repo and postmortem dir unchanged" || bad "[newline] state changed"
eq "[newline] the ignored victim.log keeps its bytes" "$(cat "$R/victim.log")" "victim-orig"
exists "[newline] the newline-named file is left in place" "$R/$(printf 'victim.log\nx.txt')"
absent "[newline] no x.txt created from the fragment" "$R/x.txt"
rm -f "$R/$(printf 'victim.log\nx.txt')"
rb
eq "[newline] control: without the newline-named file the rollback exits 0" "$RC" 0
eq "[newline] control: victim.log untouched" "$(cat "$R/victim.log")" "victim-orig"
# carriage return in a name is refused as well
new_scenario cr
printf 'u\n' > "$R/$(printf 'cr\rname.txt')"; gitc "$R" update-index -q --refresh
snap "$R" "$PM" > "$S/snap.before"; rb; snap "$R" "$PM" > "$S/snap.after"
eq "[carriage return] exit 3" "$RC" 3
diff "$S/snap.before" "$S/snap.after" >/dev/null && ok "[carriage return] state unchanged" || bad "[carriage return] state changed"

# refusals with exactly one allowed difference
new_scenario coll
gitc "$R" update-index -q --refresh; snap "$R" "$PM" > "$S/snap.before"
FAULT=collision rbs
snap "$R" "$PM" > "$S/snap.after"
eq "[publish collision] exit 3" "$RC" 3
eq "[publish collision] stdout empty" "$OUT" ""
eq "[publish collision] work tree, index, HEAD and refs unchanged" "$(grep -v '^pm ' "$S/snap.before")" "$(grep -v '^pm ' "$S/snap.after")"
eq "[publish collision] only the injected empty file is in the postmortem dir" "$(ls -A "$PM" | wc -l | tr -d ' ')" 1
[ -f "$PM/$(ls -A "$PM" | head -1)" ] && [ ! -s "$PM/$(ls -A "$PM" | head -1)" ] && ok "[publish collision] that file still exists and is zero bytes (not deleted)" || bad "[publish collision] the pre-existing file was removed or changed"
rm -f "$PM"/*; FAULT="" rbs
eq "[publish collision] control: no collision, exit 0" "$RC" 0

new_scenario conc
gitc "$R" update-index -q --refresh; snap "$R" "$PM" > "$S/snap.before"; cp "$R/a.txt" "$S/a.before"
FAULT=concurrent rbs
snap "$R" "$PM" > "$S/snap.after"
eq "[concurrent edit] exit 3" "$RC" 3
eq "[concurrent edit] stdout empty" "$OUT" ""
eq "[concurrent edit] nothing but a.txt differs" "$(diff "$S/snap.before" "$S/snap.after" | grep '^[<>]' | grep -vc ' \./a\.txt$')" 0
printf 'X' | cat "$S/a.before" - | cmp -s - "$R/a.txt" && ok "[concurrent edit] a.txt differs by exactly the one injected byte" || bad "[concurrent edit] a.txt unexpected"
eq "[concurrent edit] published patch removed" "$(ls -A "$PM" | wc -l | tr -d ' ')" 0
exists "[concurrent edit] nothing reverted: n.txt still there" "$R/n.txt"
absent "[concurrent edit] nothing reverted: c.txt still deleted" "$R/c.txt"
FAULT="" rbs
eq "[concurrent edit] control: no concurrent edit, exit 0" "$RC" 0

# a revert step fails AFTER the patch was saved: exit 2, only ROLLBACK_PATCH printed, patch intact
new_scenario e2
FAULT=checkoutfail rbs
eq "[revert failure] exit 2" "$RC" 2
eq "[revert failure] stdout is exactly one ROLLBACK_PATCH line" "$(printf '%s\n' "$OUT" | grep -c '^ROLLBACK_PATCH=/')" 1
eq "[revert failure] no other stdout line" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" 1
P="$(patch_of)"; exists "[revert failure] the saved patch exists" "$P"
has "[revert failure] stderr names the patch" "$ERR" "$P"
grep -q 'a.txt' "$P" && grep -q 'n.txt' "$P" && ok "[revert failure] patch holds the full diff" || bad "[revert failure] patch incomplete"
finish
