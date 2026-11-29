#!/usr/bin/env bash
# test_git_flow_epic_field.sh - gateway for Git flow A (mandatory epic field on every task).
# Covers create_task --epic, the contract guard's epic checks, and backfill_epic_field.sh.
# mktemp sandbox vaults hold copies of the live scripts and template; the live vault and the
# kit are never mutated, and the live backfill script is never invoked.
# Fast and hermetic: no suite loops, so there is nothing to skip and no skip env is named here.
# Live-safety rule: the live 02_Tasks checksum before/after is reported (NOTE), never asserted.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="$REPO_ROOT/.scripts"
live_sum() { (cd "$REPO_ROOT" && find 02_Tasks -type f -print0 2>/dev/null | LC_ALL=C sort -z | xargs -0 shasum 2>/dev/null | shasum | cut -d' ' -f1); }
LIVE_BEFORE="$(live_sum)"

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then pass "$1"; else fail "$1 (missing '$3' in '$2')"; fi; }
hasnt() { if printf '%s' "$2" | grep -qF -- "$3"; then fail "$1 (unexpected '$3' in '$2')"; else pass "$1"; fi; }

mk_vault() { # dir
  local v="$1" s
  mkdir -p "$v/.scripts" "$v/00_Templates" "$v/01_Projects" "$v/02_Tasks/P" "$v/02_Tasks/Q" "$v/04_Logs/Telemetry"
  for s in create_task task_contract_check backfill_epic_field lib_epic lib_section persona_check emit_telemetry grep_section; do
    cp "$SCRIPTS/$s.sh" "$v/.scripts/"
  done
  cp "$REPO_ROOT/00_Templates/Task_Template.md" "$v/00_Templates/"
  printf '# P\n' > "$v/01_Projects/P.md"; printf '# Q\n' > "$v/01_Projects/Q.md"
  printf '{\n  "persona": "Executioner",\n  "session_id": "t",\n  "started_at": "2026-06-17T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$v/.session_state.json"
}

# fm <file> <type> [epic-line-or-empty-for-none]
task() { # path type epicline objective-line
  { echo "---"; echo "project: [[P]]"; echo "status: todo"; echo "type: $2"; [ -n "${3:-}" ] && echo "$3"; echo "---"
    echo "# T"; echo; echo "## 📋 Declarative Objective"; echo "- [ ] ${4:-Do the thing}"; echo
    echo "## 🎯 Definition of Done (Success Criteria)"; echo "- [ ] Done"; echo
    echo "## 🧪 Verification Gateway"; echo '- [ ] **Test Command:** `bash x.sh`'; } > "$1"
}

SB="$TMP/sb"; mk_vault "$SB"
task "$SB/02_Tasks/P/E1.md" epic "epic: none"
task "$SB/02_Tasks/P/NotEpic.md" task "epic: none"
task "$SB/02_Tasks/Q/QEpic.md" epic "epic: none"
CT() { (cd "$SB" && .scripts/create_task.sh "$@" 2>"$TMP/err"); }
base=(--title T1 --project P --priority low --source-persona Executioner)

# DoD 1
rc=0; out="$(CT "${base[@]}")" || rc=$?
eq "a: no --epic exits 3" "$rc" 3; has "a: stderr names --epic" "$(cat "$TMP/err")" "--epic"
[ ! -e "$SB/02_Tasks/P/T1.md" ] && pass "a: no file created" || fail "a: file created"
rc=0; CT "${base[@]}" --epic "" >/dev/null || rc=$?; eq "b: empty --epic exits 3" "$rc" 3
rc=0; out="$(CT "${base[@]}" --epic none)" || rc=$?; eq "c: --epic none exits 0" "$rc" 0
n="$(awk 'NR==1{next} /^---$/{exit} /^epic: none$/{c++} END{print c+0}' "$SB/02_Tasks/P/T1.md")"
eq "c: one epic: none in frontmatter" "$n" 1
hasnt "c: no placeholder left" "$(cat "$SB/02_Tasks/P/T1.md")" "{{epic}}"
rc=0; CT --title T2 --project P --priority low --source-persona Executioner --epic E1 >/dev/null || rc=$?; eq "d: --epic E1 exits 0" "$rc" 0
rc=0; CT --title T3 --project P --priority low --source-persona Executioner --epic "[[E1]]" >/dev/null || rc=$?; eq "d: --epic [[E1]] exits 0" "$rc" 0
for t in T2 T3; do eq "d: $t writes epic: [[E1]]" "$(grep -c '^epic: \[\[E1\]\]$' "$SB/02_Tasks/P/$t.md")" 1; done
fmblock="$(awk 'NR==1{next} /^---$/{exit} {print}' "$REPO_ROOT/00_Templates/Task_Template.md")"
eq "e: template epic line directly after type" "$(printf '%s\n' "$fmblock" | grep -A1 '^type:' | tail -1)" "epic: {{epic}}"

