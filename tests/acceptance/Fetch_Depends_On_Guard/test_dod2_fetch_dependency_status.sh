#!/usr/bin/env bash
# DoD 2 / DoD 4: a task is returned only when every named dependency has status done, live or archived.
# deferred, blocked, in progress, todo, missing, unreadable, malformed, duplicated-not-all-done keep it skipped.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# every non-done status keeps the task skipped, done releases it (live dir)
for st in todo in_progress in-progress blocked deferred ""; do
  newsb "st"; dep 02_Tasks/P/Dep_A.md "$st"; dependent 'depends_on: ["[[Dep_A]]"]'
  skipped "dependency status '${st:-empty}'"
  dep 02_Tasks/P/Dep_A.md done; returned "dependency '${st:-empty}' flipped to done"
done
# a dependency whose frontmatter has no status field at all
newsb nostatus; printf -- '---\nproject: [[P]]\n---\n# x\n' > "$SB/02_Tasks/P/Dep_A.md"; dependent 'depends_on: [Dep_A]'; skipped "dependency without a status field"
# status with a lookalike value
newsb lookalike; dep 02_Tasks/P/Dep_A.md "done-ish"; dependent 'depends_on: [Dep_A]'; skipped "status done-ish is not done"
newsb lookalike2; dep 02_Tasks/P/Dep_A.md "Done"; dependent 'depends_on: [Dep_A]'; skipped "status Done (capital) is not done"

# a status line only in the body (not frontmatter) does not count
newsb bodystatus; printf -- '---\nproject: [[P]]\nstatus: todo\n---\nstatus: done\n' > "$SB/02_Tasks/P/Dep_A.md"; dependent 'depends_on: [Dep_A]'; skipped "status: done in body only"

# all met: live same project, live other project, archived (year/project layout), archived (year layout)
newsb allmet
dep 02_Tasks/P/L1.md done; dep 02_Tasks/Q/L2.md done
dep "99_Archive/Tasks/2026/P/A1.md" done; dep "99_Archive/Tasks/2025/Q/A2.md" done; dep "99_Archive/Tasks/2026/A3.md" done
dependent 'depends_on: [L1, L2, A1, A2, A3]'; returned "all met across live and archived layouts"
dep 02_Tasks/Q/L2.md deferred; skipped "one live cross-project dep deferred"
dep 02_Tasks/Q/L2.md done; dep "99_Archive/Tasks/2025/Q/A2.md" blocked; skipped "one archived dep blocked"
dep "99_Archive/Tasks/2025/Q/A2.md" done; dep "99_Archive/Tasks/2026/A3.md" todo; skipped "one flat-archive dep todo"

# one unmet loses to a lower-priority plain task; alone it is rc 1
newsb prio; dep 02_Tasks/P/Dep_A.md done; dep 02_Tasks/P/Dep_B.md todo
dependent 'depends_on: [Dep_A, Dep_B]'
task 02_Tasks/P/Plain.md todo low
board T Plain; fetch; eq "unmet high-priority dependent loses to low plain task" "$OUT" "Plain"; eq "  rc" "$RC" 0
dep 02_Tasks/P/Dep_B.md done; fetch; eq "met high-priority dependent wins" "$OUT" "T"

# missing: no file anywhere; control: appears in another project as done
newsb missing; dep 02_Tasks/P/Dep_A.md done; dependent 'depends_on: [Dep_A, Ghost]'; skipped "missing dependency"
dep 02_Tasks/Q/Ghost.md done; returned "missing dependency created in another project as done"

# duplicates across live/archive: all copies must be done
newsb dup; dep 02_Tasks/Q/Dup.md done; dep 99_Archive/Tasks/2026/P/Dup.md todo; dependent 'depends_on: [Dup]'
skipped "duplicate title, one copy todo"
dep 99_Archive/Tasks/2026/P/Dup.md done; returned "duplicate title, both done"

