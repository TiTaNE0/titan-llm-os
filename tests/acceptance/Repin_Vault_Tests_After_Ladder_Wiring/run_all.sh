#!/usr/bin/env bash
# Runs every Repin_Vault_Tests_After_Ladder_Wiring acceptance test.
# ACC_SKIP_GATEWAY=1 (shared) is expected from the aggregator; these tests only ever run the repinned
# suites in their own skip modes and never a full gateway or run_all.sh of another folder.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
rc=0
for t in "$HERE"/test_*.sh; do
  n="$(basename "$t")"
  if ACC_SKIP_GATEWAY=1 bash "$t" >"$HERE/.last_out" 2>&1; then echo "PASS $n"
  else echo "FAIL $n"; cat "$HERE/.last_out"; rc=1; fi
done
rm -f "$HERE/.last_out"
exit $rc
