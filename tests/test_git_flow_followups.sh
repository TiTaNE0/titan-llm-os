#!/usr/bin/env bash
# Gateway for [[Git flow F - fixes before publication of the epic branch model]]: the six
# follow-ups found while closing Git flow D and E stay fixed.
# Read-only on the vault; the RED controls work on copies in a mktemp dir.
# Fast and hermetic: no suite loops, so there is nothing to skip and no skip env is named here.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SA="$REPO_ROOT/03_Brain/System_Agents.md"
TR="$REPO_ROOT/03_Brain/Tool_Registry.md"
AG="$REPO_ROOT/AGENTS.md"
CT="$REPO_ROOT/.scripts/commit_task.sh"
NA="$REPO_ROOT/Needs_Attention.md"
NAT="$REPO_ROOT/00_Templates/Needs_Attention_Template.md"
KIT_TV="${KIT_DIR:-/Users/titane0/AI_Workflow/claude-agent-kit}/global/agents/test-verifier.md"
NOTE='/graduate 2026-11-30 by [[Git flow F - fixes before publication of the epic branch model]]; approval delegated by operator.'
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
has() { grep -qF -- "$2" "$1" && pass "$3" || fail "$3"; }
lacks() { grep -qF -- "$2" "$1" && fail "$3" || pass "$3"; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# --- (1) commit_task.sh usage text runs no command substitution ---------------------
# Runs only the usage() function of the given script, so a tampered copy needs no libs.
usage_noise() {
  { awk '/^usage\(\) \{/,/^\}/' "$1"; echo usage; } > "$TMP/usage_only.sh"
  bash "$TMP/usage_only.sh" 2>&1 >/dev/null | grep -c 'command not found'
}
[ "$(usage_noise "$CT")" = 0 ] && pass "1: usage heredoc prints no 'command not found'" || fail "1: usage heredoc prints no 'command not found'"
OUT="$(cd "$TMP" && bash "$CT" --help 2>&1)"
printf '%s' "$OUT" | grep -q 'command not found' && fail "1: --help is clean" || pass "1: --help is clean"
printf '%s' "$OUT" | grep -qF 'adds an `Orchestrator run:` body line' && pass "1: --help keeps the literal backticks" || fail "1: --help keeps the literal backticks"
OUT="$(cd "$TMP" && bash "$CT" --task-path "$TMP/missing.md" --source-persona Executioner 2>&1)"
printf '%s' "$OUT" | grep -q 'command not found' && fail "1: a refused run is clean" || pass "1: a refused run is clean"

# --- (2) Tool_Registry Composition Rule 1 names the publish and drift_check exception -
R1="$(grep -F '1. **No tool calls another tool' "$TR")"
for w in '**Second exception:**' '`publish` may call `queue_attention`, `panel_guard` and `run_gateway`' '`drift_check` may call `queue_attention`' "$NOTE"; do
  printf '%s' "$R1" | grep -qF -- "$w" && pass "2: Rule 1 has: $w" || fail "2: Rule 1 has: $w"
done
for w in '1. **No tool calls another tool — with two carve-outs.**' 'that first carve-out is **deliberately narrow** — for telemetry, `emit_telemetry.sh` is the only exempt callee.'; do
  printf '%s' "$R1" | grep -qF -- "$w" && pass "2: Rule 1 has: ${w:0:60}" || fail "2: Rule 1 has: ${w:0:60}"
done
for w in 'with one carve-out' 'the carve-out is **deliberately narrow** — `emit_telemetry.sh` is the only exempt callee'; do
  printf '%s' "$R1" | grep -qF -- "$w" && fail "2: Rule 1 no longer says: ${w:0:60}" || pass "2: Rule 1 no longer says: ${w:0:60}"
done
PUB_SE="$(awk 'index($0, "### `publish`") == 1 { on = 1; next } on && /^### / { exit } on && index($0, "- **Side effects:**") == 1 { print }' "$TR")"
for w in 'Calls `run_gateway` for every gateway it runs, `panel_guard` to count the repair round and the resolution attempt, and `queue_attention` for `publish_gate` entries' 'Composition Rule 1 second exception' "$NOTE"; do
  printf '%s' "$PUB_SE" | grep -qF -- "$w" && pass "2: publish Side effects has: ${w:0:60}" || fail "2: publish Side effects has: ${w:0:60}"
done
R3="$(grep -F '3. **All write tools must produce telemetry**' "$TR")"
printf '%s' "$R3" | grep -qF 'this is the one permitted tool→tool call' && fail "2: Rule 3 no longer claims a single permitted call" || pass "2: Rule 3 no longer claims a single permitted call"
printf '%s' "$R3" | grep -qF -- "$NOTE" && pass "2: Rule 3 carries the F note" || fail "2: Rule 3 carries the F note"

# --- (3) AGENTS.md reads System_Agents.md up to the marker, never to a fixed line ------
fixed_line() { grep -nE 'EndLine: *[0-9]+' "$1" | head -1; }
[ -z "$(fixed_line "$AG")" ] && pass "3: AGENTS.md gives no fixed EndLine" || fail "3: AGENTS.md gives no fixed EndLine"
has "$AG" "sed -n '1,/<!-- CONTENT PIPELINE/p' ./03_Brain/System_Agents.md" "3: AGENTS.md keeps the marker read"
has "$AG" "never at a fixed line number" "3: AGENTS.md says never a fixed line number"
has "$AG" "$NOTE" "3: AGENTS.md carries the F note"
SLICE="$(sed -n '1,/<!-- CONTENT PIPELINE/p' "$SA")"
for w in '### `/publish epic' '8. **REPORT**' '7. **Failure panel' '6. **Spec gate'; do
  printf '%s' "$SLICE" | grep -qF -- "$w" && pass "3: marker read covers: $w" || fail "3: marker read covers: $w"
done

# --- (4) kernel 1.5 gives test-verifier its own explicit, never-inherit binding --------
S15="$(awk 'index($0, "### 1.5 ") == 1 { on = 1; next } on && /^##(#)? / { exit } on' "$SA")"
for w in '**Exception:** `test-verifier` runs on the explicit tier of its own agent definition, which need not be the gate class tier' 'it still never uses inherit' 'spec-writer, planner, pm-reviewer, validator, failure-panel, test-verifier' "$NOTE"; do
  printf '%s' "$S15" | grep -qF -- "$w" && pass "4: 1.5 has: ${w:0:60}" || fail "4: 1.5 has: ${w:0:60}"
done
if [ -f "$KIT_TV" ]; then
  M="$(awk '/^---$/ { n++; next } n == 1 && /^model:/ { sub(/^model: */, ""); print; exit }' "$KIT_TV")"
  [ -n "$M" ] && [ "$M" != inherit ] && pass "4: kit test-verifier binds an explicit tier ($M)" || fail "4: kit test-verifier binds an explicit tier"
else
  echo "NOTE: kit test-verifier file not found at $KIT_TV; kit binding check skipped"
fi

# --- (5) live Needs_Attention.md header matches its template ------------------------
head_of() { awk '/^## Open/ { exit } { print }' "$1"; }
if [ -f "$NA" ]; then
  [ "$(head_of "$NA")" = "$(head_of "$NAT")" ] && pass "5: Needs_Attention.md header equals the template header" || fail "5: Needs_Attention.md header equals the template header"
  grep -qF '## Open' "$NA" && pass "5: Needs_Attention.md keeps its Open section" || fail "5: Needs_Attention.md keeps its Open section"
else
  fail "5: Needs_Attention.md exists"
fi

# --- (6) no iCloud ' 2' duplicates in .claude/commands or tests/acceptance -----------
dupes() { find "$@" -maxdepth 1 \( -name '* 2' -o -name '* 2.*' \) 2>/dev/null; }
D="$(dupes "$REPO_ROOT/.claude/commands" "$REPO_ROOT/tests/acceptance")"
[ -z "$D" ] && pass "6: no ' 2' duplicates" || fail "6: no ' 2' duplicates: $D"

# --- (G) no tracked .last_err; acceptance .last_err residue is ignored ([[Git flow G - untrack the stray last_err file and ignore test residue]])
TRACKED_LE="$(git -C "$REPO_ROOT" ls-files | grep -E '(^|/)\.last_err$')"
[ -z "$TRACKED_LE" ] && pass "G1: no .last_err file is tracked" || fail "G1: no .last_err file is tracked: $TRACKED_LE"
git -C "$REPO_ROOT" check-ignore -q --no-index tests/acceptance/Any_Task_Folder/.last_err && pass "G2: .last_err under tests/acceptance/ is ignored" || fail "G2: .last_err under tests/acceptance/ is ignored"
# Whether a .gitignore copy ignores a sample acceptance .last_err, checked in a throw-away repo.
ignores_last_err() {
  local r="$TMP/ign_$2"; mkdir -p "$r" && git -C "$r" init -q && cp "$1" "$r/.gitignore"
  git -C "$r" check-ignore -q --no-index tests/acceptance/Any_Task_Folder/.last_err
}

# --- RED controls: the checks fail on tampered copies -------------------------------
grep -vF 'tests/acceptance/**/.last_err' "$REPO_ROOT/.gitignore" > "$TMP/gi_red"
ignores_last_err "$TMP/gi_red" red && fail "RED G2: a removed ignore rule is detected" || pass "RED G2: a removed ignore rule is detected"
ignores_last_err "$REPO_ROOT/.gitignore" green && pass "G2: the ignore rule works in a fresh repo" || fail "G2: the ignore rule works in a fresh repo"
sed 's/adds an \\`Orchestrator run:\\` body line/adds an `Orchestrator run:` body line/' "$CT" > "$TMP/ct_red.sh"
[ "$(usage_noise "$TMP/ct_red.sh")" != 0 ] && pass "RED 1: unescaped backticks in usage are detected" || fail "RED 1: unescaped backticks in usage are detected"
sed 's/with two carve-outs\./with one carve-out./' "$TR" > "$TMP/tr_red.md"
grep -F '1. **No tool calls another tool' "$TMP/tr_red.md" | grep -qF 'with one carve-out' && pass "RED 2: a reverted carve-out count is detected" || fail "RED 2: a reverted carve-out count is detected"
sed 's/end the read at the marker line itself/e.g. `EndLine: 200`, end the read at the marker line itself/' "$AG" > "$TMP/ag_red.md"
[ -n "$(fixed_line "$TMP/ag_red.md")" ] && pass "RED 3: a fixed EndLine example is detected" || fail "RED 3: a fixed EndLine example is detected"
mkdir -p "$TMP/cmds" && touch "$TMP/cmds/quick 2.md" && mkdir "$TMP/cmds/Folder 2"
[ "$(dupes "$TMP/cmds" | wc -l | tr -d ' ')" = 2 ] && pass "RED 6: ' 2' file and folder are detected" || fail "RED 6: ' 2' file and folder are detected"

[ "$FAILS" -eq 0 ] && { echo "ALL GREEN"; exit 0; } || { echo "$FAILS check(s) failed"; exit 1; }
