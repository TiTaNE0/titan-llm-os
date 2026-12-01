#!/usr/bin/env bash
# quick_lane_guard.sh
#
# Deterministic diff-guard of the /execute_task quick lane. `snapshot` records the repo state
# before the single quick-lane builder runs; `check` decides afterwards whether the change is
# small and safe enough to stay in the quick lane. A failed guard means "promote to the full
# chain", never a human escalation.
#
# This script is the single production source of the quick-lane limits (the two constants
# below). Runbooks print them from `snapshot` output and never repeat the numbers.
#
# Usage:
#   quick_lane_guard.sh snapshot --state <file> [--repo <dir>]
#   quick_lane_guard.sh check --state <file> [--report <file>] [--max-files <n>] [--max-lines <n>]
#
# snapshot: writes the state file atomically (REPO, BASE=HEAD sha, one PRE line per path that
#   was already dirty or untracked, with its blob hash). Stdout: QL_SNAPSHOT=, QL_MAX_FILES=,
#   QL_MAX_LINES=.
# check: changed set = (git diff BASE, covering committed, staged and unstaged changes) plus
#   untracked files, minus snapshot paths whose content did not change since the snapshot.
#   Rules (all evaluated, each failure prints QL_REASON=<code>: <detail>): empty, file_count,
#   manifest, migration, schema, binary, size, path. Stdout ends with GUARD=pass or GUARD=fail.
#   On pass with --report, a quick-lane record is written atomically (it carries a Files touched
#   list for /close_task); on fail the report file is removed.
#
# Read-only on the repo, no telemetry, any persona.
#
# Exit codes:
#   0  guard pass (check) / snapshot written
#   2  usage, state or git error (E2: <reason> on stderr)
#   3  guard fail (check)

set -uo pipefail

QL_DEFAULT_MAX_FILES=2
QL_DEFAULT_MAX_LINES=50

die2() { echo "E2: $1" >&2; exit 2; }

usage() {
  cat <<EOF
Usage:
  $(basename "$0") snapshot --state <file> [--repo <dir>]
  $(basename "$0") check --state <file> [--report <file>] [--max-files <n>] [--max-lines <n>]
EOF
}

is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# Atomic write of stdin to $1 (temp file beside the target, then mv).
atomic_write() {
  local dest="$1" tmp
  tmp="$(mktemp "$dest.XXXXXX")" || return 1
  if cat > "$tmp" && mv "$tmp" "$dest"; then return 0; fi
  rm -f "$tmp"; return 1
}

blob_state() { # repo path -> blob hash, "deleted" or "other"
  local repo="$1" p="$2"
  if [ -f "$repo/$p" ] || [ -L "$repo/$p" ]; then
    git -C "$repo" hash-object -- "$p" 2>/dev/null || echo other
  elif [ -e "$repo/$p" ]; then echo other
  else echo deleted
  fi
}

cmd_snapshot() {
  local state="" repo=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --state) [ $# -ge 2 ] || { usage >&2; die2 "--state needs a value"; }; state="$2"; shift 2 ;;
      --repo)  [ $# -ge 2 ] || { usage >&2; die2 "--repo needs a value"; }; repo="$2"; shift 2 ;;
      *) usage >&2; die2 "unknown arg: $1" ;;
    esac
  done
  [ -n "$state" ] || { usage >&2; die2 "--state required"; }
  local top
  if [ -n "$repo" ]; then top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || die2 "not a git work tree: $repo"
  else top="$(git rev-parse --show-toplevel 2>/dev/null)" || die2 "not a git work tree"
  fi
  local base
  base="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" || die2 "HEAD is unborn in $top"

  local body rec p
  body="REPO=$top
BASE=$base
"
  while IFS= read -r -d '' rec; do
    p="${rec:3}"
    case "$p" in *$'\n'*|*$'\t'*) continue ;; esac
    body="${body}PRE	$(blob_state "$top" "$p")	$p
"
  done < <(git -C "$top" status --porcelain=v1 -z --untracked-files=all --no-renames 2>/dev/null)

  printf '%s' "$body" | atomic_write "$state" || die2 "cannot write state file $state"
  echo "QL_SNAPSHOT=$state"
  echo "QL_MAX_FILES=$QL_DEFAULT_MAX_FILES"
  echo "QL_MAX_LINES=$QL_DEFAULT_MAX_LINES"
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

