#!/usr/bin/env bash
# Shared helpers for Deferred_Status_And_Task_Rollback acceptance tests.
# Hermetic: every scenario lives under a mktemp dir (a temp vault with copies of the scripts and a
# separate temp git repo as the "task code repo"). The live repo and live vault are only read
# (script copies, git show of the pre-change ref, git diff for 03_Brain) and never written;
# task_rollback.sh, dispatch_baseline.sh and every revert run ONLY against temp repos.
# bash 3.2 safe (run_all.sh uses /bin/bash).
set -uo pipefail
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_OPTIONAL_LOCKS=0
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
RED_REF="${ACC_RED_REF:-600ceb4887be612fe8ccc451befafb63f71001a0}"
REAL_GIT="$(command -v git)"
FAILED=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; FAILED=1; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
ne()    { if [ "$2" != "$3" ]; then ok "$1"; else bad "$1 (unexpectedly equal: '$2')"; fi; }
has()   { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1 (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1 (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }
exists()  { if [ -e "$2" ] || [ -L "$2" ]; then ok "$1"; else bad "$1 (missing $2)"; fi; }
absent()  { if [ ! -e "$2" ] && [ ! -L "$2" ]; then ok "$1"; else bad "$1 (still exists: $2)"; fi; }

[ -f "$VAULT/.scripts/task_rollback.sh" ] && [ -f "$VAULT/.scripts/dispatch_baseline.sh" ] \
  || { echo "FAIL: task_rollback.sh or dispatch_baseline.sh missing" >&2; exit 1; }

# red_script <name> <dest>: the pre-change copy of .scripts/<name>.sh (read-only git show).
red_script() {
  "$REAL_GIT" -C "$VAULT" show "$RED_REF:.scripts/$1.sh" > "$2" 2>/dev/null \
    || { bad "RED ref $RED_REF does not resolve for $1"; return 1; }
  chmod +x "$2"
}

SCRIPTS="task_rollback dispatch_baseline persona_check emit_telemetry set_task_status update_kanban fetch_next_task write_task_section lib_section lib_epic grep_section create_task"
# mkvault <dir>: temp vault with script copies, Executioner session, telemetry dir.
mkvault() {
  local s
  mkdir -p "$1/.scripts" "$1/00_Templates" "$1/01_Projects" "$1/02_Tasks/P" "$1/04_Logs/Telemetry"
  for s in $SCRIPTS; do cp "$VAULT/.scripts/$s.sh" "$1/.scripts/"; done
  cp "$VAULT/00_Templates/Task_Template.md" "$1/00_Templates/"
  chmod +x "$1/.scripts/"*.sh
  printf '# P\n' > "$1/01_Projects/P.md"
  printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$1/.session_state.json"
}

# gitc <repo> <args...>: git in a temp repo (never refreshes the index when reading).
gitc() { local r="$1"; shift; "$REAL_GIT" -C "$r" "$@"; }
# mkrepo <dir>: empty repo with local identity.
mkrepo() {
  mkdir -p "$1"; "$REAL_GIT" init -q "$1" 2>/dev/null
  gitc "$1" config user.name acc; gitc "$1" config user.email acc@example.invalid
  gitc "$1" config commit.gpgsign false
}
commit_all() { gitc "$1" add -A >/dev/null 2>&1; gitc "$1" commit -q -m "${2:-c}" >/dev/null 2>&1; }

# snap <repo> <pmdir>: everything a refusal must leave unchanged.
snap() {
  local r="$1" pm="${2:-}"
  ( cd "$r" && { find . -path ./.git -prune -o -type f -exec shasum {} + ; \
      find . -path ./.git -prune -o -type l -exec sh -c 'for f; do echo "L $f $(readlink "$f")"; done' sh {} + ; } | LC_ALL=C sort )
  echo "index $(shasum < "$r/.git/index" 2>/dev/null | cut -d' ' -f1)"
  echo "head $(gitc "$r" rev-parse HEAD)"
  echo "refs $(gitc "$r" for-each-ref | shasum | cut -d' ' -f1)"
  echo "stash [$(gitc "$r" stash list)]"
  if [ -n "$pm" ]; then echo "pm [$(ls -A "$pm" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')]"; fi
}
tsum() { shasum < "$1" | cut -d' ' -f1; }

# ---- the rollback scenario ------------------------------------------------------------------
# new_scenario <name> [nobaseline]
# Sets S V R TASK BASE_HEAD PM. Repo: .gitignore (*.log), a.txt, bin.dat, c.txt, d.txt, out.txt,
# "sp ace.txt". Before dispatch: d.txt edited, u_pre.txt untracked. Then the baseline is recorded and
# the "task" works: edits, deletes, untracked and staged new files, an ignored file, an outside file.
new_scenario() {
  S="$TMP/$1"; V="$S/vault"; R="$S/repo"; PM="$V/04_Logs/Postmortems"
  TASK="$V/02_Tasks/P/TaskX.md"
  mkvault "$V"; printf -- '---\nstatus: in_progress\n---\n# TaskX\n' > "$TASK"
  mkrepo "$R"
  printf '*.log\n' > "$R/.gitignore"
  printf 'a0\nline2\n' > "$R/a.txt"
  printf '\000\001\002BIN\377\376' > "$R/bin.dat"
  printf 'c0\n' > "$R/c.txt"
  printf 'd0\n' > "$R/d.txt"
  printf 'out0\n' > "$R/out.txt"
  printf 'sp0\n' > "$R/sp ace.txt"
  commit_all "$R" base
  BASE_HEAD="$(gitc "$R" rev-parse HEAD)"
  printf 'd-pre-dispatch\n' >> "$R/d.txt"
  printf 'u-pre\n' > "$R/u_pre.txt"
  if [ "${2:-}" != nobaseline ]; then
    (cd "$R" && "$V/.scripts/dispatch_baseline.sh" --run-id run-1 --task TaskX >"$S/bl.out" 2>"$S/bl.err") \
      || bad "scenario $1: dispatch_baseline failed: $(cat "$S/bl.err")"
  fi
  # the task's work
  printf 'a-task\n' >> "$R/a.txt"
  printf '\377\376TASKBIN\000' >> "$R/bin.dat"
  printf 'sp-task\n' >> "$R/sp ace.txt"
  printf 'out-task\n' >> "$R/out.txt"
  printf 'd-task\n' >> "$R/d.txt"
  rm "$R/c.txt"
  printf 'n\n' > "$R/n.txt"
  : > "$R/e.txt"
  mkdir -p "$R/newdir/deep"; printf 'x\n' > "$R/newdir/deep/x.txt"
  printf 's\n' > "$R/s.txt"; gitc "$R" add s.txt
  printf 'u-task\n' >> "$R/u_pre.txt"
  printf 'ignored\n' > "$R/ig.log"
  printf 'outside\n' > "$S/outside.txt"
  # byte copies for later comparison
  rm -rf "$S/pre"; mkdir -p "$S/pre"
  local f
  for f in a.txt bin.dat "sp ace.txt" out.txt d.txt n.txt e.txt s.txt u_pre.txt ig.log newdir/deep/x.txt; do
    mkdir -p "$S/pre/$(dirname "$f")"; cp "$R/$f" "$S/pre/$f"
  done
}
SCOPE_PATHS='a.txt bin.dat c.txt sp ace.txt out.txt n.txt e.txt s.txt newdir/deep/x.txt'

# rb <extra args...>: run the temp-vault task_rollback.sh in the scenario repo; sets RC OUT ERR.
rb() {
  RC=0
  (cd "$R" && "$V/.scripts/task_rollback.sh" --task-path "$TASK" --run-id run-1 --source-persona Executioner "$@") \
    >"$S/rb.out" 2>"$S/rb.err" || RC=$?
  OUT="$(cat "$S/rb.out")"; ERR="$(cat "$S/rb.err")"
}
patch_of() { printf '%s\n' "$OUT" | sed -n 's/^ROLLBACK_PATCH=//p' | head -1; }

# PATH shims (set only for single calls): a git wrapper and an rm wrapper that delegate to real binaries.
mkshims() {
  local d="$TMP/shim"; mkdir -p "$d"
  REAL_RM="$(command -v rm)"; REAL_LN="$(command -v ln)"
  cat > "$d/git" <<SH
#!/bin/bash
for a in "\$@"; do
  if [ "\$a" = checkout ] || [ "\$a" = rm ]; then
    if [ -n "\${LOG_DIR:-}" ]; then
      n=\$(ls "\$LOG_DIR" 2>/dev/null | wc -l | tr -d ' ')
      mkdir -p "\$LOG_DIR/call\$n"; ls -A "\$PMDIR" > "\$LOG_DIR/call\$n/pmls" 2>/dev/null
      for p in "\$PMDIR"/*.patch; do [ -f "\$p" ] && cp "\$p" "\$LOG_DIR/call\$n/patch"; done
      echo "git \$a" > "\$LOG_DIR/call\$n/what"
    fi
    [ "\${FAULT:-}" = checkoutfail ] && [ "\$a" = checkout ] && exit 1
  fi
done
if [ "\${FAULT:-}" = applycheck ] && [ "\$1" = apply ]; then
  for a in "\$@"; do [ "\$a" = --check ] && exit 1; done
fi
exec "$REAL_GIT" "\$@"
SH
  cat > "$d/rm" <<SH
#!/bin/bash
if [ -n "\${LOG_DIR:-}" ]; then
  for a in "\$@"; do case "\$a" in "\$REPO_ROOT"/*)
      n=\$(ls "\$LOG_DIR" 2>/dev/null | wc -l | tr -d ' ')
      mkdir -p "\$LOG_DIR/call\$n"; ls -A "\$PMDIR" > "\$LOG_DIR/call\$n/pmls" 2>/dev/null
      for p in "\$PMDIR"/*.patch; do [ -f "\$p" ] && cp "\$p" "\$LOG_DIR/call\$n/patch"; done
      echo "rm \$a" > "\$LOG_DIR/call\$n/what"; break ;; esac; done
fi
exec "$REAL_RM" "\$@"
SH
  cat > "$d/ln" <<SH
#!/bin/bash
# FAULT=collision: create an empty file at the destination first. FAULT=concurrent: touch a.txt after linking.
dest=""; for a in "\$@"; do dest="\$a"; done
case "\${FAULT:-}" in
  collision) : > "\$dest" ;;
esac
"$REAL_LN" "\$@"; rc=\$?
[ "\${FAULT:-}" = concurrent ] && printf 'X' >> "\$REPO_ROOT/a.txt"
exit \$rc
SH
  chmod +x "$d/git" "$d/rm" "$d/ln"
}
# rbs <extra args...>: like rb but with the shims first on PATH; FAULT/LOG_DIR come from the caller.
rbs() {
  RC=0
  (cd "$R" && PATH="$TMP/shim:$PATH" PMDIR="$PM" REPO_ROOT="$R" \
     "$V/.scripts/task_rollback.sh" --task-path "$TASK" --run-id run-1 --source-persona Executioner "$@") \
    >"$S/rb.out" 2>"$S/rb.err" || RC=$?
  OUT="$(cat "$S/rb.out")"; ERR="$(cat "$S/rb.err")"
}
