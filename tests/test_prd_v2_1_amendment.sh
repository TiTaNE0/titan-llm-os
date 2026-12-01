#!/usr/bin/env bash
# Gateway for [[Orchestrator_PRD_v2_1_Amendment]]: 00_Inbox/Orchestrator_PRD_v2.md carries the
# v2.1 amendment (resolution ladder, queue narrowed to human_only and retro_promote, lanes,
# housekeeping, responsibility matrix, decision memory, dated changelog). The checks pin anchor
# phrases per section; rewording an anchor in a later PRD edit turns this red on purpose, so
# update the test together with the PRD.
# Read-only on the vault; the RED controls work on copies in a mktemp dir.
# Fast and hermetic (no git, no network, no suite loops), so there is no skip env to name.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PRD="$REPO_ROOT/00_Inbox/Orchestrator_PRD_v2.md"
KERNEL="$REPO_ROOT/03_Brain/System_Agents.md"
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# Section from the line starting with $2 up to the next heading of level <= $3 ('##' or '###').
section() {
  awk -v h="$2" -v lvl="$3" '
    index($0, h) == 1 { on = 1; print; next }
    on && lvl == "###" && /^##(#)? / { exit }
    on && lvl == "##" && /^## / { exit }
    on' "$1"
}

# Lines after the dated v2.1 changelog line, up to the next line starting "- " at column 1.
v21_block() {
  awk '
    on && /^- / { exit }
    on { print; next }
    /^- v2\.1 \([0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\)/ { on = 1 }'
}

# check_prd <file> [verbose]: runs every anchor check, returns the number of failed checks
# (capped at 255). Silent unless verbose=1, so the RED controls can reuse it on copies.
CP_FAILS=0; CP_VERBOSE=0
cp_pass() { if [ "$CP_VERBOSE" = 1 ]; then echo "PASS: $1"; fi; }
cp_fail() { CP_FAILS=$((CP_FAILS + 1)); if [ "$CP_VERBOSE" = 1 ]; then echo "FAIL: $1"; fi; }
v_has() { # <text> <label> <phrase>
  case "$1" in *"$3"*) cp_pass "$2 has: $3";; *) cp_fail "$2 has: $3";; esac
}
v_lacks() {
  case "$1" in *"$3"*) cp_fail "$2 lacks: $3";; *) cp_pass "$2 lacks: $3";; esac
}
v_nonempty() {
  if [ -n "$1" ]; then cp_pass "$2 section is non-empty"; else cp_fail "$2 section is non-empty"; fi
}