# DoD 4
rc=0; CT --title F1 --project P --priority low --source-persona Executioner --epic NotEpic >/dev/null || rc=$?
eq "f: non-epic exits 3" "$rc" 3; has "f: stderr names --epic" "$(cat "$TMP/err")" "--epic"
[ ! -e "$SB/02_Tasks/P/F1.md" ] && pass "f: no file created" || fail "f: file created"
rc=0; CT --title G1 --project P --priority low --source-persona Executioner --epic QEpic >/dev/null || rc=$?; eq "g: cross-project exits 3" "$rc" 3
rc=0; CT --title H1 --project P --priority low --source-persona Executioner --epic "../Q/QEpic" >/dev/null || rc=$?; eq "h: path escape exits 3" "$rc" 3

G() { (cd "$SB" && .scripts/task_contract_check.sh --task-path "$1" 2>"$TMP/gerr"); }
mkdir -p "$SB/99_Archive/Tasks/2026/P"; task "$SB/99_Archive/Tasks/2026/P/E2.md" epic "epic: none"
for case in "ok1|epic: [[E1]]|0" "ok2|epic: none|0" "badQ|epic: [[QEpic]]|3" "badN|epic: [[NotEpic]]|3" "badA|epic: [[E2]]|3"; do
  IFS='|' read -r nm line want <<< "$case"; task "$SB/02_Tasks/P/G_$nm.md" task "$line"
  rc=0; out="$(G "$SB/02_Tasks/P/G_$nm.md")" || rc=$?
  eq "i: guard $nm exit" "$rc" "$want"
  if [ "$want" = 3 ]; then has "i: $nm names field" "$(cat "$TMP/gerr")" "field 'epic'"; has "i: $nm not an open epic" "$(cat "$TMP/gerr")" "not an open epic"; else has "i: $nm OK" "$out" "CONTRACT: OK"; fi
done

# DoD 2
task "$SB/02_Tasks/P/J.md" task ""
rc=0; G "$SB/02_Tasks/P/J.md" >/dev/null || rc=$?; eq "j: missing exits 3" "$rc" 3
has "j: field epic" "$(cat "$TMP/gerr")" "field 'epic'"; has "j: missing" "$(cat "$TMP/gerr")" "missing"
for v in 'epic:' 'epic: ""'; do
  task "$SB/02_Tasks/P/K.md" task "$v"; rc=0; G "$SB/02_Tasks/P/K.md" >/dev/null || rc=$?
  eq "k: [$v] exits 3" "$rc" 3; has "k: [$v] empty" "$(cat "$TMP/gerr")" "empty"
done
task "$SB/02_Tasks/P/L.md" task "epic: {{epic}}"; rc=0; G "$SB/02_Tasks/P/L.md" >/dev/null || rc=$?
eq "l: placeholder exits 3" "$rc" 3; has "l: placeholder msg" "$(cat "$TMP/gerr")" "placeholder"
task "$SB/02_Tasks/P/M.md" task "" "(What we want to achieve)"
sed -i.bak 's/^- \[ \] (What we want to achieve)$/- [ ] (What we want to achieve)/' "$SB/02_Tasks/P/M.md"; rm -f "$SB/02_Tasks/P/M.md.bak"
rc=0; G "$SB/02_Tasks/P/M.md" >/dev/null || rc=$?
has "m: epic failure printed" "$(cat "$TMP/gerr")" "field 'epic'"; has "m: placeholder failure printed" "$(cat "$TMP/gerr")" "Declarative Objective"
rc=0; G "$SB/02_Tasks/P/T2.md" >/dev/null || rc=$?
eq "n: created task still exits 3 on placeholders" "$rc" 3; hasnt "n: no epic failure for created task" "$(cat "$TMP/gerr")" "field 'epic'"

