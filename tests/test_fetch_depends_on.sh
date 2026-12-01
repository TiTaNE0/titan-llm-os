#!/usr/bin/env bash
# test_fetch_depends_on.sh - gateway for Fetch_Depends_On_Guard.
# Covers create_task.sh --depends-on, the Task_Template.md depends_on line and the
# depends_on gate in fetch_next_task.sh. Every scenario runs in mktemp sandbox vaults that
# hold copies of the scripts; the live vault is only read (script/template copies, git show
# of the pinned pre-change ref, one grep on the sibling task file in D1) and never written.
# RED controls run the pinned pre-change scripts (RED_REF, not HEAD, which moves on commit).
# Fast and hermetic: no suite loops. bash 3.2 safe.
# Override hooks (drafting only): FDO_SCRIPTS (scripts dir), FDO_TEMPLATE (template file),
# FDO_RED_REF (pre-change ref).
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="${FDO_SCRIPTS:-$REPO_ROOT/.scripts}"
TEMPLATE_SRC="${FDO_TEMPLATE:-$REPO_ROOT/00_Templates/Task_Template.md}"
RED_REF="${FDO_RED_REF:-31ee5b9b25ffabd4c82b3b6feff1e599bc91117c}"

live_sum() { (cd "$REPO_ROOT" && find 02_Tasks -type f -print0 2>/dev/null | LC_ALL=C sort -z | xargs -0 shasum 2>/dev/null | shasum | cut -d' ' -f1); }
LIVE_BEFORE="$(live_sum)"
PROTECTED_BEFORE="$(git -C "$REPO_ROOT" status --porcelain -- 03_Brain 01_Projects 2>/dev/null)"

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then pass "$1"; else fail "$1 (missing '$3' in '$2')"; fi; }
hasnt() { if printf '%s' "$2" | grep -qF -- "$3"; then fail "$1 (unexpected '$3' in '$2')"; else pass "$1"; fi; }

RED_OK=0
if git -C "$REPO_ROOT" rev-parse --verify --quiet "$RED_REF^{commit}" >/dev/null; then
  RED_OK=1; pass "RED ref $RED_REF resolves"
else
  fail "RED ref $RED_REF does not resolve"
fi
red_show() { git -C "$REPO_ROOT" show "$RED_REF:$1" 2>/dev/null; }

mk_vault() { # dir
  local v="$1" s
  mkdir -p "$v/.scripts" "$v/00_Templates" "$v/01_Projects" "$v/02_Tasks/P" "$v/02_Tasks/Q" \
    "$v/99_Archive/Tasks/2026/P" "$v/04_Logs/Telemetry"
  for s in fetch_next_task create_task lib_epic persona_check emit_telemetry grep_section; do
    cp "$SCRIPTS/$s.sh" "$v/.scripts/"
  done
  cp "$TEMPLATE_SRC" "$v/00_Templates/Task_Template.md"
  printf '# P\n' > "$v/01_Projects/P.md"; printf '# Q\n' > "$v/01_Projects/Q.md"
  printf '{\n  "persona": "Executioner",\n  "session_id": "t",\n  "started_at": "2026-06-17T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$v/.session_state.json"
}

SB="$TMP/sb"; mk_vault "$SB"
RB="$TMP/rb"; mk_vault "$RB"
if [ "$RED_OK" = 1 ]; then
  red_show .scripts/fetch_next_task.sh > "$RB/.scripts/fetch_next_task.sh"
  red_show .scripts/create_task.sh > "$RB/.scripts/create_task.sh"
  chmod +x "$RB/.scripts/fetch_next_task.sh" "$RB/.scripts/create_task.sh"
fi
grep -v '^depends_on:' "$TEMPLATE_SRC" > "$RB/00_Templates/Task_Template.md"
RED_FETCH="$RB/.scripts/fetch_next_task.sh"

CT() { (cd "$SB" && .scripts/create_task.sh "$@" 2>"$TMP/err"); }
base() { printf '%s\n' --title "$1" --project P --priority low --source-persona Executioner --epic none; }

# ---------------------------------------------------------------- create_task (C1, C2, C3)
rc=0
out="$(CT --title Dep_Task --project P --priority high --source-persona Executioner --epic none \
  --depends-on Dep_A --depends-on "[[Dep With Spaces]]" --depends-on "C1.2 Thing, other")" || rc=$?
