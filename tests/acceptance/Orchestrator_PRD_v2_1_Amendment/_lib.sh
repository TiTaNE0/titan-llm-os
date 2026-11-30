#!/usr/bin/env bash
# Shared helpers for Orchestrator_PRD_v2_1_Amendment acceptance tests. Read-only on the vault: the PRD is
# only read; every RED control mutates a mktemp copy. No gateway or suite loop runs here except the one
# explicit gateway-wiring test, which is behind ACC_SKIP_GATEWAY=1.
set -uo pipefail
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
PRD="$VAULT/00_Inbox/Orchestrator_PRD_v2.md"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
FAILED=0; QUIET=0; CHK=0
ok()  { [ "$QUIET" = 1 ] || echo "ok: $1"; }
bad() { if [ "$QUIET" = 1 ]; then CHK=$((CHK + 1)); else echo "FAIL: $1" >&2; FAILED=1; fi; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

# re/nre: case-sensitive ERE present/absent in text. rei/nrei: case-insensitive.
re()   { if printf '%s\n' "$2" | grep -Eq  -- "$3"; then ok "$1"; else bad "$1 (missing /$3/)"; fi; }
nre()  { if printf '%s\n' "$2" | grep -Eq  -- "$3"; then bad "$1 (unexpected /$3/)"; else ok "$1"; fi; }
rei()  { if printf '%s\n' "$2" | grep -Eiq -- "$3"; then ok "$1"; else bad "$1 (missing /$3/)"; fi; }
nrei() { if printf '%s\n' "$2" | grep -Eiq -- "$3"; then bad "$1 (unexpected /$3/)"; else ok "$1"; fi; }
nonempty() { if [ -n "$2" ]; then ok "$1 is non-empty"; else bad "$1 is non-empty"; fi; }

# sec <file> <heading-ERE>: the section from the first matching heading to the next heading of the same
# or a higher level (fence-aware).
sec() {
  awk -v re="$2" '
    function lvl(s,  n) { n = 0; while (substr(s, n + 1, 1) == "#") n++; return n }
    /^[ \t]*```/ { fence = !fence }
    on && !fence && /^#+ / && lvl($0) <= L { exit }
    !on && !fence && /^#+ / && $0 ~ re { on = 1; L = lvl($0) }
    on' "$1"
}
# pos <text> <ERE>: first line number (case-insensitive) or empty.
pos() { printf '%s\n' "$1" | grep -nEi -m1 -- "$2" | cut -d: -f1; }
# lines <text> <from> <to>
lines() { printf '%s\n' "$1" | sed -n "${2},${3}p"; }

# red <label> <fn> <file>: fn must report at least one failed check on the (mutated) file.
red() {
  QUIET=1; CHK=0; "$2" "$3"; local n=$CHK; QUIET=0
  if [ "$n" -gt 0 ]; then echo "ok: RED $1 (fails $n check(s))"; else bad "RED $1 is not detected"; fi
}
# mut <name> <sed-expression> [file]: mutated copy under $TMP, prints its path.
mut() { sed -E -e "$2" "${3:-$PRD}" > "$TMP/$1"; echo "$TMP/$1"; }

[ -f "$PRD" ] || { echo "FAIL: PRD missing at $PRD" >&2; exit 1; }