check_prd() {
  local f="$1" p
  CP_FAILS=0; CP_VERBOSE="${2:-0}"
  local ALL FM S2 S3 S43 S44 S45 S5 S6 S11 S12 S13 S14 S15 SCL BLK
  ALL="$(cat "$f")"
  FM="$(awk 'NR == 1 && /^---$/ { on = 1; next } on && /^---$/ { exit } on' "$f")"
  S2="$(section "$f" '## 2.' '##')";   S3="$(section "$f" '## 3.' '##')"
  S43="$(section "$f" '### 4.3' '###')"; S44="$(section "$f" '### 4.4' '###')"
  S45="$(section "$f" '### 4.5' '###')"
  S5="$(section "$f" '## 5.' '##')";   S6="$(section "$f" '## 6.' '##')"
  S11="$(section "$f" '## 11.' '##')"; S12="$(section "$f" '## 12. Lanes' '##')"
  S13="$(section "$f" '## 13. Housekeeping' '##')"
  S14="$(section "$f" '## 14. Responsibility Matrix' '##')"
  S15="$(section "$f" '## 15. Decision Memory' '##')"
  SCL="$(section "$f" '## Changelog' '##')"
  BLK="$(v21_block <<<"$SCL")"

  # Whole file and frontmatter.
  case $'\n'"$FM"$'\n' in *$'\nversion: 2.1\n'*) cp_pass "frontmatter has version: 2.1";; *) cp_fail "frontmatter has version: 2.1";; esac
  v_lacks "$ALL" "file" 'deferred to v2.1'

  v_nonempty "$S2" '## 2.'; v_nonempty "$S3" '## 3.'; v_nonempty "$S43" '### 4.3'
  v_nonempty "$S44" '### 4.4'; v_nonempty "$S45" '### 4.5'; v_nonempty "$S5" '## 5.'
  v_nonempty "$S6" '## 6.'; v_nonempty "$S11" '## 11.'; v_nonempty "$S12" '## 12. Lanes'
  v_nonempty "$S13" '## 13.'; v_nonempty "$S14" '## 14.'; v_nonempty "$S15" '## 15.'
  v_nonempty "$SCL" '## Changelog'

  # 2 and 3: worktrees only for arbitration, no-progress defers the task.
  v_has "$S2" '## 2.' 'T4 arbitration'
  v_lacks "$S2" '## 2.' '- **No worktrees.**'
  v_has "$S3" '## 3.' 'defers that task'

  # 4.3: the ladder.
  for p in '**Resolution ladder (v2.1).**' 'Human-Only check' 'T1 decision lookup' 'T2 PM Decider' \
           'PROCEED | SIMPLIFY | CUT | SPLIT | RESPEC | FORK | DEFER | HUMAN' 'T3 council' \
           'two rounds at most' 'T4 worktree arbiter' 'T5 circuit breaker' 'status: `deferred`' \
           '2 PM decisions, 2 councils, 1 arbitration' \
           'An exhausted cap defers the task and never stops the run.' 'agy print mode' \
           'existing swarm route to Claude' '`claude -p` stays forbidden' '3200 characters' \
           'Anti-recursion:'; do
    v_has "$S43" '### 4.3' "$p"
  done
  v_lacks "$S43" '### 4.3' 'RETRY_BUILD(hints) | RESPEC | ESCALATE'

  # 4.4 and 4.5: gates route into the ladder.
  for p in 'Rubric fail or an open reviewer flag goes to the resolution ladder' \
           'it can **never rescue** one the rubric failed' \
           'The PM Decider may not edit the gateway command or weaken tests' \
           'every decision cites its PRD, passport or DoD basis'; do
    v_has "$S44" '### 4.4' "$p"
  done
  v_lacks "$S44" '### 4.4' 'write a [[Needs_Attention]] entry and skip'
  v_has "$S45" '### 4.5' 'Any FIX or BLOCK verdict or FAIL result goes to the resolution ladder'
  v_lacks "$S45" '### 4.5' 'queue entry + skip'

  # 5 and 6: narrowed queue, host-holder routing.
  for p in 'only `human_only` and `retro_promote` entries' '`human_only | retro_promote`' \
           '`orchestrator | pm_reviewer | failure_panel`'; do
    v_has "$S5" '## 5.' "$p"
  done
  v_lacks "$S5" '## 5.' 'spec_gate | close_gate'
  v_lacks "$S5" '## 5.' 'synthesizer'
  v_has "$S6" '## 6.' 'no `orphaned_lock` entries for other projects'
  v_has "$S6" '## 6.' 'adopted and resumed'
  v_lacks "$S6" '## 6.' 'T5 circuit breaker'

  # 11: lifted non-goals.
  v_has "$S11" '## 11.' 'Cross-project parallelism'
  v_has "$S11" '## 11.' 'Worktrees are for arbitration only'
  v_lacks "$S11" '## 11.' 'LLM judge with approval authority'
  v_lacks "$S11" '## 11.' 'Worktree-per-task isolation'

  # 12-15: new sections.
  for p in 'quick lane' 'gateway PASS plus the diff guard' 'automatic promotion to the full chain'; do
    v_has "$S12" '## 12. Lanes' "$p"
  done
  for p in 'branch prune' 'queue sweep' 'one `resolve_attention.sh` call per entry' \
           'Attention_Queue_Per_Run_Sweep_Atom'; do
    v_has "$S13" '## 13. Housekeeping' "$p"
  done
  for p in 'autonomous zone' 'H1 spend' 'H2 irreversible external action' 'H3 business pivot' \
           'H4 owner hands or credentials' 'MIT, Apache or BSD' 'decided by the PM Decider and logged' \
           'dependency or bundle restriction' 'A paid dependency is H1'; do
    v_has "$S14" '## 14. Responsibility Matrix' "$p"
  done
  v_has "$S15" '## 15. Decision Memory' '04_Logs/Decisions/'
  v_has "$S15" '## 15. Decision Memory' 'one file per project'

  # Changelog: dated v2.1 line, at least six listed changes, keywords.
  if grep -qE '^- v2\.1 \([0-9]{4}-[0-9]{2}-[0-9]{2}\)' <<<"$SCL"; then
    cp_pass "changelog has a dated v2.1 line"
  else
    cp_fail "changelog has a dated v2.1 line"
  fi
  local n
  n="$(grep -cE '^[[:space:]]+-' <<<"$BLK")" || true
  if [ "${n:-0}" -ge 6 ]; then cp_pass "changelog v2.1 block lists >= 6 changes ($n)"; else cp_fail "changelog v2.1 block lists >= 6 changes (${n:-0})"; fi
  for p in 'resolution ladder' 'human_only' 'retro_promote' 'orphaned_lock' 'Non-Goals' 'Lanes' \
           'Housekeeping' 'Responsibility Matrix' 'Decision Memory'; do
    v_has "$BLK" 'changelog v2.1 block' "$p"
  done

  [ "$CP_FAILS" -gt 255 ] && return 255
  return "$CP_FAILS"
}