eq "C1: create with three --depends-on exits 0" "$rc" 0
eq "C1: stdout is the task path" "$out" "02_Tasks/P/Dep_Task.md"
DT="$SB/02_Tasks/P/Dep_Task.md"
cp "$DT" "$TMP/Dep_Task.keep"
fmblock="$(awk 'NR==1{next} /^---$/{exit} {print}' "$DT")"
eq "C1: exactly one depends_on line in frontmatter" "$(printf '%s\n' "$fmblock" | grep -c '^depends_on:')" 1
eq "C1: depends_on value" "$(printf '%s\n' "$fmblock" | grep '^depends_on:')" \
  'depends_on: ["[[Dep_A]]", "[[Dep With Spaces]]", "[[C1.2 Thing, other]]"]'
eq "C1: depends_on directly after epic line" "$(printf '%s\n' "$fmblock" | grep -A1 '^epic:' | tail -1 | cut -c1-11)" "depends_on:"
eq "C1: depends_on is the last frontmatter line" "$(printf '%s\n' "$fmblock" | tail -1 | cut -c1-11)" "depends_on:"
hasnt "C1: no placeholder left" "$(cat "$DT")" "{{"
hasnt "C1: template comment absent" "$(cat "$DT")" "optional: titles of tasks"

rc=0; out="$(CT --title Same_T --project P --priority medium --source-persona Executioner --epic none)" || rc=$?
eq "C2: create without --depends-on exits 0" "$rc" 0
eq "C2: no depends_on line at all" "$(grep -c '^depends_on' "$SB/02_Tasks/P/Same_T.md")" 0
if [ "$RED_OK" = 1 ]; then
  rc=0; (cd "$RB" && .scripts/create_task.sh --title Same_T --project P --priority medium --source-persona Executioner --epic none >/dev/null 2>&1) || rc=$?
  eq "C2: pre-change create_task runs in RB" "$rc" 0
  if cmp -s <(grep -v '^created:' "$SB/02_Tasks/P/Same_T.md") <(grep -v '^created:' "$RB/02_Tasks/P/Same_T.md"); then
    pass "C2: output byte-identical to pre-change create_task"
  else
    fail "C2: output differs from pre-change create_task"
  fi
  rc=0; (cd "$RB" && .scripts/create_task.sh --title Red_T --project P --priority low --source-persona Executioner --epic none --depends-on X >/dev/null 2>&1) || rc=$?
  eq "C2 RED: pre-change create_task rejects --depends-on (exit 3)" "$rc" 3
fi

refuse() { # label title args...
  local label="$1" title="$2"; shift 2
  local rc=0
  CT --title "$title" --project P --priority low --source-persona Executioner --epic none "$@" >/dev/null || rc=$?
  eq "C3: $label exits 3" "$rc" 3
  has "C3: $label stderr names --depends-on" "$(cat "$TMP/err")" "--depends-on"
  [ ! -e "$SB/02_Tasks/P/$title.md" ] && pass "C3: $label creates no file" || fail "C3: $label created a file"
}
refuse "empty value" R1 --depends-on ""
refuse "missing value" R2 --depends-on
refuse "none" R3 --depends-on none
refuse "slash" R4 --depends-on "a/b"
refuse "quote" R5 --depends-on 'X"Y'
refuse "bracket" R6 --depends-on "a[b"
refuse "backslash" R7 --depends-on 'a\b'
refuse "self" Self_T --depends-on Self_T
refuse "self wiki-link" Self_T2 --depends-on "[[Self_T2]]"
refuse "second value bad" R8 --depends-on Good --depends-on "x/y"

