#!/usr/bin/env bash
# DoD 3: stale_lock_scan.sh --host-project lets the tick skip orphans of other projects; default unchanged.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
mkvault n; V="$MV"; mkvault o; OV="$MV"; ref_script "$OV" stale_lock_scan.sh
for v in "$V" "$OV"; do
  mkdir -p "$v/02_Tasks/P" "$v/02_Tasks/Q"
  printf -- '---\nstatus: in_progress\norchestrator_run_id: run-DEAD\n---\n# d\n' > "$v/02_Tasks/P/Dead One.md"
  printf -- '---\nstatus: in_progress\norchestrator_run_id: run-LIVE\n---\n# l\n' > "$v/02_Tasks/P/Live One.md"
  printf -- '---\nstatus: in_progress\ntype: epic\norchestrator_run_id: run-DEAD\n---\n# e\n' > "$v/02_Tasks/P/Epic.md"
  printf -- '---\nstatus: todo\norchestrator_run_id: run-DEAD\n---\n# t\n' > "$v/02_Tasks/P/Todo.md"
  printf -- '---\nstatus: in_progress\n---\n# h\n' > "$v/02_Tasks/P/Human.md"
  printf -- '---\nstatus: in_progress\norchestrator_run_id: run-DEAD\n---\n# d\n' > "$v/02_Tasks/Q/Other Dead.md"
done
scan() { local v="$1"; shift; /bin/bash "$v/.scripts/stale_lock_scan.sh" "$@"; }

base="$(scan "$V" --project P --live-run-id run-LIVE 2>&1)"
eq "baseline lists exactly the dead-run orphan" "$base" "Dead One"
eq "new atom without the flag equals the pre-change atom" "$base" "$(scan "$OV" --project P --live-run-id run-LIVE 2>&1)"
eq "other project without the flag equals the pre-change atom" "$(scan "$V" --project Q --live-run-id run-LIVE 2>&1)" "$(scan "$OV" --project Q --live-run-id run-LIVE 2>&1)"
eq "other project without the flag still lists its orphan" "$(scan "$V" --project Q --live-run-id run-LIVE 2>&1)" "Other Dead"

echo "-- host project keeps its orphans"
eq "--host-project P with --project P prints the same orphans" "$(scan "$V" --project P --live-run-id run-LIVE --host-project P 2>&1)" "$base"

echo "-- other projects are skipped"
out="$(scan "$V" --project Q --live-run-id run-LIVE --host-project P 2>"$TMP/e")"; rc=$?
eq "exit 0" "$rc" 0
eq "empty stdout" "$out" ""
eq "empty stderr" "$(cat "$TMP/e")" ""
out="$(scan "$V" --project P --live-run-id run-LIVE --host-project Other 2>"$TMP/e")"; rc=$?
eq "P with host Other: exit 0" "$rc" 0; eq "P with host Other: empty stdout" "$out" ""; eq "P with host Other: empty stderr" "$(cat "$TMP/e")" ""
eq "exact string compare, not prefix" "$(scan "$V" --project P --live-run-id run-LIVE --host-project PP 2>&1)" ""
eq "exact string compare, case sensitive" "$(scan "$V" --project P --live-run-id run-LIVE --host-project p 2>&1)" ""
out="$(scan "$V" --project Missing --live-run-id run-LIVE --host-project Other 2>&1)"; rc=$?
eq "missing tasks dir for a non-host project: exit 0" "$rc" 0
eq "missing tasks dir for a non-host project: no output" "$out" ""
scan "$V" --project Missing --live-run-id run-LIVE >/dev/null 2>&1; eq "same call without the flag still exits 2" "$?" 2
scan "$V" --project Missing --live-run-id run-LIVE --host-project Missing >/dev/null 2>&1; eq "host equal to project with missing dir still exits 2" "$?" 2
eq "flag order does not matter" "$(scan "$V" --host-project P --project Q --live-run-id run-LIVE 2>&1)" ""

echo "-- empty flag value behaves as absent"
eq "--host-project '' prints the same output as no flag" "$(scan "$V" --project Q --live-run-id run-LIVE --host-project '' 2>&1)" "Other Dead"

echo "-- --route is unaffected"
RQ="$TMP/route.md"; printf '## Open\n' > "$RQ"
for args in "--project P --live-run-id run-LIVE" "--project Q --live-run-id run-LIVE"; do
  a="$(scan "$V" $args --route --queue-file "$RQ" 2>&1)"; b="$(scan "$V" $args --route --queue-file "$RQ" --host-project Other 2>&1)"; c="$(scan "$OV" $args --route --queue-file "$RQ" 2>&1)"
  eq "--route with --host-project Other equals plain --route ($args)" "$b" "$a"
  eq "--route equals pre-change ($args)" "$a" "$c"
done

echo "-- still read-only"
before="$(cd "$V" && find . -type f -not -path './tel/*' -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum)"
scan "$V" --project P --live-run-id run-LIVE --host-project P >/dev/null 2>&1; scan "$V" --project Q --live-run-id run-LIVE --host-project P >/dev/null 2>&1
eq "no file written under the vault" "$(cd "$V" && find . -type f -not -path './tel/*' -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum)" "$before"

echo "-- RED control"
scan "$OV" --project Q --live-run-id run-LIVE --host-project P >/dev/null 2>&1; eq "pre-change atom rejects --host-project (exit 2)" "$?" 2
has "usage lists the flag" "$(scan "$V" --help 2>&1)" "--host-project"
finish
