#!/usr/bin/env bash
# Gateway for Git flow E: the kernel text states the epic branch git model of
# [[Epic - Git flow on epic branches]] (System_Agents 1.3 defines the ten rules once,
# the other sections refer to them, /publish is registered), Welcome.md and Tool_Registry
# follow, and the retired run-id stacking / auto_integrate_projects text is gone.
# Read-only on the vault; the RED controls work on copies in a mktemp dir.
# Fast and hermetic: no suite loops, so there is nothing to skip and no skip env is named here.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SA="$REPO_ROOT/03_Brain/System_Agents.md"
TR="$REPO_ROOT/03_Brain/Tool_Registry.md"
WE="$REPO_ROOT/Welcome.md"
NAT="$REPO_ROOT/00_Templates/Needs_Attention_Template.md"
CFG="$REPO_ROOT/00_Templates/Orchestrator_Config_Template.yaml"
SMOKE="$REPO_ROOT/tests/smoke_orchestrator_tick.sh"
NOTE='/graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.'
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
has() { grep -qF -- "$2" "$1" && pass "$3" || fail "$3"; }
lacks() { grep -qF -- "$2" "$1" && fail "$3" || pass "$3"; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# Section from a line starting with $2 up to the next heading of level <= $3 ('##' or '###').
section() {
  awk -v h="$2" -v lvl="$3" '
    index($0, h) == 1 { on = 1; print; next }
    on && lvl == "###" && /^##(#)? / { exit }
    on && lvl == "##" && /^## / { exit }
    on' "$1"
}

# Rules block of 1.3: from the Git flow bullet up to the next 1.3 bullet that starts a line.
rules_block() { awk 'index($0, "- **Git flow (epic branches") == 1 { on = 1; print; next } on && /^- \*\*/ { exit } on' "$1"; }

RETIRED='auto_integrate_projects
orch/<run-id>
.integrate_retry
integrate retry
.integrate_dispatched
E5 = transient
Release PR staging→default
Graduate_Staging_Integration_Kernel'

# Prints the retired strings found in $1, one per line; empty when clean.
retired_in() {
  local f="$1" s
  while IFS= read -r s; do
    [ -n "$s" ] && grep -qF -- "$s" "$f" && printf '%s\n' "$s"
  done <<EOF
$RETIRED
EOF
  return 0
}

# Prints the missing rule headings of the rules block in $1; empty when all ten are there.
missing_rules() {
  local blk="$TMP/blk.$$" r
  rules_block "$1" > "$blk"
  for r in '1. **Integration branch.**' '2. **Epic field is mandatory.**' '3. **Epic branch.**' \
           '4. **Task.**' '5. **Projects without staging.**' '6. **Drift.**' '7. **Publication**' \
           '8. **Backup push.**' '9. **Cleanup and switching.**' '10. **Nothing stays outside a commit.**'; do
    grep -qF -- "$r" "$blk" || printf '%s\n' "$r"
  done
  rm -f "$blk"
  return 0
}

# --- (a) 1.3 defines the ten rules once ---------------------------------------
S13="$TMP/s13"; section "$SA" '### 1.3' '###' > "$S13"
[ -s "$S13" ] && pass "1.3 section found" || fail "1.3 section found"
has "$S13" '- **Git flow (epic branches' "1.3 carries the Git flow bullet"
m="$(missing_rules "$SA")"; [ -z "$m" ] && pass "rules 1-10 present in 1.3" || fail "rules missing in 1.3: $m"
RB="$TMP/rb"; rules_block "$SA" > "$RB"
for p in 'Absence never means standalone' 'never a rebase' 'never pushes or merges the default branch and never merges a PR' \
         'never forced' 'A published epic is never reopened' 'clean index and no untracked files outside the ignore rules' \
         'Nothing is pushed.' 'queued once per base-branch tip' 'tail mode'; do
  has "$RB" "$p" "rules block states: $p"
done
eq_count="$(grep -cF -- '- **Git flow (epic branches' "$SA")"
[ "$eq_count" = 1 ] && pass "rules defined exactly once" || fail "rules defined $eq_count times"

# --- (b) retired text is gone from the kernel and the registry ----------------
r="$(retired_in "$SA")"; [ -z "$r" ] && pass "System_Agents has no retired text" || fail "System_Agents still has: $r"
r="$(retired_in "$TR")"; [ -z "$r" ] && pass "Tool_Registry has no retired text" || fail "Tool_Registry still has: $r"
lacks "$TR" 'Step 4a' "Tool_Registry has no Step 4a"
CT="$TMP/ct"; section "$TR" '### `commit_task`' '###' > "$CT"
IT="$TMP/it"; section "$TR" '### `integrate_task`' '###' > "$IT"
lacks "$CT" 'orch/<run-id>/<slug>' "commit_task has no run-id branch rule"
has "$CT" 'never chooses a branch' "commit_task: run id never chooses a branch"
has "$CT" 'Never pushes' "commit_task never pushes"
lacks "$IT" 'pushes `staging`' "integrate_task does not push staging"
has "$IT" 'Never fetches, pushes' "integrate_task is local-only"
has "$IT" 'Exit 5 is retired' "integrate_task exit 5 retired"

# --- (c) sections refer to the rules ------------------------------------------
S14="$TMP/s14"; section "$SA" '### 1.4' '###' > "$S14"
has "$S14" '§ 1.3 Git flow rule 4' "1.4 close-gate refers to rule 4"
CL="$TMP/cl"; section "$SA" '### `/close_task' '###' > "$CL"
has "$CL" '§ 1.3 Git flow rules 1 and 4' "/close_task commit refers to rules 1 and 4"
has "$CL" 'publish(mode=backup' "/close_task runs the backup push"
has "$CL" 'for every close in a staging project' "/close_task integrates every staging close"
NT="$TMP/nt"; section "$SA" '### `/new_task' '###' > "$NT"
head -n 1 "$NT" | grep -qF 'epic' && pass "/new_task heading carries the epic argument" || fail "/new_task heading carries the epic argument"
has "$NT" 'epic=<epic task title|none>' "/new_task passes epic to create_task"
has "$NT" '§ 1.3 Git flow rule 2' "/new_task refers to rule 2"
EX="$TMP/ex"; section "$SA" '### `/execute_task' '###' > "$EX"
has "$EX" '5.7. **Integration branch:** `Invoke: epic_switch_check(task_path)`' "/execute_task Step 5.7 switch check"
has "$EX" '§ 1.3 Git flow rules 3 and 9' "/execute_task 5.7 refers to rules 3 and 9"
OT="$TMP/ot"; section "$SA" '### `/orchestrator_tick' '###' > "$OT"
has "$OT" '`drift_check`, § 1.3 Git flow rule 6' "/orchestrator_tick runs the drift check"
has "$OT" 'The tick never publishes' "/orchestrator_tick never publishes"
has "$OT" 'Every resume rebuilds from Step 1.' "/orchestrator_tick has no resume shortcut"

# --- (d) /publish is registered and listed ------------------------------------
PB="$TMP/pb"; section "$SA" '### `/publish' '###' > "$PB"
[ -s "$PB" ] && pass "/publish entry in section 7" || fail "/publish entry in section 7"
has "$PB" 'Invoke: publish(mode, project, epic' "/publish invokes the publish atom"
has "$PB" 'Never run by `/orchestrator_tick`' "/publish never run by a tick"
has "$WE" '`/publish epic [[Epic]]`' "Welcome lists /publish"
has "$WE" '`/new_task [Title] for [[Project]] epic [[Epic]]`' "Welcome /new_task carries the epic argument"

# --- (e) Tool_Registry contracts ----------------------------------------------
for t in publish drift_check epic_switch_check migrate_run_chain audit_run_chains backfill_epic_field; do
  has "$TR" "### \`$t\`" "Tool_Registry registers $t"
done
QA="$TMP/qa"; section "$TR" '### `queue_attention`' '###' > "$QA"
has "$QA" 'drift_conflict, publish_gate' "queue_attention lists the new states"
has "$TR" '`epic: str`' "create_task takes the epic argument"

# --- (f) templates and smoke test ----------------------------------------------
NAT_STATES="spec_gate close_gate retries_exhausted no_progress orphaned_lock panel_escalate retro_promote drift_conflict publish_gate human_only"

# Prints the states given as arguments in the template's format: `a | b | c`.
state_list() {
  local acc="" t
  for t in "$@"; do acc="${acc:+$acc | }$t"; done
  printf '`%s`' "$acc"
}

NAT_FULL="$(state_list $NAT_STATES)"
has "$NAT" "$NAT_FULL" "Needs_Attention template lists the new states"
lacks "$CFG" 'auto_integrate_projects' "config template has no auto_integrate_projects"
lacks "$SMOKE" 'auto_integrate_projects' "smoke test pins no auto_integrate_projects"

# --- (g) approval notes ---------------------------------------------------------
n="$(grep -cF -- "$NOTE" "$SA")"; [ "$n" -ge 10 ] && pass "System_Agents carries the approval note ($n)" || fail "System_Agents approval notes: $n (want >= 10)"
n="$(grep -cF -- "$NOTE" "$TR")"; [ "$n" -ge 8 ] && pass "Tool_Registry carries the approval note ($n)" || fail "Tool_Registry approval notes: $n (want >= 8)"
has "$RB" "$NOTE" "rules block carries the approval note"

# --- (h) project-agnostic rule text ----------------------------------------------
GEN="$TMP/gen"; cat "$RB" "$PB" > "$GEN"
hit=""
for p in "$REPO_ROOT"/01_Projects/*.md; do
  name="$(basename "$p" .md)"
  grep -qiF -- "$name" "$GEN" && hit="$hit $name"
done
[ -z "$hit" ] && pass "rules and /publish name no project" || fail "project names in rules or /publish:$hit"
if grep -qiwE 'vercel|netlify|heroku|railway|cloudflare|vps|github|gitlab|systemctl|rsync|scp|gh' "$GEN"; then
  fail "rules or /publish name a hosting provider or deploy command"
else
  pass "rules and /publish name no hosting provider or deploy command"
fi

# --- (i) RED controls: the checks fail on tampered copies ------------------------
cp "$SA" "$TMP/sa_red1"; printf '\nOrchestrator closes integrate only `auto_integrate_projects`.\n' >> "$TMP/sa_red1"
[ -n "$(retired_in "$TMP/sa_red1")" ] && pass "RED: re-inserted retired text is detected" || fail "RED: re-inserted retired text is detected"
grep -vF -- '6. **Drift.**' "$SA" > "$TMP/sa_red2"
[ -n "$(missing_rules "$TMP/sa_red2")" ] && pass "RED: a removed rule is detected" || fail "RED: a removed rule is detected"
for s in $NAT_STATES; do
  rest=""; for t in $NAT_STATES; do [ "$t" = "$s" ] || rest="$rest $t"; done
  mutated="$(state_list $rest)"
  awk -v a="$NAT_FULL" -v b="$mutated" '{ i = index($0, a); if (i) $0 = substr($0, 1, i - 1) b substr($0, i + length(a)); print }' "$NAT" > "$TMP/nat_red_$s"
  if grep -qF -- "$mutated" "$TMP/nat_red_$s" && ! grep -qF -- "$NAT_FULL" "$TMP/nat_red_$s"; then
    pass "RED: template without $s is detected"
  else
    fail "RED: template without $s is detected"
  fi
done

[ "$FAILS" -eq 0 ] && { echo "ALL GREEN"; exit 0; } || { echo "$FAILS check(s) failed"; exit 1; }
