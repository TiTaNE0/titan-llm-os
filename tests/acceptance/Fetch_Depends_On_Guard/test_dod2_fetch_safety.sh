#!/usr/bin/env bash
# DoD 2: self-dependency and cycles stay skipped and never loop; unterminated lists fail closed.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# bounded run: a loop would hang, so fetch runs under a watchdog
tfetch() { # sets RC OUT; rc 124 = timeout
  RC=0
  "$SB/.scripts/fetch_next_task.sh" --project P --board "$SB/B.md" --tasks-dir "$SB/02_Tasks/P" >"$TMP/o" 2>"$TMP/e" &
  local pid=$! n=0
  while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n+1)); done
  if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; RC=124; else wait "$pid" || RC=$?; fi
  OUT="$(cat "$TMP/o")"; ERR="$(cat "$TMP/e")"
}

# self dependency (status todo, depends on itself)
newsb self; task 02_Tasks/P/S1.md todo high 'depends_on: ["[[S1]]"]'; task 02_Tasks/P/Plain.md todo low
board S1 Plain; tfetch; eq "self-dependency skipped, plain task returned" "$OUT" "Plain"; eq "  rc" "$RC" 0
board S1; tfetch; eq "self-dependency alone: rc 1" "$RC" 1; eq "  stdout empty" "$OUT" ""
task 02_Tasks/P/S1.md todo high 'depends_on:' '  - [[S1]]'; tfetch; eq "block-list self-dependency alone: rc 1" "$RC" 1

# cycle A <-> B, three-cycle, and a task hanging off a cycle
newsb cyc
task 02_Tasks/P/Cyc_A.md todo high 'depends_on: ["[[Cyc_B]]"]'
task 02_Tasks/P/Cyc_B.md todo high 'depends_on: ["[[Cyc_A]]"]'
task 02_Tasks/P/Plain.md todo low
board Cyc_A Cyc_B; tfetch; eq "2-cycle alone: rc 1 (no hang)" "$RC" 1; eq "  stdout empty" "$OUT" ""
board Cyc_A Cyc_B Plain; tfetch; eq "2-cycle: plain task returned" "$OUT" "Plain"
task 02_Tasks/P/C1.md todo high 'depends_on: [C2]'; task 02_Tasks/P/C2.md todo high 'depends_on: [C3]'; task 02_Tasks/P/C3.md todo high 'depends_on: [C1]'
board C1 C2 C3; tfetch; eq "3-cycle alone: rc 1 (no hang)" "$RC" 1
task 02_Tasks/P/Tail.md todo high 'depends_on: [C1]'; board Tail C1; tfetch; eq "task hanging off a cycle skipped" "$RC" 1
# chain: a dependency that itself waits on something is not done
newsb chain; task 02_Tasks/P/Mid.md todo high 'depends_on: [Base]'; task 02_Tasks/P/Top.md todo high 'depends_on: [Mid]'
board Top Mid; tfetch; eq "chain with missing base: nothing returned" "$RC" 1
dep 02_Tasks/P/Base.md done; tfetch; eq "chain base done: Mid (not Top) returned" "$OUT" "Mid"

# unterminated flow lists: dependencies exist and are done, so only the parse can keep the task skipped
newsb unterm; dep 02_Tasks/P/Dep_A.md done; dep 02_Tasks/P/Dep_B.md done
dependent 'depends_on: ["[[Dep_A]]", "[[Dep_B]]"]'; returned "control: closed quoted list returns"
dependent 'depends_on: ["[[Dep_A]]", "[[Dep_B]]"';   skipped "unclosed bracket, quotes balanced"
dependent 'depends_on: [Dep_A, Dep_B]'; returned "control: closed bare list returns"
dependent 'depends_on: [Dep_A, Dep_B';  skipped "unclosed bracket, unquoted"
dependent 'depends_on: ["[[Dep_A]]", "[[Dep_B]]]'; skipped "unterminated quote swallows the closing bracket"
dependent "depends_on: ['[[Dep_A]]', '[[Dep_B]]]"; skipped "unterminated single quote"
dependent 'depends_on: [[[Dep_A]]'; skipped "single wiki-link with an extra bracket never matches a file"
dependent 'depends_on: [Dep_A'; skipped "one-item unclosed list"
dependent 'depends_on: ['; skipped "bare open bracket"
dependent 'depends_on: ["[[Dep_A]]"   # forgot the bracket'; skipped "unclosed list with trailing comment"
# an unclosed list must not be rescued by a later frontmatter line
dependent 'depends_on: [Dep_A, Dep_B' 'tags: [x]'; skipped "unclosed list followed by a closed bracket on the next line"
# no stderr noise, no abort of other tasks
task 02_Tasks/P/Plain.md todo low; dependent 'depends_on: [Dep_A, Dep_B'; board T Plain; fetch
eq "malformed list: next task returned" "$OUT" "Plain"; eq "  rc 0" "$RC" 0; eq "  silent" "$ERR" ""

# closed list followed by a comment containing brackets or commas
newsb cmt; dep 02_Tasks/P/Dep_A.md done
dependent 'depends_on: [Dep_A]   # was [Old], then more'; returned "comment after closed list with brackets"
dependent 'depends_on: []   # nothing, see [[Elsewhere]]'; returned "empty list with comment"

# pre-change fetch returns the malformed ones (the guard is new behaviour)
newsb redu red; dep 02_Tasks/P/Dep_A.md done; dependent 'depends_on: [Dep_A'; board T; fetch "$SB"
eq "RED: pre-change fetch returns the unterminated-list task" "$OUT" "T"
finish