# --- file checks ---------------------------------------------------------------------
[ -f "$PRD" ] && pass "00_Inbox/Orchestrator_PRD_v2.md exists" || fail "00_Inbox/Orchestrator_PRD_v2.md exists"
extra=""
for g in "$REPO_ROOT"/00_Inbox/Orchestrator_PRD_v2_1*.md "$REPO_ROOT"/00_Inbox/Orchestrator_PRD_v2.1*.md; do
  [ -e "$g" ] && extra="$extra $g"
done
[ -z "$extra" ] && pass "no renamed v2.1 PRD file next to the original" || fail "no renamed v2.1 PRD file:$extra"
grep -qF -- '[[Orchestrator_PRD_v2]]' "$KERNEL" && pass "kernel still links [[Orchestrator_PRD_v2]]" || fail "kernel still links [[Orchestrator_PRD_v2]]"

# --- anchor checks on the real file --------------------------------------------------
if [ -f "$PRD" ]; then
  check_prd "$PRD" 1; rc=$?
  FAILS=$((FAILS + rc))
else
  fail "anchor checks skipped: PRD missing"
fi

# --- RED controls: every tampered copy must fail check_prd --------------------------
red() { # <label> <copy>
  check_prd "$2" 0
  if [ $? -ne 0 ]; then pass "RED: $1"; else fail "RED: $1"; fi
}
# Remove every occurrence of a phrase, leaving the rest of its line.
drop_phrase() { P="$2" awk 'BEGIN { p = ENVIRON["P"]; n = length(p) } { while ((i = index($0, p)) > 0) $0 = substr($0, 1, i - 1) substr($0, i + n); print }' "$1"; }

if [ -f "$PRD" ]; then
  grep -vxF -- 'version: 2.1' "$PRD" > "$TMP/a"
  red "missing version: 2.1 is detected" "$TMP/a"

  grep -vF -- '3200 characters' "$PRD" > "$TMP/b"
  red "missing 3200 characters brief limit is detected" "$TMP/b"

  awk '{ print } index($0, "## 11.") == 1 { print ""; print "- **LLM judge with approval authority**" }' "$PRD" > "$TMP/c"
  red "re-added lifted non-goal is detected" "$TMP/c"

  drop_phrase "$PRD" 'only `human_only` and `retro_promote` entries' > "$TMP/d"
  red "missing narrowed queue statement is detected" "$TMP/d"

  sed -E 's/^- v2\.1 \([0-9]{4}-[0-9]{2}-[0-9]{2}\).*/- v2.1:/' "$PRD" > "$TMP/e"
  red "undated v2.1 changelog line is detected" "$TMP/e"

  awk '
    /^- v2\.1 \([0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\)/ { on = 1; print; next }
    on && /^- / { on = 0 }
    on && /^[[:space:]]+-/ { next }
    { print }' "$PRD" > "$TMP/f"
  red "dated v2.1 line without listed changes is detected" "$TMP/f"

  drop_phrase "$PRD" 'adopted and resumed' > "$TMP/g"
  red "missing host-holder resume wording in section 6 is detected" "$TMP/g"
fi

[ "$FAILS" -eq 0 ] && { echo "ALL GREEN"; exit 0; } || { echo "$FAILS check(s) failed"; exit 1; }