# DoD 3: fixture set
SBO="$TMP/sbo"; mk_vault "$SBO"
P="$SBO/02_Tasks/P"; Q="$SBO/02_Tasks/Q"
task "$P/E1.md" epic "epic: none"
task "$Q/QEpic.md" epic "epic: none"
task "$P/Epic - Thing.md" task ""
task "$P/Thing_Epic.md" task ""
task "$P/Child1.md" task "" "Part of [[Epic - Thing]]"
task "$P/Child2.md" task "" "Child of [[E1]]"
task "$P/Child3.md" task "" "Part of [[Thing_Epic]]"
task "$P/Cross.md" task "" "Part of [[QEpic]]"
task "$P/Plain_Task.md" task ""
task "$P/RefPlain.md" task "" "Part of [[Plain_Task]]"
task "$P/Epic - Lonely.md" task ""
task "$P/Solo.md" task ""
task "$P/HasNone.md" task "epic: none"
task "$P/Empty.md" task "epic:"
task "$P/Bad.md" task "epic: [[Solo]]"
task "$P/NoType.md" task ""; sed -i.bak '/^type:/d' "$P/NoType.md"; rm -f "$P/NoType.md.bak"
task "$P/The \"Quoted\" Task.md" task ""
printf 'just a readme\n' > "$P/README.md"
: > "$P/.create_task.junk.obj"
BF() { (cd "$SBO" && .scripts/backfill_epic_field.sh "$@" 2>"$TMP/berr"); }
sums() { (cd "$SBO" && find 02_Tasks -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
row() { printf '%s\n' "$1" | grep -F -- "$2 | " | head -1; }
total_md="$(find "$SBO/02_Tasks" -mindepth 2 -maxdepth 2 -name '*.md' ! -name '.*' | wc -l | tr -d ' ')"

B0="$(sums)"; rc=0; out="$(BF)" || rc=$?
eq "p: dry run exit 0" "$rc" 0; has "p: DRY RUN printed" "$out" "DRY RUN"; eq "p: files unchanged" "$(sums)" "$B0"
rows="$(printf '%s\n' "$out" | grep -c -E '^[^|]+\.md \| ')"; eq "p: one row per md" "$rows" "$total_md"
bad="$(printf '%s\n' "$out" | grep -E '^[^|]+\.md \| ' | awk -F' \\| ' 'NF < 4 || $4 == ""' | wc -l | tr -d ' ')"; eq "p: every row has derivation" "$bad" 0
has "o: Epic - Thing retype" "$(row "$out" 'P/Epic - Thing.md')" "type: task -> epic"
has "o: Thing_Epic retype" "$(row "$out" 'P/Thing_Epic.md')" "type: task -> epic"
has "o: Child1" "$(row "$out" 'P/Child1.md')" "epic: [[Epic - Thing]]"
has "o: Child2" "$(row "$out" 'P/Child2.md')" "epic: [[E1]]"
has "o: Cross none" "$(row "$out" 'P/Cross.md')" "epic: none"; has "o: Cross cross-project" "$(row "$out" 'P/Cross.md')" "cross-project"
has "o: RefPlain none" "$(row "$out" 'P/RefPlain.md')" "epic: none"; hasnt "o: Plain_Task not retyped" "$(row "$out" 'P/Plain_Task.md')" "type: task -> epic"
hasnt "o: Lonely not retyped" "$(row "$out" 'P/Epic - Lonely.md')" "type: task -> epic"
has "o: Solo" "$(row "$out" 'P/Solo.md')" "no epic reference"
has "o: HasNone keep" "$(row "$out" 'P/HasNone.md')" "| keep |"
has "o: Empty fill" "$(row "$out" 'P/Empty.md')" "| fill |"
has "o: Bad review" "$(row "$out" 'P/Bad.md')" "| review |"
has "o: README skip" "$(row "$out" 'P/README.md')" "| skip |"
has "o: quoted name row" "$out" 'P/The "Quoted" Task.md | add |'
hasnt "o: dotfile not scanned" "$out" ".create_task"

rc=0; BF --confirm >/dev/null || rc=$?; eq "q: confirm without persona exits 3" "$rc" 3; eq "q: unchanged" "$(sums)" "$B0"
rc=0; BF --confirm --source-persona Architect >/dev/null || rc=$?; eq "q: Architect exits 4" "$rc" 4; eq "q: unchanged" "$(sums)" "$B0"
rc=0; BF --bogus >/dev/null || rc=$?; eq "q: unknown arg exits 3" "$rc" 3

mkdir -p "$TMP/orig"; cp -R "$SBO/02_Tasks" "$TMP/orig/"
rc=0; out2="$(BF --confirm --source-persona Executioner)" || rc=$?
eq "r: confirm exit 0" "$rc" 0
eq "r: Child1 written" "$(sed -n '/^---$/,$p' "$P/Child1.md" | grep -c '^epic: \[\[Epic - Thing\]\]$')" 1
eq "r: Child2 written" "$(grep -c '^epic: \[\[E1\]\]$' "$P/Child2.md")" 1
eq "r: Cross written none" "$(grep -c '^epic: none$' "$P/Cross.md")" 1
eq "r: Empty filled" "$(grep -c '^epic: none$' "$P/Empty.md")" 1; eq "r: Empty has one epic line" "$(grep -c '^epic:' "$P/Empty.md")" 1
eq "r: retyped epic type" "$(grep -c '^type: epic$' "$P/Epic - Thing.md")" 1
eq "r: Plain_Task still task" "$(grep -c '^type: task$' "$P/Plain_Task.md")" 1
eq "r: add reversible (Solo)" "$(grep -v '^epic: none$' "$P/Solo.md" | shasum)" "$(shasum < "$TMP/orig/02_Tasks/P/Solo.md")"
eq "r: NoType line before closing ---" "$(awk 'NR>1 && /^---$/{print prev; exit} {prev=$0}' "$P/NoType.md")" "epic: none"
for f in Bad HasNone; do eq "r: $f identical" "$(shasum < "$P/$f.md")" "$(shasum < "$TMP/orig/02_Tasks/P/$f.md")"; done
eq "r: README identical" "$(shasum < "$P/README.md")" "$(shasum < "$TMP/orig/02_Tasks/P/README.md")"
badg=0
for f in "$P"/*.md; do
  case "$(basename "$f")" in README.md|Bad.md) continue ;; esac
  (cd "$SBO" && .scripts/task_contract_check.sh --task-path "$f" 2>&1 >/dev/null) | grep -q "field 'epic'" && { badg=$((badg + 1)); echo "  guard epic failure: $f"; }
done
eq "r: guard prints no epic failure after apply" "$badg" 0
B1="$(sums)"; out3="$(BF --confirm --source-persona Executioner)"
has "s: second confirm no changes" "$out3" "APPLIED: 0 files changed"; eq "s: unchanged" "$(sums)" "$B1"

# t: copy of the live tree
SB2="$TMP/sb2"; mk_vault "$SB2"; rm -rf "$SB2/02_Tasks"; cp -R "$REPO_ROOT/02_Tasks" "$SB2/02_Tasks"
sums2() { (cd "$SB2" && find 02_Tasks -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
md2="$(find "$SB2/02_Tasks" -mindepth 2 -maxdepth 2 -name '*.md' ! -name '.*' | wc -l | tr -d ' ')"
S0="$(sums2)"; out="$(cd "$SB2" && .scripts/backfill_epic_field.sh 2>/dev/null)"
eq "t: rows equal md count" "$(printf '%s\n' "$out" | grep -c -E '^[^|]+\.md \| ')" "$md2"
eq "t: dry run unchanged" "$(sums2)" "$S0"
dups="$(printf '%s\n' "$out" | grep -E '^[^|]+\.md \| ' | awk -F' \\| ' '{print $1}' | sort | uniq -d | wc -l | tr -d ' ')"; eq "t: each file once" "$dups" 0
(cd "$SB2" && .scripts/backfill_epic_field.sh --confirm --source-persona Executioner >/dev/null 2>&1)
bad=0
while IFS= read -r line; do
  act="$(printf '%s' "$line" | awk -F' \\| ' '{print $2}')"; rel="$(printf '%s' "$line" | awk -F' \\| ' '{print $1}')"
  case "$act" in skip|review) continue ;; esac
  (cd "$SB2" && .scripts/task_contract_check.sh --task-path "02_Tasks/$rel" 2>&1 >/dev/null) | grep -q "field 'epic'" && { bad=$((bad + 1)); echo "  epic failure: $rel"; }
done < <(printf '%s\n' "$out" | grep -E '^[^|]+\.md \| ')
eq "t: guard clean after confirm in SB2" "$bad" 0
echo "NOTE: SB2 review rows: $(printf '%s\n' "$out" | grep -c -E ' \| review \| ')"

# static and live-safety
eq "static: 03_Brain and 01_Projects clean" "$(cd "$REPO_ROOT" && git status --porcelain -- 03_Brain 01_Projects | wc -l | tr -d ' ')" 0
LIVE_AFTER="$(live_sum)"
echo "NOTE: live 02_Tasks checksum before=$LIVE_BEFORE after=$LIVE_AFTER"

if [ "$FAILS" -eq 0 ]; then echo "ALL GREEN"; exit 0; fi
echo "$FAILS failure(s)"; exit 1