is_manifest() { # basename
  case "$1" in
    package.json|package-lock.json|npm-shrinkwrap.json|yarn.lock|pnpm-lock.yaml|pnpm-workspace.yaml|bun.lock|bun.lockb|deno.json|deno.lock) return 0 ;;
    requirements*.txt|constraints*.txt|Pipfile|Pipfile.lock|pyproject.toml|poetry.lock|uv.lock|setup.py|setup.cfg|environment.yml) return 0 ;;
    go.mod|go.sum|go.work|go.work.sum|Cargo.toml|Cargo.lock|Gemfile|Gemfile.lock|*.gemspec|composer.json|composer.lock) return 0 ;;
    pom.xml|build.gradle|build.gradle.kts|settings.gradle|settings.gradle.kts|gradle.lockfile|libs.versions.toml) return 0 ;;
    *.csproj|*.fsproj|packages.config|packages.lock.json|Directory.Packages.props|Package.swift|Package.resolved) return 0 ;;
    Podfile|Podfile.lock|Cartfile|Cartfile.resolved|pubspec.yaml|pubspec.lock|mix.exs|mix.lock|rebar.config|rebar.lock) return 0 ;;
    *.cabal|cabal.project|stack.yaml|flake.nix|flake.lock|vcpkg.json|conanfile.txt|conanfile.py|renv.lock|build.sbt|project.clj|deps.edn) return 0 ;;
  esac
  return 1
}

# Echo each directory component of a path, lowercased, one per line.
dir_components() {
  local d
  d="$(dirname "$1")"
  [ "$d" = "." ] && return 0
  lower "$d" | tr '/' '\n'
}

is_migration() { # path
  local lb c
  lb="$(lower "$(basename "$1")")"
  case "$lb" in *.sql) return 0 ;; esac
  while IFS= read -r c; do
    case "$c" in migrations|migration|migrate|alembic|flyway|liquibase) return 0 ;; esac
  done <<EOF
$(dir_components "$1")
EOF
  return 1
}

is_schema() { # path
  local lb c
  lb="$(lower "$(basename "$1")")"
  case "$lb" in
    schema.prisma|schema.rb|structure.sql|*.graphql|*.graphqls|*.gql|*.proto|*.avsc|*.xsd) return 0 ;;
    openapi.yaml|openapi.yml|openapi.json|swagger.yaml|swagger.yml|swagger.json) return 0 ;;
  esac
  while IFS= read -r c; do
    case "$c" in schema|schemas|prisma) return 0 ;; esac
  done <<EOF
$(dir_components "$1")
EOF
  return 1
}

# Added plus deleted lines for one path against BASE; prints "-" for a binary file.
path_lines() { # repo base path tag
  local repo="$1" base="$2" p="$3" tag="$4" out a d
  out="$(git --literal-pathspecs -C "$repo" diff --numstat --no-renames "$base" -- "$p" 2>/dev/null | head -n 1)"
  if [ -z "$out" ] && [ "$tag" = NEW ] && [ -f "$repo/$p" ]; then
    out="$(git -C "$repo" diff --no-index --numstat /dev/null "$p" 2>/dev/null | head -n 1)"
  fi
  [ -n "$out" ] || { echo 0; return 0; }
  a="$(printf '%s' "$out" | cut -f1)"
  d="$(printf '%s' "$out" | cut -f2)"
  if [ "$a" = "-" ] || [ "$d" = "-" ]; then echo "-"; return 0; fi
  echo $((a + d))
}

pre_hash() { # state path -> recorded blob hash, empty when the path was not dirty at snapshot
  P="$2" awk -F'\t' '$1 == "PRE" && $3 == ENVIRON["P"] { print $2; exit }' "$1"
}

