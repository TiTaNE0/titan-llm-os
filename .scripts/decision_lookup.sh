#!/usr/bin/env bash
# decision_lookup.sh
#
# Decision-memory read atom. Prints at most 5 entry lines, newest first, whose text
# contains --query as a case-insensitive PLAIN substring (no regex), searched in
# 04_Logs/Decisions/<project>.md and then 04_Logs/Decisions/_global.md.
#
# Contract: Tool_Registry.md § decision_lookup (registration deferred to
#           [[Graduate_Autonomy_v2_1_Kernel]] — no Brain file is edited here).
# Read-only: no file creation, no writes of any kind.
# Persona Gate: any.
# Telemetry: none (Composition Rule 4).
#
# Exit codes:
#   0  1..5 lines printed
#   1  no match (stdout empty), including when neither file exists
#   3  missing/empty/unknown flag or invalid project name (E3)

set -uo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") --project <name> --query <text>

Prints up to 5 matching entry lines, newest first (project file, then _global.md).
The query is matched as a case-insensitive plain substring.

Exit codes:
  0  matches printed
  1  no match
  3  missing/invalid args (E3)
EOF
}

PROJECT=""
QUERY=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --project|--query)
      if [[ $# -lt 2 ]]; then echo "E3: missing value for $1" >&2; exit 3; fi
      if [[ "$1" == "--project" ]]; then PROJECT="$2"; else QUERY="$2"; fi
      shift 2 ;;
    *) echo "E3: unknown arg: $1" >&2; usage >&2; exit 3 ;;
  esac
done

if [[ -z "$PROJECT" ]]; then echo "E3: missing required arg --project" >&2; usage >&2; exit 3; fi
if [[ -z "$QUERY" ]]; then echo "E3: missing required arg --query" >&2; usage >&2; exit 3; fi

case "$PROJECT" in
  ''|_*|.*|*[!A-Za-z0-9._-]*)
    echo "E3: invalid --project '$PROJECT' (A-Za-z0-9._- only, not starting with _ or .)" >&2
    exit 3 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"
DIR="$VAULT_DIR/04_Logs/Decisions"

FILES=()
for f in "$DIR/$PROJECT.md" "$DIR/_global.md"; do
  if [[ -f "$f" && -r "$f" ]]; then FILES+=("$f"); fi
done
if [[ ${#FILES[@]} -eq 0 ]]; then exit 1; fi

TAB="$(printf '\t')"

# Query goes through ENVIRON, not -v, because -v rewrites backslash escapes.
OUT="$(Q="$QUERY" awk -v tab="$TAB" '
  BEGIN { q = tolower(ENVIRON["Q"]) }
  /^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z [|] / {
    if (index(tolower($0), q) > 0) { n++; print substr($0, 3, 20) tab n tab $0 }
  }
' "${FILES[@]}" | sort -t "$TAB" -k1,1r -k2,2nr | head -n 5 | cut -f3-)"

if [[ -z "$OUT" ]]; then exit 1; fi
printf '%s\n' "$OUT"
exit 0