# empty/none/odd forms never resolve to a phantom dependency
newsb weird; dependent 'depends_on: ["[[]]"]'; returned "empty wiki-link item yields no dependency"
dependent 'depends_on: ["", ""]'; returned "empty quoted items yield no dependency"
dependent 'depends_on: [[[Dep_A]], ]'; skipped "trailing comma list still checks Dep_A (missing)"
dependent 'depends_on: ../etc/x'; skipped "path-like dependency is never resolved"
dependent 'depends_on: [a/b]'; skipped "slash name never resolves"
mkdir -p "$SB/02_Tasks/P/sub"; dep 02_Tasks/P/sub/x.md done; dependent 'depends_on: [sub/x]'; skipped "slash name does not reach into subfolders"

# unreadable dependency file: dependent skipped, exit code stays 0 with another task or 1 alone
newsb unread; dep 02_Tasks/P/Dep_A.md done; dependent 'depends_on: [Dep_A]'; chmod 000 "$SB/02_Tasks/P/Dep_A.md"
if [ -r "$SB/02_Tasks/P/Dep_A.md" ]; then ok "skip unreadable (running as a user that can read chmod 000; not testable)"; else
  skipped "unreadable dependency alone"
  task 02_Tasks/P/Plain.md todo low; board T Plain; fetch; eq "unreadable dep: next eligible returned" "$OUT" "Plain"; eq "  rc 0" "$RC" 0
fi
chmod 644 "$SB/02_Tasks/P/Dep_A.md"

# tasks in Doing/Done columns with depends_on are not considered at all
newsb cols; dep 02_Tasks/P/Dep_A.md done
dependent 'depends_on: [Dep_A]'
printf '# B\n\n## In Progress\n- [[T]]\n\n## Todo\n' > "$SB/B.md"; fetch; eq "dependent outside Todo column ignored" "$RC" 1

# depends_on outside the first frontmatter block is ignored
newsb body; dep 02_Tasks/P/Dep_A.md todo
printf -- '---\nstatus: todo\npriority: high\ntype: task\n---\n\ndepends_on: [Dep_A]\n' > "$SB/02_Tasks/P/T.md"; returned "depends_on in the body is not a dependency"
# depends_on in a second --- block is ignored
printf -- '---\nstatus: todo\npriority: high\ntype: task\n---\n\n---\ndepends_on: [Dep_A]\n---\n' > "$SB/02_Tasks/P/T.md"; returned "depends_on in a later block is not a dependency"

# CRLF files: the pre-existing yaml_field never matches '---\r', so a CRLF task is never fetched, with or without
# depends_on, before and after the change. The new code must not change that (no crash, same rc).
newsb crlf; newsb crlfred red
for s in "$TMP/crlf" "$TMP/crlfred"; do
  SB="$s"; dep 02_Tasks/P/Dep_A.md done
  printf -- '---\r\nstatus: todo\r\npriority: high\r\ntype: task\r\ndepends_on: [Dep_A]\r\n---\r\n' > "$SB/02_Tasks/P/T.md"
  board T; fetch "$SB"; eq "CRLF task ($(basename "$s")): rc matches pre-change behaviour (1)" "$RC" 1
done

# set -e safety: a dependency file with a binary/odd frontmatter does not abort fetch
newsb odd; printf '\000\001\002' > "$SB/02_Tasks/P/Dep_A.md"; dependent 'depends_on: [Dep_A]'; skipped "binary dependency file"
task 02_Tasks/P/Plain.md todo low; board T Plain; fetch; eq "binary dep: fetch continues to next task" "$OUT" "Plain"

# other tasks on the board are unaffected by an unresolved sibling
newsb indep; task 02_Tasks/P/U1.md todo high 'depends_on: [Ghost]'; task 02_Tasks/P/U2.md todo medium; task 02_Tasks/P/U3.md todo medium
board U1 U2 U3; fetch; eq "unmet top task skipped, next by order returned" "$OUT" "U2"
# epic type is still excluded even when deps are met
newsb ep; dep 02_Tasks/P/Dep_A.md done; task 02_Tasks/P/E.md todo high 'depends_on: [Dep_A]'; sed -i '' 's/^type: task/type: epic/' "$SB/02_Tasks/P/E.md"
board E; fetch; eq "epic with met deps still not returned" "$RC" 1
finish
