#!/usr/bin/env bash
# Runs every Git_Flow_A_Mandatory_Epic_Field acceptance test (hermetic; ACC_SKIP_GATEWAY=1 is set by _lib.sh).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
rc=0
for t in "$HERE"/test_*.sh; do
  if bash "$t" >/dev/null 2>"$HERE/.last_err"; then echo "PASS $(basename "$t")"; else echo "FAIL $(basename "$t")"; cat "$HERE/.last_err"; rc=1; fi
done
rm -f "$HERE/.last_err"
exit $rc