cmd_check() {
  local state="" report="" max_files="$QL_DEFAULT_MAX_FILES" max_lines="$QL_DEFAULT_MAX_LINES"
  while [ $# -gt 0 ]; do
    case "$1" in
      --state)     [ $# -ge 2 ] || { usage >&2; die2 "--state needs a value"; }; state="$2"; shift 2 ;;
      --report)    [ $# -ge 2 ] || { usage >&2; die2 "--report needs a value"; }; report="$2"; shift 2 ;;
      --max-files) [ $# -ge 2 ] || { usage >&2; die2 "--max-files needs a value"; }; max_files="$2"; shift 2 ;;
      --max-lines) [ $# -ge 2 ] || { usage >&2; die2 "--max-lines needs a value"; }; max_lines="$2"; shift 2 ;;
      *) usage >&2; die2 "unknown arg: $1" ;;
    esac
  done
  [ -n "$state" ] || { usage >&2; die2 "--state required"; }
  [ -f "$state" ] || die2 "state file not found: $state"
  is_uint "$max_files" || die2 "--max-files must be a non-negative integer"
  is_uint "$max_lines" || die2 "--max-lines must be a non-negative integer"

  local repo base
  repo="$(sed -n 's/^REPO=//p' "$state" | head -n 1)"
  base="$(sed -n 's/^BASE=//p' "$state" | head -n 1)"
  [ -n "$repo" ] && [ -n "$base" ] || die2 "state file is missing REPO or BASE"
  [ -d "$repo" ] || die2 "repo not found: $repo"
  git -C "$repo" rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || die2 "BASE $base is not reachable in $repo"

  local list rec
  list="$(mktemp)" || die2 "mktemp failed"
  trap 'rm -f "$list" "$list.sorted"' EXIT
  local badpath=0
  while IFS= read -r -d '' rec; do
    case "$rec" in
      *$'\n'*|*'`'*) badpath=1; rec="$(printf '%s' "$rec" | tr '\n`' "?'")" ;;
    esac
    printf '%s\n' "$rec" >> "$list"
  done < <(git -C "$repo" diff --name-only --no-renames -z "$base" 2>/dev/null; git -C "$repo" ls-files --others --exclude-standard -z 2>/dev/null)
  LC_ALL=C sort -u "$list" > "$list.sorted"

  local entries="" reasons="" nfiles=0 nlines=0 anybinary="" p tag n pre cur
  local manifest_hits="" migration_hits="" schema_hits=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    pre="$(pre_hash "$state" "$p")"
    if [ -n "$pre" ]; then
      cur="$(blob_state "$repo" "$p")"
      [ "$cur" = "$pre" ] && continue
    fi
    if ! git -C "$repo" cat-file -e "$base:$p" 2>/dev/null; then tag=NEW
    elif [ ! -e "$repo/$p" ] && [ ! -L "$repo/$p" ]; then tag=DELETE
    else tag=EDIT
    fi
    nfiles=$((nfiles + 1))
    entries="${entries}QL_ENTRY=- [$tag] \`$p\`
"
    n="$(path_lines "$repo" "$base" "$p" "$tag")"
    if [ "$n" = "-" ]; then anybinary="${anybinary}${anybinary:+, }$p"; else nlines=$((nlines + n)); fi
    is_manifest "$(basename "$p")" && manifest_hits="${manifest_hits}${manifest_hits:+, }$p"
    is_migration "$p" && migration_hits="${migration_hits}${migration_hits:+, }$p"
    is_schema "$p" && schema_hits="${schema_hits}${schema_hits:+, }$p"
  done < "$list.sorted"

  add_reason() { reasons="${reasons}QL_REASON=$1: $2
"; }
  [ "$nfiles" -eq 0 ] && add_reason empty "no changed files since the snapshot"
  [ "$nfiles" -gt "$max_files" ] && add_reason file_count "$nfiles files changed, max $max_files"
  [ -n "$manifest_hits" ] && add_reason manifest "dependency manifest or lockfile: $manifest_hits"
  [ -n "$migration_hits" ] && add_reason migration "migration path: $migration_hits"
  [ -n "$schema_hits" ] && add_reason schema "schema path: $schema_hits"
  [ -n "$anybinary" ] && add_reason binary "binary change: $anybinary"
  [ "$nlines" -gt "$max_lines" ] && add_reason size "$nlines changed lines, max $max_lines"
  [ "$badpath" -eq 1 ] && add_reason path "a changed path contains a newline or a backtick"

  echo "QL_FILES=$nfiles"
  echo "QL_LINES=$nlines"
  printf '%s' "$entries"
  printf '%s' "$reasons"

  if [ -n "$reasons" ]; then
    [ -n "$report" ] && rm -f "$report"
    echo "GUARD=fail"
    exit 3
  fi

  if [ -n "$report" ]; then
    {
      echo '**Quick lane record** (no planner, pm-reviewer, test-verifier or validator ran)'
      echo 'VERDICT: n/a (quick lane)'
      echo 'guard: PASS'
      echo "files: $nfiles (max $max_files)"
      echo "lines: $nlines (max $max_lines)"
      echo "base: $base"
      echo
      echo '### Files touched'
      printf '%s' "$entries" | sed 's/^QL_ENTRY=//'
    } | atomic_write "$report" || die2 "cannot write report file $report"
  fi
  echo "GUARD=pass"
  exit 0
}

[ $# -ge 1 ] || { usage >&2; exit 2; }
sub="$1"; shift
case "$sub" in
  snapshot) cmd_snapshot "$@" ;;
  check)    cmd_check "$@" ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; die2 "unknown subcommand: $sub" ;;
esac
