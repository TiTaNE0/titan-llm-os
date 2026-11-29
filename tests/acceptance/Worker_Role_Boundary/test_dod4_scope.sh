#!/usr/bin/env bash
# DoD 4: nothing under 03_Brain / 01_Projects changed; no script references the kit repo.
. "$(dirname "$0")/_lib.sh"
eq "03_Brain and 01_Projects clean" "$(git -C "$VAULT" status --porcelain -- 03_Brain 01_Projects)" ""
for f in run_gateway commit_task integrate_task populate_summary set_task_status archive_file; do
  grep -q 'claude-agent-kit' "$VAULT/.scripts/$f.sh" && fail "$f references kit repo" || pass "$f has no kit reference"
done
finish
