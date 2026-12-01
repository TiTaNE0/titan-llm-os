#!/usr/bin/env bash
# DoD 2 (reader): single-line and multi-line YAML lists, quoted and wiki-link names, names with
# spaces and commas, aliases, and the created-by-create_task round trip.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# each form is tried with its deps all done (returned) and one unmet (skipped)
form() { # label fm-line...  ; deps Dep_A and "Dep B" ; flip Dep B to todo for the unmet case
  local label="$1"; shift
  newsb "f_$$_$RANDOM"; dep 02_Tasks/P/Dep_A.md done; dep "02_Tasks/P/Dep B.md" done
  dependent "$@"; returned "$label all done"
  dep "02_Tasks/P/Dep B.md" todo; skipped "$label one todo"
  dep "02_Tasks/P/Dep B.md" done; dep 02_Tasks/P/Dep_A.md todo; skipped "$label first todo"
}
form "flow quoted wiki-links" 'depends_on: ["[[Dep_A]]", "[[Dep B]]"]'
form "flow unquoted wiki-links" 'depends_on: [[[Dep_A]], [[Dep B]]]'
form "flow bare names" 'depends_on: [Dep_A, Dep B]'
form "flow single-quoted" "depends_on: ['Dep_A', '[[Dep B]]']"
form "flow with trailing comment" 'depends_on: [Dep_A, Dep B]   # why'
form "flow with alias" 'depends_on: ["[[Dep_A|shown]]", "[[Dep B|x y]]"]'
form "block indented unquoted" 'depends_on:' '  - [[Dep_A]]' '  - [[Dep B]]'
form "block column 0" 'depends_on:' '- Dep_A' '- Dep B'
form "block quoted with comment line" 'depends_on:' '  - "[[Dep_A]]"' '  # note' '  - "[[Dep B]]"'
form "block with blank line between" 'depends_on:' '  - [[Dep_A]]' '' '  - [[Dep B]]'
form "block followed by another key" 'depends_on:' '  - [[Dep_A]]' '  - [[Dep B]]' 'locale: ru'
form "block, key with trailing comment" 'depends_on:    # list follows' '  - [[Dep_A]]' '  - [[Dep B]]'

# the reader must consume every line of a block list, not just the first
newsb blk3; dep 02_Tasks/P/D1.md done; dep 02_Tasks/P/D2.md done; dep 02_Tasks/P/D3.md todo
dependent 'depends_on:' '  - [[D1]]' '  - [[D2]]' '  - [[D3]]'; skipped "block list: only third item todo"
dep 02_Tasks/P/D3.md done; returned "block list: third item flipped to done"
# a key after the block is not an item
newsb blkkey; dep 02_Tasks/P/D1.md done
dependent 'depends_on:' '  - [[D1]]' 'files: [[NoSuchTask]]'; returned "block list ends at the next key"

# lone wiki-link (existing vault form) both ways
newsb lone; dep 02_Tasks/P/Dep_A.md todo; dependent 'depends_on: [[Dep_A]]'; skipped "lone wiki-link, dep todo"
dep 02_Tasks/P/Dep_A.md done; returned "lone wiki-link, dep done"
dependent 'depends_on: [[Dep_A]]   # trailing note'; returned "lone wiki-link with trailing comment"
dependent 'depends_on: "[[Dep_A]]"'; returned "quoted scalar wiki-link"
dependent 'depends_on: Dep_A'; returned "bare scalar"
dependent 'depends_on: [[Dep_A|shown]]'; returned "lone wiki-link with alias"

# names with commas (live titles contain them), in both list shapes
newsb comma; dep "02_Tasks/P/C15.8 Root, boot, pack.md" done; dep 02_Tasks/P/Dep_A.md done
dependent 'depends_on: ["[[C15.8 Root, boot, pack]]", "[[Dep_A]]"]'; returned "comma name, quoted flow"
dependent 'depends_on: [[[C15.8 Root, boot, pack]], [[Dep_A]]]'; returned "comma name, wiki-link flow"
dep "02_Tasks/P/C15.8 Root, boot, pack.md" todo
dependent 'depends_on: ["[[C15.8 Root, boot, pack]]", "[[Dep_A]]"]'; skipped "comma name todo, quoted flow"
dependent 'depends_on: [[[C15.8 Root, boot, pack]], [[Dep_A]]]'; skipped "comma name todo, wiki-link flow"
# splitting inside the name would look up 'C15.8 Root' and ' boot'; they must not be considered
dep "02_Tasks/P/C15.8 Root, boot, pack.md" done; dep "02_Tasks/P/C15.8 Root.md" todo
dependent 'depends_on: ["[[C15.8 Root, boot, pack]]"]'; returned "no split at commas inside quotes"

# a board task whose own title has spaces and which carries met deps
newsb selfspace; dep 02_Tasks/P/Dep_A.md done
task "02_Tasks/P/My Spaced Task.md" todo high 'depends_on: ["[[Dep_A]]"]'
board "My Spaced Task"; fetch; eq "spaced dependent title: stdout" "$OUT" "My Spaced Task"; eq "spaced dependent title: rc" "$RC" 0

# glob characters in names are literal
newsb glob; dep 02_Tasks/P/Real.md done
dependent 'depends_on: [R*]'; skipped "glob star in a name is literal"
dependent 'depends_on: [Rea?]'; skipped "glob question mark in a name is literal"

# create_task output is read back by the fetcher (round trip)
newsb rt; dep 02_Tasks/P/Dep_A.md todo
(cd "$SB" && .scripts/create_task.sh --title RT_Task --project P --priority high --source-persona Executioner --epic none \
   --depends-on Dep_A --depends-on "[[Dep With Spaces]]" --depends-on "C1.2 Thing, other" >/dev/null 2>&1) || bad "round trip: create_task failed"
board RT_Task
sed -i '' 's/^status: .*/status: todo/' "$SB/02_Tasks/P/RT_Task.md"
fetch; eq "round trip: skipped while Dep_A todo" "$RC" 1
dep 02_Tasks/P/Dep_A.md done; fetch; eq "round trip: still skipped, other deps missing" "$RC" 1
dep "02_Tasks/P/Dep With Spaces.md" done; fetch; eq "round trip: still skipped, comma dep missing" "$RC" 1
dep "99_Archive/Tasks/2026/P/C1.2 Thing, other.md" done; fetch; eq "round trip: returned with archived comma dep" "$OUT" "RT_Task"; eq "round trip rc" "$RC" 0

# RED: the pre-change fetch ignores depends_on, so these fixtures would be returned
newsb red red; dep 02_Tasks/P/Dep_A.md todo; dependent 'depends_on: ["[[Dep_A]]"]'; board T
fetch "$SB"; eq "RED: pre-change fetch returns the dependent despite the unmet dep" "$OUT" "T"
finish