# ---------------------------------------------------------------- template (C4)
. "$SCRIPTS/lib_section.sh"
fm_keys() { # file -> space-joined frontmatter keys other than depends_on
  awk 'NR == 1 { next } /^---$/ { exit } /^[[:space:]]/ { next } /^#/ { next } /^$/ { next }
       { k = $0; sub(/:.*/, "", k); if (k != "depends_on") printf "%s ", k }' "$1"
}
REF_KEYS=""; [ "$RED_OK" = 1 ] && REF_KEYS="$(red_show 00_Templates/Task_Template.md > "$TMP/ref_tpl.md"; fm_keys "$TMP/ref_tpl.md")"
N_NAMES="$(grep -m1 'split("' "$SCRIPTS/lib_section.sh" | sed 's/.*split("\([^"]*\)".*/\1/' | awk -F'|' '{print NF}')"
tpl_check() { # file; returns 0 when the template satisfies every structural rule
  local f="$1" fm dl el tl
  [ "$(head -1 "$f")" = "---" ] || return 1
  fm="$(awk 'NR == 1 { next } /^---$/ { exit } { print }' "$f")"
  [ "$(printf '%s\n' "$fm" | grep -c '^depends_on:')" = 1 ] || return 1
  dl="$(printf '%s\n' "$fm" | grep -n '^depends_on:' | cut -d: -f1)"
  el="$(printf '%s\n' "$fm" | grep -nxF 'epic: {{epic}}' | head -1 | cut -d: -f1)"
  [ -n "$el" ] && [ "$dl" = "$((el + 1))" ] || return 1
  printf '%s\n' "$fm" | grep '^depends_on:' | grep -qF -- '--depends-on' || return 1
  tl="$(printf '%s\n' "$fm" | grep -n '^type:' | head -1 | cut -d: -f1)"
  [ -n "$tl" ] && [ "$(printf '%s\n' "$fm" | sed -n "$((tl + 1))p")" = "epic: {{epic}}" ] || return 1
  [ -n "$REF_KEYS" ] && [ "$(fm_keys "$f")" = "$REF_KEYS" ] || return 1
  awk "$SECTION_AWK"'
    { fenced = sec_fence($0) }
    !fenced && /^## / {
      nh++; i = sec_tpl_idx($0)
      if (i <= 0 || i <= last) bad = 1
      last = i
      hn = sec_heading_name($0); gsub(/ /, "_", hn); cur = tolower(hn)
    }
    /^<!-- write_task_section section=[A-Za-z0-9_]+ -->$/ {
      k = $0; sub(/^<!-- write_task_section section=/, "", k); sub(/ -->$/, "", k)
      seen[k]++
      if (seen[k] > 1 || k != cur) bad = 1
    }
    END { if (nh != n) bad = 1; exit bad ? 1 : 0 }
  ' n="$N_NAMES" "$f" || return 1
  return 0
}
if tpl_check "$TEMPLATE_SRC"; then pass "C4: live template passes tpl_check"; else fail "C4: live template fails tpl_check"; fi

TPL_DIR="$TMP/tpl"; mkdir -p "$TPL_DIR"
awk '/^## .*COMPLETION SUMMARY/ { print "## Stray Header" } { print }' "$TEMPLATE_SRC" > "$TPL_DIR/stray_header.md"
awk '{ print } !d && /^<!-- write_task_section section=/ { print "<!-- write_task_section section=bogus -->"; d = 1 }' "$TEMPLATE_SRC" > "$TPL_DIR/bogus_anchor.md"
awk '{ print } /^depends_on:/ { print "depends_on: []    # --depends-on again" }' "$TEMPLATE_SRC" > "$TPL_DIR/second_depends.md"
awk 'NR == FNR { if (!t && /^type:/) { t = $0 } if (!p && /^priority:/) { p = $0 } next }
     !st && /^type:/ { print p; st = 1; next } !sp && /^priority:/ { print t; sp = 1; next } { print }' \
  "$TEMPLATE_SRC" "$TEMPLATE_SRC" > "$TPL_DIR/swapped.md"
[ "$RED_OK" = 1 ] && red_show 00_Templates/Task_Template.md > "$TPL_DIR/pre_change.md"
for c in stray_header bogus_anchor second_depends swapped pre_change; do
  if [ ! -s "$TPL_DIR/$c.md" ]; then fail "C4 RED: $c copy missing"; continue; fi
  if tpl_check "$TPL_DIR/$c.md"; then fail "C4 RED: $c copy passes tpl_check"; else pass "C4 RED: $c copy fails tpl_check"; fi
done

