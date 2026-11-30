#!/usr/bin/env bash
# Shared setup for Git_Flow_B_Integration_Branch_Landing acceptance tests. Sandbox repos under mktemp only;
# the live repository is never written. ACC_SKIP_GATEWAY=1: no gateway or suite loop runs here.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR FAKE_GIT_FAIL_MATCH
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
FAILED=0
fail() { echo "FAIL: $1" >&2; FAILED=1; }
pass() { echo "ok: $1"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected [$3] got [$2])"; fi; }
has() { if printf '%s' "$2" | grep -Fq -- "$3"; then pass "$1"; else fail "$1 (missing [$3] in [$2])"; fi; }
hasnt() { if printf '%s' "$2" | grep -Fq -- "$3"; then fail "$1 (unexpected [$3])"; else pass "$1"; fi; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

REAL_GIT="$(command -v git)"; REAL_JQ="$(command -v jq)"
mkdir -p "$TMP/bin" "$TMP/fake"
export GIT_CALLS="$TMP/git_calls.log"; : > "$GIT_CALLS"
export FAKE_MARK="$TMP/fail_fired"
cat > "$TMP/bin/git" <<G
#!/bin/bash
printf '%s\\n' "\$*" >> "\${GIT_CALLS:-/dev/null}"
if [ -n "\${FAKE_GIT_FAIL_MATCH:-}" ] && [ ! -e "\$FAKE_MARK" ]; then
  case "\$*" in *\$FAKE_GIT_FAIL_MATCH*) : > "\$FAKE_MARK"; echo "fatal: simulated failure" >&2; exit 128;; esac
fi
exec "$REAL_GIT" "\$@"
G
chmod +x "$TMP/bin/git"; ln -s "$REAL_JQ" "$TMP/bin/jq"
cat > "$TMP/fake/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
exit 0
G
chmod +x "$TMP/fake/gh"
export GH_LOG="$TMP/gh.log"; : > "$GH_LOG"
export PATH="$TMP/fake:$TMP/bin:/usr/bin:/bin:/usr/sbin:/sbin"

V="$TMP/vault"; S="$V/.scripts"
mkdir -p "$S" "$V/04_Logs/Telemetry" "$V/02_Tasks/P"
cp "$VAULT"/.scripts/{commit_task,integrate_task,migrate_run_chain,audit_run_chains,lib_section,lib_epic,lib_git_flow,persona_check,emit_telemetry}.sh "$S/"
printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$V/.session_state.json"

# mk_task <Name> <file> [epic]; epic defaults to none
mk_task() {
  printf -- '---\nproject: [[P]]\nepic: %s\nstatus: in_progress\ntype: task\n---\n# Task: %s\n\n## 📐 Spec\n<!-- write_task_section section=spec -->\n\n## Spec: %s\n\n### Files touched\n- [EDIT] `%s`\n\n## ✅ Validator Report\n' "${3:-none}" "$1" "$1" "$2" > "$V/02_Tasks/P/$1.md"
}
EPIC_SB='[[Epic - Sandbox]]'
mk_task T_Epic x.txt "$EPIC_SB"; mk_task T_Epic2 x.txt "$EPIC_SB"; mk_task T_Epic3 x.txt "$EPIC_SB"
mk_task T_Other y.txt '[[Epic - Other]]'
mk_task T_None z.txt none; mk_task T_None2 z.txt none

# mk_repo <dir> [bare]: main with x/y/z.txt; origin pushed when bare given
mk_repo() {
  mkdir -p "$1"; git init -q -b main "$1"
  git -C "$1" config user.name T; git -C "$1" config user.email t@e.com
  for f in x y z; do printf '%s0\n' $f > "$1/$f.txt"; done
  git -C "$1" add -A; git -C "$1" commit -q -m init
  if [ -n "${2:-}" ]; then
    git init -q --bare -b main "$2"
    printf '#!/bin/sh\n: > "%s/pre_push_fired"\nexit 0\n' "$TMP" > "$2/hooks/pre-receive"; chmod +x "$2/hooks/pre-receive"
    git -C "$1" remote add origin "$2"; git -C "$1" push -q -u origin main; git -C "$1" remote set-head origin main
  fi
}
# add_staging <repo> [push]: staging branch with one commit, leaves HEAD on staging
add_staging() {
  git -C "$1" switch -q -c staging; printf 's\n' > "$1/stg.txt"; git -C "$1" add stg.txt; git -C "$1" commit -q -m stg
  [ -n "${2:-}" ] && git -C "$1" push -q -u origin staging
  return 0
}
ct() { local r="$1" t="$2"; shift 2
  (cd "$r" && /bin/bash "$S/commit_task.sh" --task-path "$V/02_Tasks/P/$t.md" --source-persona Executioner "$@") >"$TMP/o" 2>"$TMP/e"
  RC=$?; OUT="$(cat "$TMP/o")"; ERR="$(cat "$TMP/e")"; }
it() { local r="$1" t="$2"; shift 2
  (cd "$r" && /bin/bash "$S/integrate_task.sh" --task-path "$V/02_Tasks/P/$t.md" --source-persona Executioner "$@") >"$TMP/o" 2>"$TMP/e"
  RC=$?; OUT="$(cat "$TMP/o")"; ERR="$(cat "$TMP/e")"; }
rp() { git -C "$1" rev-parse --verify -q "$2" 2>/dev/null; }
hb() { git -C "$1" symbolic-ref --short HEAD 2>/dev/null; }
dirty() { printf 'w%s\n' "$RANDOM" >> "$1/$2"; }
nparents() { git -C "$1" rev-list --parents -n1 "$2" | awk '{print NF-1}'; }
refs() { git -C "$1" for-each-ref --format='%(refname) %(objectname)'; }
snap() { { refs "$1"; git -C "$1" symbolic-ref HEAD 2>/dev/null; git -C "$1" status --porcelain; git -C "$1" diff HEAD | shasum; } | shasum | cut -d' ' -f1; }
line() { printf '%s\n' "$OUT" | sed -n "${1}p"; }
