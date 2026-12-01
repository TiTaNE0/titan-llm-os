#!/usr/bin/env bash
# DoD 5: the Verification Output names which criteria of Task_YAML_Epic_Fields_And_Plan_Check this task
# delivered. Runs the task's own new test file (not the smoke test, not any suite loop) behind
# ACC_SKIP_GATEWAY=1 and checks the mapping block it prints against the sibling task file (read-only grep).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
if [ "${ACC_SKIP_GATEWAY:-}" != 1 ]; then echo "skip: ACC_SKIP_GATEWAY=1 not set"; exit 0; fi
G="$VAULT/tests/test_fetch_depends_on.sh"
[ -f "$G" ] && ok "tests/test_fetch_depends_on.sh exists" || { bad "tests/test_fetch_depends_on.sh missing"; finish; }
rc=0; out="$(cd "$VAULT" && /bin/bash "$G" 2>&1)" || rc=$?
eq "new test exits 0" "$rc" 0
eq "last line is ALL GREEN" "$(printf '%s\n' "$out" | tail -1)" "ALL GREEN"
hasnt "no FAIL line" "$out" "FAIL:"
has "names the sibling task" "$out" "Task_YAML_Epic_Fields_And_Plan_Check"
blk="$(printf '%s\n' "$out" | sed -n '/^DELIVERED for/,$p')"
[ -n "$blk" ] && ok "DELIVERED block printed" || bad "DELIVERED block missing"
for k in 'DoD 1 "' 'DoD 2 "' 'DoD 3 "' 'DoD 4 "' 'Objective "' 'REMAINS'; do has "block has '$k'" "$blk" "$k"; done
line() { printf '%s\n' "$blk" | grep -F -- "$1" | head -1; }
l1="$(line 'DoD 1 "')"; l2="$(line 'DoD 2 "')"; l3="$(line 'DoD 3 "')"; l4="$(line 'DoD 4 "')"; lo="$(line 'Objective "')"; lr="$(line 'REMAINS')"
has "DoD 1: --depends-on delivered here" "$l1" "--depends-on delivered here"
has "DoD 1: --files remains" "$l1" "--files remains"
has "DoD 2: delivered here" "$l2" "delivered here"
has "DoD 3: plan_check remains" "$l3" "remains"
hasnt "DoD 3: not claimed delivered" "$l3" "delivered here"
has "DoD 4: delivered here for depends_on" "$l4" "delivered here for depends_on"
has "DoD 4: files half remains" "$l4" "files half remains"
has "Objective: depends_on delivered" "$lo" "depends_on delivered here"
has "Objective: files remains" "$lo" "files remains"
has "REMAINS names plan_check" "$lr" "plan_check.sh"
has "REMAINS names --files" "$lr" "files field"

# the quoted criterion texts exist verbatim in the sibling task (so it is not built twice by mistake)
SIB="$VAULT/02_Tasks/TiTan_LLM_OS/Task_YAML_Epic_Fields_And_Plan_Check.md"
if [ ! -f "$SIB" ]; then SIB="$(ls "$VAULT"/99_Archive/Tasks/*/TiTan_LLM_OS/Task_YAML_Epic_Fields_And_Plan_Check.md 2>/dev/null | head -1)"; fi
if [ -z "$SIB" ] || [ ! -f "$SIB" ]; then bad "sibling task file not found"; else
  for id in 1 2 3 4; do
    t="$(printf '%s\n' "$blk" | sed -n "s/^  DoD $id \"\\(.*\\)\": .*/\\1/p")"
    [ -n "$t" ] && grep -qxF -- "$id. $t" "$SIB" && ok "DoD $id text matches sibling DoD line $id" || bad "DoD $id text '$t' not found as '$id. ...' in sibling"
  done
  t="$(printf '%s\n' "$blk" | sed -n 's/^  Objective "\(.*\)": .*/\1/p')"
  [ -n "$t" ] && grep -qF -- "$t" "$SIB" && ok "Objective text found in sibling" || bad "Objective text not found in sibling"
  grep -qxF -- "5. fetch_next_task.sh skips tasks whose depends_on are not all done." "$SIB" && bad "sibling unexpectedly has a DoD 5" || ok "mutated numbering is not in the sibling (RED control)"
fi

# the block only appears when the run is green: a run that fails prints no DELIVERED block
mkdir -p "$TMP/fv/tests" "$TMP/fv/.scripts" "$TMP/fv/00_Templates"
cp "$G" "$TMP/fv/tests/"; cp "$VAULT/.scripts/"*.sh "$TMP/fv/.scripts/" 2>/dev/null; cp "$VAULT/00_Templates/Task_Template.md" "$TMP/fv/00_Templates/"
sed -i '' 's/^depends_on:.*/# removed/' "$TMP/fv/00_Templates/Task_Template.md"
rc=0; out2="$(cd "$TMP/fv" && git init -q . 2>/dev/null; /bin/bash tests/test_fetch_depends_on.sh 2>&1)" || rc=$?
[ "$rc" != 0 ] && ok "test goes red when the template lacks the depends_on line (copy)" || bad "test stays green on a template without depends_on"
hasnt "no DELIVERED block on a red run" "$out2" "DELIVERED for"
has "the red run names the template/create_task checks" "$out2" "FAIL: C"
finish