# ---------------------------------------------------------------- fetch helpers
mk() { # path name status prio [extra frontmatter text]
  mkdir -p "$(dirname "$1")"
  { printf -- '---\nproject: [[P]]\nstatus: %s\ntype: task\npriority: %s\n' "$3" "$4"
    [ -n "${5:-}" ] && printf '%s\n' "$5"
    printf -- '---\n# %s\n' "$2"; } > "$1"
}
tp() { mk "$SB/02_Tasks/P/$1.md" "$@"; }
tq() { mk "$SB/02_Tasks/Q/$1.md" "$@"; }
ta() { mk "$SB/99_Archive/Tasks/2026/P/$1.md" "$@"; }
reset() { rm -f "$SB"/02_Tasks/P/*.md "$SB"/02_Tasks/Q/*.md "$SB"/99_Archive/Tasks/2026/P/*.md; chmod -R u+rwx "$SB" 2>/dev/null; }
brd() { { printf -- '---\nkanban-plugin: board\n---\n\n## Todo\n'; for n in "$@"; do printf -- '- [ ] [[%s]]\n' "$n"; done; printf '\n## Done\n'; } > "$SB/B.md"; }
fetch_with() { # script
  FRC=0; FOUT="$("$1" --project P --board "$SB/B.md" --tasks-dir "$SB/02_Tasks/P" 2>"$TMP/ferr")" || FRC=$?
}
expect() { # label want_out want_rc
  fetch_with "$SB/.scripts/fetch_next_task.sh"
  if [ "$FOUT" = "$2" ] && [ "$FRC" = "$3" ] && [ ! -s "$TMP/ferr" ]; then pass "$1"
  else fail "$1 (got '$FOUT' rc=$FRC stderr='$(cat "$TMP/ferr")', want '$2' rc=$3)"; fi
}
skipped() { expect "$1" "" 1; }   # dependent alone on the board
returned() { expect "$1" "Dep_T" 0; }
# one dependent (Dep_T, high) with the given depends_on text
dependent() { tp Dep_T todo high "$1"; brd Dep_T; }

# ---------------------------------------------------------------- C5 round trip
reset
brd Dep_Task
tp Dep_A todo low; tp "Dep With Spaces" done low; ta "C1.2 Thing, other" done low
cp "$TMP/Dep_Task.keep" "$SB/02_Tasks/P/Dep_Task.md"
skipped "C5: created task skipped while Dep_A is todo"
tp Dep_A done low
expect "C5: created task returned once all three dependencies are done (one archived)" "Dep_Task" 0

# ---------------------------------------------------------------- F1 to F5
reset
tp Live_Dep done low; ta Arch_Dep done low
dependent 'depends_on: ["[[Live_Dep]]", "[[Arch_Dep]]"]'
returned "F1: all met (live + archived done) returns the task"

reset
tp Live_Dep done low; tp Open_Dep todo low
dependent 'depends_on: [[[Live_Dep]], [[Open_Dep]]]'
tp Plain todo low; brd Dep_T Plain
expect "F2: one unmet, high-priority dependent loses to plain task" "Plain" 0
brd Dep_T; skipped "F2: one unmet alone gives rc 1"
fetch_with "$RED_FETCH"
if [ "$RED_OK" = 1 ]; then eq "F2 RED: pre-change fetch returns the unmet dependent" "$FOUT/$FRC" "Dep_T/0"; fi
tp Open_Dep done low; returned "F2: control, dependency flipped to done returns it"

reset
tp Dep_A deferred low; dependent 'depends_on: [Dep_A]'
skipped "F3: deferred dependency skips"
tp Dep_A done low; returned "F3: control, deferred flipped to done returns it"

reset
tp Dep_A blocked low; dependent 'depends_on: [Dep_A]'
skipped "F4: blocked dependency skips"
tp Dep_A in_progress low; skipped "F4: in_progress dependency skips"

reset
dependent 'depends_on: [Never_Created]'
skipped "F5: missing dependency skips"
tq Never_Created done low; returned "F5: control, done in another project returns it"

# ---------------------------------------------------------------- F6 multi-line
reset
tp D1 done low; tp D2 done low; tp D3 done low
dependent $'depends_on:\n  - [[D1]]\n  - [[D2]]'
returned "F6: indented unquoted wiki-link items"
dependent $'depends_on:\n- D1\n- D2'
returned "F6: column-0 items"
dependent $'depends_on:\n  - "[[D1]]"\n  # a note between items\n  - "[[D2]]"'
returned "F6: quoted items with a comment line between"
tp D3 todo low
dependent $'depends_on:\n  - [[D1]]\n  - [[D2]]\n  - [[D3]]'
skipped "F6: control, only the third item is todo"
tp D3 done low
dependent $'depends_on:\n  - [[D1]]\n  - [[D2]]\nlocale: ru'
returned "F6: next key ends the list"

# Value on the next indented line (valid YAML continuation). Pre-fix reader = the current
# script minus the continuation rule, so the RED control cannot drift from the real reader.
PREFIX="$SB/.scripts/fetch_prefix_fix.sh"
CONT_RULE='      if ($0 ~ /^[ \t]/) { value(trim($0)); exit }'
grep -vxF -- "$CONT_RULE" "$SB/.scripts/fetch_next_task.sh" > "$PREFIX"; chmod +x "$PREFIX"
if [ "$(grep -cxF -- "$CONT_RULE" "$SB/.scripts/fetch_next_task.sh")" = 1 ] && ! cmp -s "$PREFIX" "$SB/.scripts/fetch_next_task.sh"; then
  pass "F6c: pre-fix reader derived (continuation rule found once and removed)"
else
  fail "F6c: continuation rule not found exactly once in fetch_next_task.sh"
fi
cont_case() { # label continuation-line-for-D1-and-T1
  local label="$1" l_met="$2" l_unmet="$3"
  reset
  tp D1 done low; tp T1 done low
  dependent "$l_met"
  returned "F6c $label: both dependencies done returns the task"
  tp T1 todo low
  skipped "F6c $label: control, T1 todo skips"
  fetch_with "$PREFIX"
  eq "F6c $label RED: pre-fix reader returns the task with T1 todo" "$FOUT/$FRC" "Dep_T/0"
  tp T1 deferred low
  skipped "F6c $label: deferred T1 skips"
  rm -f "$SB/02_Tasks/P/T1.md"
  skipped "F6c $label: missing T1 skips"
  tp T1 done low
  dependent "$l_unmet"
  returned "F6c $label: second form, T1 done returns the task"
  tp T1 todo low
  skipped "F6c $label: second form, T1 todo skips"
}
cont_case "flow list" $'depends_on:\n  [D1, T1]' $'depends_on:\n  [T1]'
cont_case "wiki-link" $'depends_on:\n  [[T1]]' $'depends_on: # note\n\n  # c\n  [[T1]] # trailing'
cont_case "quoted scalar" $'depends_on:\n  "[[T1]]"' $'depends_on:\n  \'T1\''
reset
tp T1 done low
dependent $'depends_on:\n  [D1, T1'
skipped "F6c: unterminated continuation flow list fails closed"
dependent $'depends_on:\n  none'
returned "F6c: continuation none means no dependencies"
dependent $'depends_on:\n  [[T1]]\nlocale: ru'
returned "F6c: continuation value then next key"
tp T1 todo low
skipped "F6c: continuation value then next key, T1 todo skips"
dependent $'depends_on:\nlocale: ru'
returned "F6c: column-0 key right after empty depends_on means no dependencies"
rm -f "$PREFIX"

# ---------------------------------------------------------------- F7 spaces, F8 commas
reset
tp "Dep With Spaces" done low
dependent 'depends_on: ["[[Dep With Spaces]]"]'; returned "F7: spaces, quoted flow list, done"
dependent $'depends_on:\n  - [[Dep With Spaces]]'; returned "F7: spaces, block list, done"
tp "Dep With Spaces" todo low
dependent 'depends_on: ["[[Dep With Spaces]]"]'; skipped "F7: spaces, flow list, todo"
dependent $'depends_on:\n  - [[Dep With Spaces]]'; skipped "F7: spaces, block list, todo"
tp "Dep With Spaces" done low
rm -f "$SB/02_Tasks/P/Dep_T.md"
tp "My Task With Spaces" todo high 'depends_on: ["[[Dep With Spaces]]"]'; brd "My Task With Spaces"
expect "F7: board task with spaces in its own title is returned" "My Task With Spaces" 0

reset
tp "C1.2 Thing, other" done low; tp Dep_A done low
dependent 'depends_on: ["[[C1.2 Thing, other]]", "[[Dep_A]]"]'; returned "F8: comma title in quoted flow list, done"
dependent 'depends_on: [[[C1.2 Thing, other]], [[Dep_A]]]'; returned "F8: comma title in wiki-link flow list, done"
tp "C1.2 Thing, other" todo low
dependent 'depends_on: ["[[C1.2 Thing, other]]", "[[Dep_A]]"]'; skipped "F8: comma title todo skips (quoted)"
dependent 'depends_on: [[[C1.2 Thing, other]], [[Dep_A]]]'; skipped "F8: comma title todo skips (wiki-links)"

# ---------------------------------------------------------------- F9 no-dependency forms, single form
reset
TPL_LINE="$(grep '^depends_on:' "$TEMPLATE_SRC" | head -1)"
tp Dep_T todo high; brd Dep_T; returned "F9: no field"
dependent 'depends_on:'; returned "F9: empty depends_on:"
dependent 'depends_on: []'; returned "F9: depends_on: []"
dependent 'depends_on: none'; returned "F9: depends_on: none"
if [ -n "$TPL_LINE" ]; then dependent "$TPL_LINE"; returned "F9: exact template line with its comment"; else fail "F9: template has no depends_on line"; fi
tp Dep_A done low; dependent 'depends_on: [[Dep_A]]'; returned "F9: single form, done"
tp Dep_A todo low; skipped "F9: single form, todo"

# ---------------------------------------------------------------- F10 to F13
reset
tp Dep_A done low; dependent 'depends_on: [[Dep_A|shown]]'; returned "F10: alias resolves to Dep_A"

reset
tq Dup done low; ta Dup todo low
dependent 'depends_on: [Dup]'; skipped "F11: duplicate, one copy todo"
ta Dup done low; returned "F11: duplicate, both copies done"

reset
tp Self_T todo high 'depends_on: [[Self_T]]'; tp Plain todo low
brd Self_T Plain; expect "F12: self-dependency skipped, plain task returned" "Plain" 0
brd Self_T; expect "F12: self-dependency alone gives rc 1" "" 1

reset
tp Cyc_A todo high 'depends_on: [[Cyc_B]]'; tp Cyc_B todo high 'depends_on: [[Cyc_A]]'; tp Plain todo low
brd Cyc_A Cyc_B Plain; expect "F13: cycle skipped, plain task returned" "Plain" 0
brd Cyc_A Cyc_B; expect "F13: cycle alone gives rc 1 and returns" "" 1

# ---------------------------------------------------------------- F14 unterminated flow lists
reset
tp Dep_A done low; tp Dep_B done low
dependent 'depends_on: ["[[Dep_A]]", "[[Dep_B]]"'; skipped "F14a: unclosed bracket, balanced quotes"
dependent 'depends_on: ["[[Dep_A]]", "[[Dep_B]]"]'; returned "F14a-ok: control with closing bracket"
dependent 'depends_on: [Dep_A, Dep_B'; skipped "F14b: unclosed bracket, unquoted"
dependent 'depends_on: [Dep_A, Dep_B]'; returned "F14b-ok: control with closing bracket"
dependent 'depends_on: ["[[Dep_A]]", "[[Dep_B]]]'; skipped "F14c: unterminated quote"
dependent 'depends_on: [[[Dep_A]]'; skipped "F14: odd wiki-link brackets match no file"

# ---------------------------------------------------------------- F15 unreadable dependency
reset
tp Dep_A done low; dependent 'depends_on: [Dep_A]'; tp Plain todo low
chmod 000 "$SB/02_Tasks/P/Dep_A.md"
brd Dep_T Plain; expect "F15: unreadable dependency skipped, plain task returned" "Plain" 0
brd Dep_T; skipped "F15: unreadable dependency alone gives rc 1"
chmod 644 "$SB/02_Tasks/P/Dep_A.md"

# ---------------------------------------------------------------- F16 equivalence without depends_on
reset
mk "$SB/02_Tasks/P/Epic_X.md" Epic_X todo critical; sed -i.bak 's/^type: task/type: epic/' "$SB/02_Tasks/P/Epic_X.md"; rm -f "$SB/02_Tasks/P/Epic_X.md.bak"
tp Blk blocked high; tp Dfr deferred high; tp Dn done high
tp T1 todo medium; tp T2 todo medium; tp T3 todo low; tp T4 todo high; tp T5 todo high
brd Epic_X Blk Dfr Dn T1 T2 T3 T4 T5
if [ "$RED_OK" = 1 ]; then
  step=0
  for done_name in "" T4 T5 T1 T2 T3; do
    [ -n "$done_name" ] && tp "$done_name" done low
    fetch_with "$SB/.scripts/fetch_next_task.sh"; new="$FOUT/$FRC"
    fetch_with "$RED_FETCH"; old="$FOUT/$FRC"
    step=$((step + 1))
    eq "F16: state $step new fetch equals pre-change fetch" "$new" "$old"
  done
  eq "F16: final state is exhausted (rc 1)" "$new" "/1"
  rm -f "$SB/B.md"
  rc_new=0; "$SB/.scripts/fetch_next_task.sh" --project P --board "$SB/nope.md" --tasks-dir "$SB/02_Tasks/P" >/dev/null 2>&1 || rc_new=$?
  rc_old=0; "$RED_FETCH" --project P --board "$SB/nope.md" --tasks-dir "$SB/02_Tasks/P" >/dev/null 2>&1 || rc_old=$?
  eq "F16: missing board exit 2 unchanged" "$rc_new/$rc_old" "2/2"
  rc_new=0; "$SB/.scripts/fetch_next_task.sh" --bogus >/dev/null 2>&1 || rc_new=$?
  rc_old=0; "$RED_FETCH" --bogus >/dev/null 2>&1 || rc_old=$?
  eq "F16: unknown arg exit 2 unchanged" "$rc_new/$rc_old" "2/2"
fi

# ---------------------------------------------------------------- D1 sibling-task criteria mapping (DoD 5)
SIB="$REPO_ROOT/02_Tasks/TiTan_LLM_OS/Task_YAML_Epic_Fields_And_Plan_Check.md"
if [ ! -f "$SIB" ]; then
  SIB=""; for f in "$REPO_ROOT"/99_Archive/Tasks/*/TiTan_LLM_OS/Task_YAML_Epic_Fields_And_Plan_Check.md; do [ -f "$f" ] && SIB="$f"; done
fi
MAP="$(cat <<'EOF'
1|create_task.sh accepts --epic, --depends-on, --files and writes them to frontmatter.|--depends-on delivered here; --epic delivered earlier by Git_Flow_A_Mandatory_Epic_Field; --files remains
2|fetch_next_task.sh skips tasks whose depends_on are not all done.|delivered here
3|plan_check.sh fails each violated rule with a distinct message; one test per rule.|remains
4|Existing tasks without the new fields still fetch exactly as before.|delivered here for depends_on; the files half remains
O|Add epic, depends_on and files to Task_Template.md and create_task.sh|depends_on delivered here, plus multi-line YAML lists and the depends_on gate in fetch_next_task.sh; epic delivered earlier by Git_Flow_A_Mandatory_Epic_Field; files remains
EOF
)"
D1_OK=1
if [ -z "$SIB" ]; then
  fail "D1: sibling task file Task_YAML_Epic_Fields_And_Plan_Check.md not found"; D1_OK=0
