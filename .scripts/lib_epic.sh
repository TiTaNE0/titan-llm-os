#!/usr/bin/env bash
# lib_epic.sh - epic field parsing, normalisation and open-epic resolution (Git flow rule 2).
# Sourced by create_task.sh, task_contract_check.sh, backfill_epic_field.sh, lib_git_flow.sh
# (and through it commit_task.sh, integrate_task.sh, migrate_run_chain.sh, audit_run_chains.sh). No side effects.
# One matching rule lives here so the creator, the guard and the backfill cannot drift apart.
# bash 3.2 compatible (awk and grep only). Tool_Registry registration deferred to /graduate.

# fm_field <file> <key>: frontmatter scalar, trailing ' #comment' stripped, trimmed.
# Returns 1 when the key or the frontmatter block is absent.
fm_field() {
  awk -v key="$2" '
    NR == 1 { if ($0 != "---") exit 1; next }
    /^---[ \t]*$/ { exit }
    index($0, key ":") == 1 {
      v = substr($0, length(key) + 2)
      sub(/[ \t]+#.*$/, "", v)
      sub(/^[ \t]+/, "", v); sub(/[ \t\r]+$/, "", v)
      print v; found = 1; exit
    }
    END { exit found ? 0 : 1 }
  ' "$1"
}

# epic_raw <file>: trimmed value after 'epic:' in the first frontmatter block.
# 0 = key present (value may be empty), 1 = key or frontmatter absent.
epic_raw() {
  awk '
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") exit 1; next }
    /^---[ \t]*$/ { exit }
    /^epic:/ {
      v = substr($0, 7)
      sub(/^[ \t]+/, "", v); sub(/[ \t\r]+$/, "", v)
      print v; found = 1; exit
    }
    END { exit found ? 0 : 1 }
  ' "$1"
}

_epic_trim() {
  local v="$1"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  printf '%s' "$v"
}

# epic_norm <raw>: trim; strip one pair of quotes; strip [[ ]]; drop |alias; trim.
epic_norm() {
  local v
  v="$(_epic_trim "$1")"
  case "$v" in
    \"*\") v="${v#\"}"; v="${v%\"}" ;;
    \'*\') v="${v#\'}"; v="${v%\'}" ;;
  esac
  v="$(_epic_trim "$v")"
  case "$v" in
    '[['*']]') v="${v#\[\[}"; v="${v%\]\]}" ;;
  esac
  v="${v%%|*}"
  _epic_trim "$v"
}

# epic_check <dir> <normalised>: 0 none or open epic sibling; 1 file absent;
# 2 exists but not type: epic; 4 empty, contains '/', or the {{epic}} placeholder.
epic_check() {
  local dir="$1" name="$2" t
  if [[ -z "$name" || "$name" == */* || "$name" == "{{epic}}" ]]; then return 4; fi
  [[ "$name" == "none" ]] && return 0
  [[ -f "$dir/$name.md" ]] || return 1
  t="$(fm_field "$dir/$name.md" type 2>/dev/null || true)"
  [[ "$t" == "epic" ]] && return 0
  return 2
}

# epic_slug <normalised epic name>: branch slug, 0; empty result prints nothing, returns 1.
# Lowercase ASCII; a leading `epic` token plus its separators (space - _ : .) is dropped
# when something remains; every run outside [a-z0-9] becomes one '-'; ends trimmed.
# Names differing only in case or punctuation share a slug (so share an epic branch).
epic_slug() {
  local v rest stripped
  v="$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z')"
  case "$v" in
    epic*)
      rest="${v#epic}"
      stripped="$rest"
      while [[ "$stripped" == [\ _:.-]* ]]; do stripped="${stripped#?}"; done
      if [[ "$stripped" != "$rest" && -n "$stripped" ]]; then v="$stripped"; fi ;;
  esac
  v="$(printf '%s' "$v" | LC_ALL=C tr -cs 'a-z0-9' '-')"
  while [[ "$v" == -* ]]; do v="${v#-}"; done
  while [[ "$v" == *- ]]; do v="${v%-}"; done
  [[ -n "$v" ]] || return 1
  printf '%s' "$v"
}