else
  while IFS='|' read -r id txt st; do
    if [ "$id" = "O" ]; then
      if grep -A1 'Declarative Objective' "$SIB" | tail -1 | grep -qF -- "$txt"; then pass "D1: Objective text found after the Declarative Objective header"
      else fail "D1: Objective text not found after the Declarative Objective header"; D1_OK=0; fi
    else
      if grep -qxF -- "$id. $txt" "$SIB"; then pass "D1: DoD $id text found verbatim"
      else fail "D1: DoD $id text not found verbatim"; D1_OK=0; fi
    fi
  done <<EOF
$MAP
EOF
  if grep -qxF -- "5. fetch_next_task.sh skips tasks whose depends_on are not all done." "$SIB"; then
    fail "D1 RED: mutated entry (DoD 2 text under number 5) was found"; D1_OK=0
  else pass "D1 RED: mutated entry (DoD 2 text under number 5) is not found"; fi
fi

# ---------------------------------------------------------------- live safety
eq "live: 03_Brain and 01_Projects status unchanged" "$(git -C "$REPO_ROOT" status --porcelain -- 03_Brain 01_Projects 2>/dev/null)" "$PROTECTED_BEFORE"
echo "NOTE: live 02_Tasks checksum before=$LIVE_BEFORE after=$(live_sum)"

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) FAILED"; exit 1; fi

echo "DELIVERED for Task_YAML_Epic_Fields_And_Plan_Check:"
while IFS='|' read -r id txt st; do
  if [ "$id" = "O" ]; then label="Objective"; else label="DoD $id"; fi
  printf '  %s "%s": %s\n' "$label" "$txt" "$st"
done <<EOF
$MAP
EOF
echo "  REMAINS with Task_YAML_Epic_Fields_And_Plan_Check: the files field in Task_Template.md and create_task.sh (Objective, DoD 1 --files); DoD 3 plan_check.sh and all its rules; DoD 4 for the files field"
echo "ALL GREEN"
exit 0
