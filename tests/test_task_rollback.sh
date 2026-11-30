#!/usr/bin/env bash
# test_task_rollback.sh
#
# Verification Gateway for Deferred_Status_And_Task_Rollback (DoD 1-6).
# Proves: deferred status transitions, on-demand board column, fetch skips deferred, the
# dispatch baseline, the patch-first task rollback (happy path, re-apply, every refusal path),
# the postmortem task section (template, lib, new and legacy task files), and the 03_Brain boundary.
# RED controls: pinned pre-change scripts, doctored copies and one-line mutants must fail the same checks.
#
# Runs against TEMP COPIES of the scripts in mktemp vaults; every git repo lives under mktemp.
# Never touches the live vault state or any real repo. Exit 0 = all checks pass; last line `SMOKE: OK`.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPTS="$REPO_ROOT/.scripts"

unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_OPTIONAL_LOCKS=0

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export TELEMETRY_DIR="$TMP/telemetry"

RED_REF="${ROLLBACK_RED_REF:-600ceb4887be612fe8ccc451befafb63f71001a0}"
git -C "$REPO_ROOT" rev-parse --verify --quiet "$RED_REF^{commit}" >/dev/null \
  || { echo "FAIL: ROLLBACK_RED_REF does not resolve: $RED_REF" >&2; exit 1; }

REAL_GIT="$(command -v git)"
REAL_LN="$(command -v ln)"

PASS=0
FAILS=0
ok()  { PASS=$((PASS + 1)); }
bad() { FAILS=$((FAILS + 1)); echo "FAIL: $1" >&2; }
eq()  { if [[ "$1" == "$2" ]]; then ok; else bad "$3 (expected '$2', got '$1')"; fi; }
yes() { local d="$1"; shift; if "$@"; then ok; else bad "$d"; fi; }
chk() { local rc=$?; if [[ "$rc" -eq 0 ]]; then ok; else bad "$1"; fi; }
chkno() { local rc=$?; if [[ "$rc" -ne 0 ]]; then ok; else bad "$1"; fi; }
no()  { local d="$1"; shift; if "$@"; then bad "$d"; else ok; fi; }

BRAIN_BEFORE="$(git -C "$REPO_ROOT" --no-optional-locks status --porcelain -- 03_Brain)"

# ---------------------------------------------------------------------------
# Fixtures: vaults, repos, runners
# ---------------------------------------------------------------------------
SESSION_JSON='{"persona": "Executioner", "session_id": "smoke", "started_at": "2026-11-30T00:00:00Z", "agent_surface": "test"}'
VSCRIPTS="set_task_status update_kanban write_task_section lib_section fetch_next_task dispatch_baseline task_rollback persona_check emit_telemetry create_task lib_epic grep_section task_metrics_line"

mkvault() { # <dir> [task_rollback source override]; BL_SRC overrides dispatch_baseline.sh
  local d="$1" s
  mkdir -p "$d/.scripts" "$d/04_Logs/Telemetry" "$d/00_Templates" "$d/01_Projects"
  printf '%s\n' "$SESSION_JSON" > "$d/.session_state.json"
  for s in $VSCRIPTS; do cp "$SCRIPTS/$s.sh" "$d/.scripts/"; done
  [[ -z "${2:-}" ]] || cp "$2" "$d/.scripts/task_rollback.sh"
  [[ -z "${BL_SRC:-}" ]] || cp "$BL_SRC" "$d/.scripts/dispatch_baseline.sh"
  cp "$REPO_ROOT/00_Templates/Task_Template.md" "$d/00_Templates/"
  chmod +x "$d/.scripts/"*.sh
}

mkred() { # <dir>: pinned pre-change copies of the four edited scripts
  local d="$1" s
  mkdir -p "$d/.scripts" "$d/04_Logs/Telemetry"
  printf '%s\n' "$SESSION_JSON" > "$d/.session_state.json"
  for s in set_task_status update_kanban write_task_section lib_section; do
    git -C "$REPO_ROOT" show "$RED_REF:.scripts/$s.sh" > "$d/.scripts/$s.sh"
  done
  cp "$SCRIPTS/persona_check.sh" "$SCRIPTS/emit_telemetry.sh" "$d/.scripts/"
  chmod +x "$d/.scripts/"*.sh
}

gitq() { git --no-optional-locks "$@"; }

V="$TMP/vault"
mkvault "$V"
S="$V/.scripts"
RV="$TMP/redvault"
mkred "$RV"
RS="$RV/.scripts"

# ===========================================================================
# DoD 1: status
# ===========================================================================
mk_status_task() { printf -- '---\nproject: [[P]]\nstatus: %s\n---\n\n# T\nprose: status: in_progress\n' "$1" > "$2"; }
set_status() { # <script dir> <task> <from> <to>
  "$1/set_task_status.sh" --task-path "$2" --from-status "$3" --to-status "$4" --source-persona Executioner >"$TMP/o" 2>"$TMP/e"
}

ST="$TMP/status_task.md"
mk_status_task in_progress "$ST"; cp "$ST" "$TMP/st_before"
set_status "$S" "$ST" in_progress deferred; rc=$?
eq "$rc" 0 "status: in_progress -> deferred exits 0"
eq "$(diff "$TMP/st_before" "$ST" | grep -c '^[<>]')" 2 "status: only the status line differs"
eq "$(grep -c '^status: deferred$' "$ST")" 1 "status: file now deferred"
eq "$(grep -c 'in_progress_at' "$ST")" 0 "status: deferred adds no in_progress_at"
set_status "$S" "$ST" deferred todo; rc=$?
eq "$rc" 0 "status: deferred -> todo exits 0"
eq "$(grep -c '^status: todo$' "$ST")" 1 "status: file now todo"

for pair in "todo deferred" "deferred done" "deferred in_progress" "blocked deferred" "deferred deferred"; do
  set -- $pair
  mk_status_task "$1" "$ST"; cp "$ST" "$TMP/st_before"
  set_status "$S" "$ST" "$1" "$2"; rc=$?
  eq "$rc" 3 "status: $1 -> $2 refused with exit 3"
  yes "status: $1 -> $2 leaves the file byte-identical" cmp -s "$TMP/st_before" "$ST"
  yes "status: $1 -> $2 names the deferred rule" grep -qF "not allowed (deferred: in_progress->deferred, deferred->todo only)" "$TMP/e"
done

mk_status_task todo "$ST"
set_status "$S" "$ST" todo in_progress; rc=$?
eq "$rc" 0 "status: todo -> in_progress exits 0"
eq "$(grep -c '^in_progress_at: ' "$ST")" 1 "status: todo -> in_progress stamps in_progress_at once"
set_status "$S" "$ST" in_progress done; set_status "$S" "$ST" done todo; set_status "$S" "$ST" todo in_progress
eq "$(grep -c '^in_progress_at: ' "$ST")" 1 "status: re-entering in_progress does not stamp twice"

mk_status_task in_progress "$ST"
set_status "$RS" "$ST" in_progress deferred; rc=$?
eq "$rc" 3 "status RED: the pinned pre-change script refuses in_progress -> deferred"

# ===========================================================================
# DoD 1: board column
# ===========================================================================
KB_SETTINGS='%% kanban:settings
```
{"kanban-plugin":"board"}
```
%%'
mk_board() { # <path> settings|none|archive
  {
    printf -- '---\n\nkanban-plugin: board\n\n---\n\n## Todo\n\n- [ ] [[Other]]\n\n## In Progress\n\n- [ ] [[T]] note stays\n- [ ] [[Keep]]\n\n## Done\n\n- [ ] [[D]]\n\n'
    case "$2" in
      settings) printf '\n%s\n' "$KB_SETTINGS" ;;
      archive)  printf '***\n\n## Archive\n\n- [ ] [[Old]]\n' ;;
    esac
  } > "$1"
}
kanban() { # <script dir> <board> <link> <from> <to>
  "$1/update_kanban.sh" --board "$2" --task-link "$3" --from "$4" --to "$5" --source-persona Executioner >"$TMP/o" 2>"$TMP/e"
}
section_of() { awk -v h="## $2" '/^## / { on = ($0 == h); next } on { print }' "$1"; }
line_of() { grep -nxF -- "$2" "$1" | head -1 | cut -d: -f1; }
norm() { grep -v '^$'; }

B="$TMP/board.md"
mk_board "$B" settings; cp "$B" "$TMP/b_before"
kanban "$S" "$B" '[[T]]' 'In Progress' Deferred; rc=$?
eq "$rc" 0 "board: move to a missing Deferred column exits 0"
eq "$(grep -c '^## Deferred$' "$B")" 1 "board: exactly one Deferred header"
done_l="$(line_of "$B" '## Done')"; def_l="$(line_of "$B" '## Deferred')"; set_l="$(line_of "$B" '%% kanban:settings')"
{ [[ "$done_l" -lt "$def_l" && "$def_l" -lt "$set_l" ]]; chk "board: Deferred sits after Done and before the settings block"; }
eq "$(section_of "$B" Deferred | grep -v '^$' | head -1)" '- [ ] [[T]] note stays' "board: original task line text is first under Deferred"
eq "$(section_of "$B" 'In Progress' | grep -c '\[\[T\]\]')" 0 "board: link removed from In Progress"
yes "board: every other line keeps its order" cmp -s \
  <(grep -vF '[[T]]' "$TMP/b_before" | norm) <(grep -vxF -e '## Deferred' "$B" | grep -vF '[[T]]' | norm)
cp "$B" "$TMP/b_after"
kanban "$S" "$B" '[[T]]' 'In Progress' Deferred; rc=$?
eq "$rc" 0 "board: re-run exits 0"
yes "board: re-run is a byte-identical no-op" cmp -s "$TMP/b_after" "$B"

mk_board "$B" none
kanban "$S" "$B" '[[T]]' 'In Progress' Deferred; rc=$?
eq "$rc" 0 "board: no settings block, exits 0"
eq "$(tail -n 4 "$B" | norm | head -2 | tr '\n' '|')" '## Deferred|- [ ] [[T]] note stays|' "board: no settings block appends the column at EOF"
eq "$(grep -c '^## Deferred$' "$B")" 1 "board: one Deferred header at EOF"

mk_board "$B" archive
kanban "$S" "$B" '[[T]]' 'In Progress' Deferred; rc=$?
eq "$rc" 0 "board: archive marker, exits 0"
{ [[ "$(line_of "$B" '## Deferred')" -lt "$(line_of "$B" '***')" && "$(line_of "$B" '## Done')" -lt "$(line_of "$B" '## Deferred')" ]]; chk "board: Deferred inserted before the *** marker"; }
eq "$(section_of "$B" Archive | grep -c '\[\[Old\]\]')" 1 "board: archive section untouched"

mk_board "$B" settings
kanban "$S" "$B" '[[New]]' none Deferred; rc=$?
eq "$rc" 0 "board: --from none creates the column, exits 0"
eq "$(section_of "$B" Deferred | grep -v '^$' | head -1)" '- [ ] [[New]]' "board: --from none writes a checkbox line"
eq "$(grep -c '\[\[T\]\]' "$B")" 1 "board: --from none leaves the other tasks alone"

mk_board "$B" settings
hdrs_before="$(grep -c '^## ' "$B")"
kanban "$S" "$B" '[[T]]' 'In Progress' Done; rc=$?
eq "$rc" 0 "board: move to an existing column exits 0"
eq "$(section_of "$B" Done | grep -v '^$' | head -1)" '- [ ] [[T]] note stays' "board: existing column still gets the line at the top"
eq "$(grep -c '^## ' "$B")" "$hdrs_before" "board: existing column adds no header"

mk_board "$B" settings
kanban "$RS" "$B" '[[T]]' 'In Progress' Deferred; rc=$?
eq "$(grep -c '\[\[T\]\]' "$B")" 0 "board RED: the pinned pre-change script loses the task link (case discriminates)"

# ===========================================================================
# DoD 1: fetch never returns a deferred task
# ===========================================================================
FT="$TMP/ftasks"; mkdir -p "$FT"
mk_ft() { printf -- '---\nproject: [[P]]\nstatus: %s\ntype: task\npriority: %s\n---\n# %s\n' "$2" "$3" "$1" > "$FT/$1.md"; }
fetch() { "$S/fetch_next_task.sh" --project P --board "$TMP/fboard.md" --tasks-dir "$FT"; }
mk_ft Def_High deferred high; mk_ft Low_Todo todo low
printf '## Todo\n- [ ] [[Def_High]]\n- [ ] [[Low_Todo]]\n\n## Deferred\n\n## Done\n' > "$TMP/fboard.md"
eq "$(fetch)" "Low_Todo" "fetch: a deferred high-priority task is skipped for a todo low one"
printf '## Todo\n- [ ] [[Def_High]]\n\n## Done\n' > "$TMP/fboard.md"
rc=0; out="$(fetch)" || rc=$?
eq "$rc" 1 "fetch: only deferred in Todo exits 1"
eq "$out" "" "fetch: only deferred in Todo prints nothing"
printf '## Todo\n\n## Deferred\n- [ ] [[Def_High]]\n' > "$TMP/fboard.md"
rc=0; out="$(fetch)" || rc=$?
eq "$rc" 1 "fetch: a deferred task in the Deferred column is never returned"
mk_ft Def_High todo high
printf '## Todo\n- [ ] [[Def_High]]\n' > "$TMP/fboard.md"
eq "$(fetch)" "Def_High" "fetch control: the same task with status todo is returned"

# ===========================================================================
# DoD 2: dispatch baseline
# ===========================================================================
mkrepo() { # <dir>
  mkdir -p "$1"
  (
    cd "$1" || exit 1
    git init -q
    git config user.name Test; git config user.email test@example.com; git config commit.gpgsign false
    printf '*.log\n' > .gitignore
    printf 'a0\n' > a.txt
    printf '\000\001\002bin0\377\n' > bin.dat
    printf 'c0\n' > c.txt
    printf 'd0\n' > d.txt
    printf 'o0\n' > out.txt
    printf 'sp0\n' > 'sp ace.txt'
    printf 'r0\n' > ren_src.txt
    mkdir -p sub; printf 's0\n' > sub/s.txt
    git add -A
    git commit -q -m init
  )
}
bl() { # <repo> <cwd-subdir or ''> args...
  local repo="$1" sub="$2"; shift 2
  (cd "$repo/$sub" && "$S/dispatch_baseline.sh" "$@") >"$TMP/o" 2>"$TMP/e"
}
bfield() { sed -n "s/^$2: //p" "$1" | head -1; }

BR="$TMP/bl_repo"; BD="$TMP/bl_dir"
mkrepo "$BR"
(
  cd "$BR" || exit 1
  printf 'a1\n' >> a.txt
  printf 'st\n' > st.txt; git add st.txt
  mkdir -p nd/x; printf 'u\n' > nd/x/y.txt
  git mv ren_src.txt ren_dst.txt
  printf 'ig\n' > ig.log
)
bl "$BR" sub --run-id run-A --task '[[Task_One]]' --baseline-dir "$BD"; rc=$?
BF="$BD/run-A/Task_One.baseline"
eq "$rc" 0 "baseline: records from a subdirectory, exit 0"
eq "$(sed -n 1p "$BF")" "# dispatch_baseline v1" "baseline: line 1 is the version header"
eq "$(bfield "$BF" head)" "$(git -C "$BR" rev-parse HEAD)" "baseline: head equals HEAD"
eq "$(bfield "$BF" repo)" "$BR" "baseline: repo is the canonical toplevel"
eq "$(bfield "$BF" task)" "Task_One" "baseline: task name stripped of [[ ]]"
eq "$(bfield "$BF" run_id)" "run-A" "baseline: run_id recorded"
EXPECT_DIRTY="$(printf 'a.txt\nnd/x/y.txt\nren_dst.txt\nren_src.txt\nst.txt')"
eq "$(sed -n 's/^dirty: //p' "$BF")" "$EXPECT_DIRTY" "baseline: dirty set is exact (rename origin and destination in, ignored out)"
eq "$(bfield "$BF" dirty_count)" 5 "baseline: dirty_count matches"
{ [[ "$(cat "$TMP/o")" == "BASELINE=$BF"$'\n'"BASELINE_HEAD=$(git -C "$BR" rev-parse HEAD)"$'\n'"BASELINE_DIRTY=5" ]]; chk "baseline: stdout pins BASELINE, BASELINE_HEAD, BASELINE_DIRTY"; }
bl "$BR" '' --run-id run-B --task Task_One --baseline-dir "$BD"
eq "$(sed -n 's/^dirty: //p' "$BD/run-B/Task_One.baseline")" "$EXPECT_DIRTY" "baseline: root and subdirectory give the same repo-relative paths"
bl "$BR" '' --run-id run-A --task Task_Two --baseline-dir "$BD"
{ [[ -f "$BD/run-A/Task_Two.baseline" && -f "$BD/run-A/Task_One.baseline" ]]; chk "baseline: a second task in the same run has its own file"; }
{ [[ -f "$BD/run-B/Task_One.baseline" ]]; chk "baseline: the same task in another run has its own file"; }

cp "$BF" "$TMP/bf_saved"; printf 'more\n' >> "$BR/a.txt"; printf 'new\n' > "$BR/later.txt"
bl "$BR" '' --run-id run-A --task Task_One --baseline-dir "$BD"; rc=$?
eq "$rc" 0 "baseline: second call exits 0"
yes "baseline: second call prints the kept note" grep -qxF "NOTE: existing baseline kept" "$TMP/o"
yes "baseline: second call leaves the file byte-identical" cmp -s "$TMP/bf_saved" "$BF"
eq "$(sed -n 's/^BASELINE_DIRTY=//p' "$TMP/o")" 5 "baseline: kept call echoes the stored dirty count"

CL="$TMP/bl_clean"; mkrepo "$CL"
bl "$CL" '' --run-id run-C --task T --baseline-dir "$BD"
eq "$(bfield "$BD/run-C/T.baseline" dirty_count)" 0 "baseline: clean repo has dirty_count 0"
eq "$(grep -c '^dirty: ' "$BD/run-C/T.baseline")" 0 "baseline: clean repo lists no dirty path"

mkdir -p "$TMP/nogit"
bl "$TMP/nogit" '' --run-id run-D --task T --baseline-dir "$BD"; rc=$?
eq "$rc" 1 "baseline refusal: outside a work tree exits 1"
{ [[ ! -e "$BD/run-D" ]]; chk "baseline refusal: outside a work tree writes nothing"; }
mkdir -p "$TMP/unborn"; git init -q "$TMP/unborn"
bl "$TMP/unborn" '' --run-id run-E --task T --baseline-dir "$BD"; rc=$?
eq "$rc" 3 "baseline refusal: unborn HEAD exits 3"
{ [[ ! -e "$BD/run-E" ]]; chk "baseline refusal: unborn HEAD writes nothing"; }
bl "$CL" '' --run-id run-F --baseline-dir "$BD"; rc=$?
eq "$rc" 3 "baseline refusal: missing --task exits 3"
{ [[ ! -e "$BD/run-F" ]]; chk "baseline refusal: missing --task writes nothing"; }
bl "$CL" '' --run-id .. --task T --baseline-dir "$BD"; rc=$?
eq "$rc" 3 "baseline refusal: safe id '..' exits 3"
NLR="$TMP/bl_nl"; mkrepo "$NLR"; printf 'x' > "$NLR/$(printf 'nl\nname.txt')"
bl "$NLR" '' --run-id run-G --task T --baseline-dir "$BD"; rc=$?
eq "$rc" 3 "baseline refusal: newline in a dirty path exits 3"
{ [[ ! -e "$BD/run-G" ]]; chk "baseline refusal: newline in a dirty path writes nothing"; }

CRR="$TMP/bl_cr"; mkrepo "$CRR"; printf 'x' > "$CRR/$(printf 'cr\rname.txt')"
bl "$CRR" '' --run-id run-H --task T --baseline-dir "$BD"; rc=$?
eq "$rc" 3 "baseline refusal: carriage return in a dirty path exits 3"
{ [[ ! -e "$BD/run-H" ]]; chk "baseline refusal: carriage return in a dirty path writes nothing"; }

IGR="$TMP/bl_ign"; mkrepo "$IGR"
(cd "$IGR" && printf 'build/\n*.log\n' > .gitignore && git add -A && git commit -q -m ign \
  && mkdir -p build/deep && printf 'o\n' > build/deep/o.bin && printf 'o2\n' > build/o2.bin && printf 'l\n' > pre.log && printf 'e\n' > keep.txt)
bl "$IGR" '' --run-id run-I --task T --baseline-dir "$BD"; rc=$?
eq "$rc" 0 "baseline ignored: repo with ignored files exits 0"
IF="$BD/run-I/T.baseline"
eq "$(sed -n 's/^ignored: //p' "$IF")" "$(printf 'build/\npre.log')" "baseline ignored: ignored paths are recorded and an ignored directory is collapsed to one entry"
eq "$(bfield "$IF" ignored_count)" 2 "baseline ignored: ignored_count matches"
eq "$(sed -n 1p "$IF")" "# dispatch_baseline v1" "baseline ignored: header unchanged (older readers keep working)"
eq "$(sed -n 's/^dirty: //p' "$IF")" "keep.txt" "baseline ignored: dirty set holds only the non-ignored path"

# ===========================================================================
# Rollback fixtures and the snapshot checker
# ===========================================================================
snap() { # <repo> <vault>
  local r="$1" v="$2" f
  (
    cd "$r" || exit 1
    find . -path ./.git -prune -o \( -type f -o -type l \) -print0 | while IFS= read -r -d '' f; do
      printf 'F %q %s\n' "$f" "$(shasum -a 1 < "$f" | cut -d' ' -f1)"
    done | LC_ALL=C sort
    printf 'INDEX %s\n' "$(shasum -a 1 < .git/index 2>/dev/null | cut -d' ' -f1)"
    printf 'HEAD %s\n' "$(git rev-parse HEAD)"
    printf 'REFS %s\n' "$(git for-each-ref | shasum -a 1 | cut -d' ' -f1)"
    printf 'STASH %s\n' "$(git stash list | shasum -a 1 | cut -d' ' -f1)"
  )
  ls -A "$v/04_Logs/Postmortems" 2>/dev/null | sed 's/^/PM /'
}
snap_nopm() { snap "$@" | grep -v '^PM '; }
pm_files() { ls -A "$1/04_Logs/Postmortems" 2>/dev/null; }

# Self-test of the checker (RED control): it must see an edit, a new untracked file and a git add.
SR="$TMP/snap_repo"; mkrepo "$SR"; mkdir -p "$TMP/snap_v"
gitq -C "$SR" update-index -q --refresh
s0="$(snap "$SR" "$TMP/snap_v")"
eq "$(snap "$SR" "$TMP/snap_v")" "$s0" "snap self-test: identical state gives an identical snapshot"
printf 'a0X\n' > "$SR/a.txt"
s1="$(snap "$SR" "$TMP/snap_v")"
{ [[ "$s1" != "$s0" ]]; chk "snap self-test: a one-byte edit is seen"; }
printf 'q\n' > "$SR/untracked.txt"
s2="$(snap "$SR" "$TMP/snap_v")"
{ [[ "$s2" != "$s1" ]]; chk "snap self-test: an added untracked file is seen"; }
git -C "$SR" add a.txt
s3="$(snap "$SR" "$TMP/snap_v")"
{ [[ "$s3" != "$s2" ]]; chk "snap self-test: a git add is seen"; }

FXN=0
NLNAME=$'victim.log\nx.txt'
fixture() { # builds FX FV FR FO TASKF RUN BASEFILE BASE_SHA RB_ARGS; honours RB_SRC, FX_VICTIM (ignored|both), FX_PRE/FX_POST (functions run in the repo before dispatch / after the task work), FX_MIN (no default task work)
  FXN=$((FXN + 1))
  FX="$TMP/fx$FXN"; FV="$FX/vault"; FR="$FX/repo"; FO="$FX/outside.txt"
  mkvault "$FV" "${RB_SRC:-}"
  mkdir -p "$FV/02_Tasks/P" "$FX/pre"
  TASKF="$FV/02_Tasks/P/RB_Task.md"
  printf -- '---\nproject: [[P]]\nstatus: in_progress\n---\n\n# RB_Task\n' > "$TASKF"
  RUN="run-$FXN"
  printf 'outside0\n' > "$FO"
  mkrepo "$FR"
  BASE_SHA="$(git -C "$FR" rev-parse HEAD)"
  (
    cd "$FR" || exit 1
    printf 'd-dirty-pre\n' > d.txt
    printf 'u-pre\n' > u_pre.txt
    [[ -z "${FX_PRE:-}" ]] || "$FX_PRE"
    "$FV/.scripts/dispatch_baseline.sh" --run-id "$RUN" --task RB_Task >/dev/null || exit 1
    [[ -z "${FX_MIN:-}" ]] || { [[ -z "${FX_POST:-}" ]] || "$FX_POST"; exit 0; }
    printf 'a-task\n' > a.txt
    printf '\377\376new\000\n' > bin.dat
    printf 'sp-task\n' > 'sp ace.txt'
    printf 'o-task\n' > out.txt
    printf 'd-dirty-pre\nd-task\n' > d.txt
    rm -f c.txt
    printf 'n\n' > n.txt
    : > e.txt
    mkdir -p newdir/deep; printf 'x\n' > newdir/deep/x.txt
    printf 's\n' > s.txt; git add s.txt
    printf 'u-pre\nu-task\n' > u_pre.txt
    printf 'ig\n' > ig.log
    case "${FX_VICTIM:-}" in
      ignored) printf 'victim-bytes\n' > victim.log ;;
      both)    printf 'victim-bytes\n' > victim.log; printf 'frag\n' > "$NLNAME" ;;
    esac
    [[ -z "${FX_POST:-}" ]] || "$FX_POST"
  ) || echo "FAIL: fixture $FXN setup" >&2
  BASE_SHA="$(git -C "$FR" rev-parse HEAD)"
  printf 'outside0\noutside-task\n' > "$FO"
  BASEFILE="$FV/04_Logs/Orchestrator/Baselines/$RUN/RB_Task.baseline"
  RB_ARGS=(--task-path "$TASKF" --run-id "$RUN" --source-persona Executioner)
  local p
  for p in d.txt u_pre.txt ig.log a.txt bin.dat 'sp ace.txt' out.txt n.txt e.txt s.txt newdir/deep/x.txt; do
    [[ -e "$FR/$p" ]] || continue
    mkdir -p "$FX/pre/$(dirname "$p")"; cp "$FR/$p" "$FX/pre/$p"
  done
  cp "$FO" "$FX/pre/outside.txt"
  gitq -C "$FR" update-index -q --refresh
}

run_rb() { # [shim dir]
  local pathv="$PATH"
  [[ -z "${1:-}" ]] || pathv="$1:$PATH"
  RC=0
  (cd "$FR" && PATH="$pathv" "$FV/.scripts/task_rollback.sh" "${RB_ARGS[@]}") >"$FX/out" 2>"$FX/err" || RC=$?
  OUT="$(cat "$FX/out")"; ERR="$(cat "$FX/err")"
}

WHY=""
w() { WHY="$WHY; $1"; }
same_as_head() { gitq -C "$FR" show "HEAD:$1" | cmp -s - "$FR/$1"; }
check_happy() { # after run_rb on a fresh fixture; WHY lists every unmet condition
  WHY=""
  local first3 p
  [[ "$RC" -eq 0 ]] || w "exit $RC"
  PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
  [[ -f "$PATCH" && "$PATCH" == "$FV/04_Logs/Postmortems/"* ]] || w "patch not under the vault Postmortems dir ($PATCH)"
  first3="$(sed -n '1p;2p;3p' <<<"$OUT" | sed '1s|=.*|=|')"
  [[ "$first3" == "ROLLBACK_PATCH="$'\n'"ROLLBACK_REVERTED=5"$'\n'"ROLLBACK_REMOVED=4" ]] || w "stdout head: $first3"
  for p in a.txt bin.dat c.txt 'sp ace.txt' out.txt; do same_as_head "$p" || w "$p not at HEAD content"; done
  for p in n.txt e.txt s.txt newdir/deep/x.txt; do
    [[ ! -e "$FR/$p" ]] || w "$p still on disk"
    gitq -C "$FR" ls-files --error-unmatch -- "$p" >/dev/null 2>&1 && w "$p still in the index"
  done
  cmp -s "$FX/pre/d.txt" "$FR/d.txt" || w "d.txt changed"
  cmp -s "$FX/pre/u_pre.txt" "$FR/u_pre.txt" || w "u_pre.txt changed"
  cmp -s "$FX/pre/ig.log" "$FR/ig.log" || w "ig.log changed"
  cmp -s "$FX/pre/outside.txt" "$FO" || w "outside file changed"
  grep -qxF "KEPT: d.txt (dirty-at-baseline)" <<<"$OUT" || w "no KEPT line for d.txt"
  grep -qxF "KEPT: u_pre.txt (dirty-at-baseline)" <<<"$OUT" || w "no KEPT line for u_pre.txt"
  [[ "$(git -C "$FR" rev-parse HEAD)" == "$BASE_SHA" ]] || w "HEAD moved"
  [[ -z "$(git -C "$FR" stash list)" ]] || w "stash entry created"
  [[ -z "$WHY" ]]
}

# ===========================================================================
# DoD 3 and 5: rollback happy path, full diff saved, re-apply, idempotence
# ===========================================================================
fixture
refs_before="$(git -C "$FR" for-each-ref | shasum -a 1)"
run_rb
if check_happy; then ok; else bad "rollback happy path:$WHY"; fi
eq "$(git -C "$FR" for-each-ref | shasum -a 1)" "$refs_before" "rollback: refs unchanged"
eq "$(grep -c '^ROLLBACK_PATCH=' <<<"$OUT")" 1 "rollback: one ROLLBACK_PATCH line"

for p in a.txt bin.dat c.txt 'sp ace.txt' out.txt n.txt e.txt s.txt newdir/deep/x.txt; do
  yes "patch names $p" grep -qF "diff --git a/$p b/$p" "$PATCH"
done
for p in d.txt u_pre.txt ig.log; do
  no "patch does not name $p" grep -qF "$p" "$PATCH"
done
eq "$(sed -n 1p "$PATCH")" "# task_rollback patch" "patch: header line 1"
yes "patch: header carries task, run_id, repo, baseline_head, paths" \
  grep -q "^# task: RB_Task$" "$PATCH"
yes "patch: baseline_head recorded" grep -qx "# baseline_head: $BASE_SHA" "$PATCH"
yes "patch: paths count recorded" grep -qx "# paths: 9" "$PATCH"

gitq -C "$FR" update-index -q --refresh
git -C "$FR" apply --check "$PATCH" >/dev/null 2>&1; rc=$?
eq "$rc" 0 "re-apply: patch checks clean on the rolled-back repo"
git -C "$FR" apply "$PATCH" >/dev/null 2>&1; rc=$?
eq "$rc" 0 "re-apply: patch applies on the rolled-back repo"
reapply_ok=1
for p in a.txt bin.dat 'sp ace.txt' out.txt n.txt e.txt s.txt newdir/deep/x.txt; do
  cmp -s "$FX/pre/$p" "$FR/$p" || { reapply_ok=0; echo "  differs after re-apply: $p" >&2; }
done
eq "$reapply_ok" 1 "re-apply: every reverted and created path returns to its pre-rollback bytes"
{ [[ ! -e "$FR/c.txt" ]]; chk "re-apply: c.txt is absent again"; }
CLONE="$FX/clone"
git clone -q "$FR" "$CLONE" >/dev/null 2>&1 && git -C "$CLONE" checkout -q "$BASE_SHA" >/dev/null 2>&1
git -C "$CLONE" apply --check "$PATCH" >/dev/null 2>&1; rc=$?
eq "$rc" 0 "re-apply: patch applies on a fresh clone at the baseline sha"

fixture
run_rb
check_happy >/dev/null
gitq -C "$FR" update-index -q --refresh
s_before="$(snap "$FR" "$FV")"
run_rb
eq "$RC" 0 "idempotence: second rollback exits 0"
eq "$(sed -n 1p <<<"$OUT")" "ROLLBACK_PATCH=none" "idempotence: second rollback reports no patch"
eq "$(snap "$FR" "$FV")" "$s_before" "idempotence: second rollback changes nothing"

# ===========================================================================
# DoD 3 and 5: refusals, each against its positive control
# ===========================================================================
refusal_checks() { # <desc> <expected rc> <before snapshot> <after snapshot>
  eq "$RC" "$2" "refusal $1: exit code"
  eq "$OUT" "" "refusal $1: empty stdout"
  eq "$4" "$3" "refusal $1: snapshot unchanged"
}

run_case() { # <desc> <fault rc> <corrupt function> [shim dir applied only to the fault run]
  local desc="$1" frc="$2" fn="$3" shim="${4:-}" before after
  fixture
  "$fn"
  gitq -C "$FR" update-index -q --refresh
  before="$(snap "$FR" "$FV")"
  run_rb "$shim"
  after="$(snap "$FR" "$FV")"
  refusal_checks "$desc" "$frc" "$before" "$after"
  [[ -n "$ERR" ]]; chk "refusal $desc: stderr names a reason"
  # Positive control: the same fixture without the fault rolls back.
  fixture
  run_rb
  if check_happy; then ok; else bad "control for $desc did not roll back:$WHY"; fi
}

edit_baseline() { sed "$1" "$BASEFILE" > "$BASEFILE.new" && mv "$BASEFILE.new" "$BASEFILE"; }
f_no_baseline()  { rm -f "$BASEFILE"; }
f_run_id()       { edit_baseline 's/^run_id: .*/run_id: other-run/'; }
f_task()         { edit_baseline 's/^task: .*/task: Other_Task/'; }
f_no_head()      { edit_baseline '/^head: /d'; }
f_other_repo()   { edit_baseline "s|^repo: .*|repo: $TMP/elsewhere|"; }
f_commit()       { git -C "$FR" commit -q --allow-empty -m "after baseline"; }
f_merge_head()   { git -C "$FR" rev-parse HEAD > "$FR/.git/MERGE_HEAD"; }
f_index_lock()   { : > "$FR/.git/index.lock"; }
f_pm_is_file()   { mkdir -p "$FV/04_Logs"; : > "$FV/04_Logs/Postmortems"; }
f_wrong_persona() { RB_ARGS=(--task-path "$TASKF" --run-id "$RUN" --source-persona Architect); }
f_worker_role()  { RB_ARGS+=(--caller-role builder); }
f_no_run_id()    { RB_ARGS=(--task-path "$TASKF" --source-persona Executioner); }
f_no_task_file() { rm -f "$TASKF"; }

SHIM="$TMP/shim"; mkdir -p "$SHIM/applyfail" "$SHIM/collide" "$SHIM/concurrent"
printf '#!/bin/sh\nhas_apply=0; has_check=0\nfor a in "$@"; do [ "$a" = apply ] && has_apply=1; [ "$a" = --check ] && has_check=1; done\n[ "$has_apply" = 1 ] && [ "$has_check" = 1 ] && exit 1\nexec "%s" "$@"\n' "$REAL_GIT" > "$SHIM/applyfail/git"
printf '#!/bin/sh\nfor a in "$@"; do dest="$a"; done\n: > "$dest"\nexec "%s" "$@"\n' "$REAL_LN" > "$SHIM/collide/ln"
printf '#!/bin/sh\n"%s" "$@" || exit $?\nprintf x >> "$SHIM_APPEND_FILE"\n' "$REAL_LN" > "$SHIM/concurrent/ln"
chmod +x "$SHIM"/*/*

run_case "no baseline file" 3 f_no_baseline
run_case "run_id mismatch" 3 f_run_id
run_case "task mismatch" 3 f_task
run_case "baseline without head" 3 f_no_head
run_case "baseline from another repo" 3 f_other_repo
run_case "commit after the baseline" 3 f_commit
run_case "MERGE_HEAD present" 3 f_merge_head
run_case "index.lock present" 3 f_index_lock
run_case "postmortem dir is a file" 3 f_pm_is_file
run_case "patch verification failure" 3 : "$SHIM/applyfail"
run_case "wrong source persona" 4 f_wrong_persona
run_case "worker-class caller role" 4 f_worker_role
run_case "missing --run-id" 3 f_no_run_id
run_case "task file missing" 1 f_no_task_file

f_pm_readonly() { mkdir -p "$FV/04_Logs/Postmortems"; chmod 555 "$FV/04_Logs/Postmortems"; }
if [[ "$(id -u)" -ne 0 ]]; then
  run_case "postmortem dir read-only" 3 f_pm_readonly
else
  echo "NOTE: running as root, read-only postmortem dir case skipped" >&2
fi

# Verification failure removes its temp patch.
fixture; run_rb "$SHIM/applyfail"
eq "$(pm_files "$FV" | grep -c .)" 0 "refusal patch verification failure: no temp patch left behind"

# One allowed difference: (a) publish collision.
fixture
gitq -C "$FR" update-index -q --refresh
before="$(snap_nopm "$FR" "$FV")"
run_rb "$SHIM/collide"
after="$(snap_nopm "$FR" "$FV")"
eq "$RC" 3 "publish collision: exit 3"
eq "$OUT" "" "publish collision: empty stdout"
eq "$after" "$before" "publish collision: work tree and index unchanged"
eq "$(pm_files "$FV" | grep -c .)" 1 "publish collision: only the pre-created file remains in the postmortem dir"
{ [[ "$(pm_files "$FV")" == *.patch && ! -s "$FV/04_Logs/Postmortems/$(pm_files "$FV")" ]]; chk "publish collision: that file is the zero-byte collision file"; }
fixture; run_rb
if check_happy; then ok; else bad "control for publish collision did not roll back:$WHY"; fi

# (b) concurrent edit between publish and revert.
fixture
gitq -C "$FR" update-index -q --refresh
before="$(snap "$FR" "$FV")"
SHIM_APPEND_FILE="$FR/a.txt" run_rb "$SHIM/concurrent"
after="$(snap "$FR" "$FV")"
eq "$RC" 3 "concurrent edit: exit 3"
eq "$OUT" "" "concurrent edit: empty stdout"
eq "$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep '^[<>]' | grep -vc ' \./a\.txt ')" 0 "concurrent edit: nothing differs except a.txt"
eq "$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep -c '^[<>]')" 2 "concurrent edit: a.txt differs (one line each side)"
eq "$(cat "$FR/a.txt")" "$(printf 'a-task\nx')" "concurrent edit: a.txt holds the task content plus the one appended byte"
eq "$(pm_files "$FV" | grep -c .)" 0 "concurrent edit: the published patch was removed"
fixture; run_rb
if check_happy; then ok; else bad "control for concurrent edit did not roll back:$WHY"; fi

# Newline-named path in the changed set.
newline_checks() { # echoes nothing; returns 0 when every refusal condition holds
  [[ "$RC" -eq 3 && -z "$OUT" ]] || return 1
  grep -qi newline <<<"$ERR" || return 1
  [[ "$(snap "$FR" "$FV")" == "$NL_BEFORE" ]] || return 1
  [[ -f "$FR/victim.log" && "$(cat "$FR/victim.log")" == "victim-bytes" ]] || return 1
  [[ "$(pm_files "$FV" | grep -c .)" -eq 0 ]] || return 1
}
FX_VICTIM=both fixture
NL_BEFORE="$(snap "$FR" "$FV")"
run_rb
yes "newline refusal: exit 3, empty stdout, newline reason, nothing changed, victim.log intact" newline_checks
FX_VICTIM=ignored fixture
run_rb
eq "$RC" 0 "newline control: the same fixture without the newline-named file rolls back"
eq "$(cat "$FR/victim.log")" "victim-bytes" "newline control: victim.log untouched"

# ===========================================================================
# DoD 3: ignored at dispatch is never part of the task diff
# ===========================================================================
ign_pre() {
  printf '*.log\n.env\ncache/\n' > .gitignore
  git add .gitignore; git commit -q -m ign
  printf 'SECRET=1\n' > .env; printf 'pre-log\n' > pre.log
  mkdir -p cache/deep; printf 'c1\n' > cache/deep/x.bin; printf 'c2\n' > cache/y.bin
}
ign_post() { printf 'node_modules/\n' > .gitignore; printf 'a-task\n' > a.txt; }
ign_files_intact() { # 0 when the pre-dispatch ignored files kept their bytes
  [[ "$(cat "$FR/.env" 2>/dev/null)" == "SECRET=1" && "$(cat "$FR/pre.log" 2>/dev/null)" == "pre-log" \
    && "$(cat "$FR/cache/deep/x.bin" 2>/dev/null)" == "c1" && "$(cat "$FR/cache/y.bin" 2>/dev/null)" == "c2" ]]
}
ign_ok() { # after run_rb: exit 0, ignored files intact, task edit and .gitignore reverted, no secret in the patch
  [[ "$RC" -eq 0 ]] || return 1
  ign_files_intact || return 1
  same_as_head a.txt || return 1
  same_as_head .gitignore || return 1
  PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
  [[ -f "$PATCH" ]] || return 1
  ! grep -q 'SECRET=1' "$PATCH" || return 1
  grep -qF 'diff --git a/a.txt b/a.txt' "$PATCH" || return 1
}

FX_MIN=1 FX_PRE=ign_pre FX_POST=ign_post fixture
run_rb
yes "ignored-at-dispatch: .gitignore overwritten by the task, pre-dispatch ignored files stay byte-identical and out of the patch" ign_ok

# RED: without the exclusion the same fixture deletes .env.
sed '/# rollback-ignored: apply$/ s|.*|:|' "$SCRIPTS/task_rollback.sh" > "$TMP/mut_ign.sh"
no "mutation: the ignored-exclusion mutant differs from the original (sed hit)" cmp -s "$TMP/mut_ign.sh" "$SCRIPTS/task_rollback.sh"
RB_SRC="$TMP/mut_ign.sh" FX_MIN=1 FX_PRE=ign_pre FX_POST=ign_post fixture
run_rb
no "mutation RED: dropping the ignored exclusion deletes pre-dispatch ignored files" ign_ok
no "mutation RED: the mutant loses .env" ign_files_intact

# A nested .gitignore deleted by the task.
ign_pre_nested() { ign_pre; mkdir -p sub; printf '*.tmp\n' > sub/.gitignore; git add sub/.gitignore; git commit -q -m nested; printf 'T\n' > sub/x.tmp; }
ign_post_nested() { rm -f sub/.gitignore; }
FX_MIN=1 FX_PRE=ign_pre_nested FX_POST=ign_post_nested fixture
run_rb
eq "$RC" 0 "ignored-at-dispatch: nested .gitignore deleted by the task exits 0"
eq "$(cat "$FR/sub/x.tmp" 2>/dev/null)" "T" "ignored-at-dispatch: sub/x.tmp survives the nested .gitignore deletion"
eq "$(cat "$FR/sub/.gitignore" 2>/dev/null)" "*.tmp" "ignored-at-dispatch: the deleted nested .gitignore is restored"

# Created after dispatch under an unchanged ignore rule: still ignored, never touched.
ign_post_new() { printf 'late\n' > late.log; printf 'a-task\n' > a.txt; }
FX_MIN=1 FX_PRE=ign_pre FX_POST=ign_post_new fixture
run_rb
eq "$RC" 0 "ignored rules unchanged: rollback exits 0"
eq "$(cat "$FR/late.log" 2>/dev/null)" "late" "ignored rules unchanged: a task-created ignored file is untouched"

# An untracked directory holding only ignored files is printed by ls-files as "dir/" next to the files
# inside it, but the directory is not ignored: task-created files under it must be saved and removed.
qdir_pre() {
  printf '*.log\nbuild/\n' > .gitignore
  git add .gitignore; git commit -q -m ign
  printf '.DS_Store\n' >> .git/info/exclude
  mkdir -p logs/sub assets build/deep
  printf 'x\n' > logs/x.log; printf 'y\n' > logs/sub/y.log; printf 'ds\n' > assets/.DS_Store
  printf 'b1\n' > build/deep/o.bin; printf 'b2\n' > build/o2.bin
}
qdir_post() {
  mkdir -p logs/sub/deep; printf 't1\n' > logs/t.txt; printf 't2\n' > logs/sub/deep/t.txt
  printf '<svg/>\n' > assets/logo.svg; printf 'a-task\n' > a.txt
}
qdir_intact() { # pre-dispatch ignored files keep their bytes
  [[ "$(cat "$FR/logs/x.log" 2>/dev/null)" == "x" && "$(cat "$FR/logs/sub/y.log" 2>/dev/null)" == "y" \
    && "$(cat "$FR/assets/.DS_Store" 2>/dev/null)" == "ds" \
    && "$(cat "$FR/build/deep/o.bin" 2>/dev/null)" == "b1" && "$(cat "$FR/build/o2.bin" 2>/dev/null)" == "b2" ]]
}
qdir_ok() { # after run_rb: task-created files under not-ignored directories saved and removed, ignored files intact
  [[ "$RC" -eq 0 ]] || return 1
  qdir_intact || return 1
  [[ ! -e "$FR/logs/t.txt" && ! -e "$FR/logs/sub/deep/t.txt" && ! -e "$FR/assets/logo.svg" ]] || return 1
  same_as_head a.txt || return 1
  PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
  [[ -f "$PATCH" ]] || return 1
  grep -qF 'diff --git a/logs/t.txt b/logs/t.txt' "$PATCH" || return 1
  grep -qF 'diff --git a/logs/sub/deep/t.txt b/logs/sub/deep/t.txt' "$PATCH" || return 1
  grep -qF 'diff --git a/assets/logo.svg b/assets/logo.svg' "$PATCH" || return 1
}
FX_MIN=1 FX_PRE=qdir_pre FX_POST=qdir_post fixture
eq "$(sed -n 's/^ignored: //p' "$BASEFILE")" "$(printf 'assets/.DS_Store\nbuild/\nlogs/sub/y.log\nlogs/x.log')" "ignored dir quirk: baseline records the ignored files and build/, not the not-ignored directories"
run_rb
yes "ignored dir quirk: task-created files in a dir holding only ignored files are saved in the patch and removed" qdir_ok

sed '/# baseline-ignored: confirm-dirs$/ s|.*|LC_ALL=C sort -u "$WORK/ignored.raw" > "$WORK/ignored"|' "$SCRIPTS/dispatch_baseline.sh" > "$TMP/mut_bl.sh"
no "mutation: the baseline dir-confirm mutant differs from the original (sed hit)" cmp -s "$TMP/mut_bl.sh" "$SCRIPTS/dispatch_baseline.sh"
BL_SRC="$TMP/mut_bl.sh" FX_MIN=1 FX_PRE=qdir_pre FX_POST=qdir_post fixture
run_rb
no "mutation RED: recording not-ignored directories as ignored leaves task-created files behind" qdir_ok
yes "mutation RED: the mutant baseline lists logs/" grep -qxF 'ignored: logs/' "$BASEFILE"

# A rule "dir/*" with a later "!dir/*.txt" makes check-ignore confirm "dir/" although new .txt files under it
# are not ignored: the baseline must keep the individually listed files and drop the "dir/" entry.
neg_pre() {
  printf 'build/*\n!build/*.txt\n' > .gitignore
  git add .gitignore; git commit -q -m neg
  mkdir -p build; printf 'bb\n' > build/b.bin
}
neg_post() { printf 'nn\n' > build/notes.txt; printf 'a-task\n' > a.txt; }
neg_ok() { # after run_rb: build/notes.txt saved in the patch and removed, build/b.bin untouched
  [[ "$RC" -eq 0 ]] || return 1
  [[ "$(cat "$FR/build/b.bin" 2>/dev/null)" == "bb" && ! -e "$FR/build/notes.txt" ]] || return 1
  same_as_head a.txt || return 1
  PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
  [[ -f "$PATCH" ]] || return 1
  grep -qF 'diff --git a/build/notes.txt b/build/notes.txt' "$PATCH" || return 1
}
FX_MIN=1 FX_PRE=neg_pre FX_POST=neg_post fixture
eq "$(sed -n 's/^ignored: //p' "$BASEFILE")" "build/b.bin" "negation rule: baseline records build/b.bin and not build/"
run_rb
yes "negation rule (build/* + !build/*.txt): task-created build/notes.txt is saved and removed, build/b.bin stays" neg_ok

neg2_pre() {
  printf 'logs/**\n!logs/**/*.txt\n' > .gitignore
  git add .gitignore; git commit -q -m neg2
  mkdir -p logs/sub/deep; printf 'c\n' > logs/c.bin; printf 'sb\n' > logs/sub/b.bin
}
neg2_post() { printf 'tt\n' > logs/top.txt; printf 'dd\n' > logs/sub/deep/n.txt; printf 'a-task\n' > a.txt; }
neg2_ok() { # logs/top.txt is not ignored (saved, removed); logs/sub/deep/n.txt sits under an ignored directory (left alone)
  [[ "$RC" -eq 0 ]] || return 1
  [[ "$(cat "$FR/logs/c.bin" 2>/dev/null)" == "c" && "$(cat "$FR/logs/sub/b.bin" 2>/dev/null)" == "sb" \
    && "$(cat "$FR/logs/sub/deep/n.txt" 2>/dev/null)" == "dd" && ! -e "$FR/logs/top.txt" ]] || return 1
  same_as_head a.txt || return 1
  PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
  [[ -f "$PATCH" ]] || return 1
  grep -qF 'diff --git a/logs/top.txt b/logs/top.txt' "$PATCH" || return 1
}
FX_MIN=1 FX_PRE=neg2_pre FX_POST=neg2_post fixture
no "negation rule (logs/** + !logs/**/*.txt): baseline does not record logs/" grep -qxF 'ignored: logs/' "$BASEFILE"
run_rb
yes "negation rule (logs/** + !logs/**/*.txt): task-created logs/top.txt is saved and removed, ignored files stay" neg2_ok

sed '/# baseline-ignored: drop-listed-dirs$/ s|.*|cp "$WORK/ignored.dirs.ok" "$WORK/ignored.dirs.keep"|' "$SCRIPTS/dispatch_baseline.sh" > "$TMP/mut_bl2.sh"
no "mutation: the drop-listed-dirs mutant differs from the original (sed hit)" cmp -s "$TMP/mut_bl2.sh" "$SCRIPTS/dispatch_baseline.sh"
BL_SRC="$TMP/mut_bl2.sh" FX_MIN=1 FX_PRE=neg_pre FX_POST=neg_post fixture
run_rb
no "mutation RED: keeping build/ as ignored leaves the task-created build/notes.txt behind" neg_ok
yes "mutation RED: the mutant baseline lists build/" grep -qxF 'ignored: build/' "$BASEFILE"
yes "mutation RED: build/notes.txt is left on disk" test -e "$FR/build/notes.txt"

# A directory that is really ignored stays untouched, even when the task un-ignores it and adds files.
qdir_post_unignore() { printf '*.log\n' > .gitignore; printf 'late\n' > build/new.txt; printf 'a-task\n' > a.txt; }
FX_MIN=1 FX_PRE=qdir_pre FX_POST=qdir_post_unignore fixture
run_rb
eq "$RC" 0 "ignored dir stays: rollback exits 0"
qdir_intact; chk "ignored dir stays: pre-dispatch files in build/ keep their bytes"
eq "$(cat "$FR/build/new.txt" 2>/dev/null)" "late" "ignored dir stays: build/new.txt is left in place"
same_as_head .gitignore; chk "ignored dir stays: .gitignore restored"
same_as_head a.txt; chk "ignored dir stays: a.txt restored"

# An ignored top-level directory whose name starts with ":" must not be read as pathspec magic when the
# baseline confirms it, else it is dropped and a pre-dispatch file inside it can be deleted by the rollback.
colon_pre() {
  printf '*.log\n\\:data/\n\\:(top)x/\n' > .gitignore
  git add .gitignore; git commit -q -m colon
  mkdir -p ':data' ':(top)x'
  printf 'cd\n' > ':data/f.txt'; printf 'cx\n' > ':(top)x/f.txt'
}
colon_intact() { [[ "$(cat "$FR/:data/f.txt" 2>/dev/null)" == "cd" && "$(cat "$FR/:(top)x/f.txt" 2>/dev/null)" == "cx" ]]; }
colon_unignore_post() { : > .gitignore; printf 'a-task\n' > a.txt; }
colon_force_post() { git --literal-pathspecs add -f -- ':(top)x/f.txt'; printf 'a-task\n' > a.txt; }
colon_ok() { # after run_rb: exit 0, the pre-dispatch files keep their bytes, a.txt and .gitignore restored
  [[ "$RC" -eq 0 ]] || return 1
  colon_intact || return 1
  same_as_head a.txt || return 1
  same_as_head .gitignore || return 1
}
CPR="$TMP/colon_probe"; mkrepo "$CPR"
(cd "$CPR" && colon_pre)
yes "colon fixture: git really ignores :data/ and :(top)x/ before dispatch" \
  test "$(gitq -C "$CPR" ls-files -o -i --exclude-standard --directory | LC_ALL=C sort)" = "$(printf ':(top)x/\n:data/')"
FX_MIN=1 FX_PRE=colon_pre FX_POST=colon_unignore_post fixture
yes "colon dir: the baseline records :data/" grep -qxF 'ignored: :data/' "$BASEFILE"
yes "colon dir: the baseline records :(top)x/" grep -qxF 'ignored: :(top)x/' "$BASEFILE"
run_rb
yes "colon dir: pre-dispatch files stay byte-identical when the task empties .gitignore" colon_ok

FX_MIN=1 FX_PRE=colon_pre FX_POST=colon_force_post fixture
run_rb
yes "colon dir: a pre-dispatch file the task force-added stays byte-identical" colon_ok

sed "s@ | sed 's#^#./#'@@" "$SCRIPTS/dispatch_baseline.sh" > "$TMP/mut_colon.sh"
no "mutation: the colon-prefix mutant differs from the original (sed hit)" cmp -s "$TMP/mut_colon.sh" "$SCRIPTS/dispatch_baseline.sh"
BL_SRC="$TMP/mut_colon.sh" FX_MIN=1 FX_PRE=colon_pre FX_POST=colon_unignore_post fixture
no "mutation RED: without the ./ prefix the baseline loses :data/" grep -qxF 'ignored: :data/' "$BASEFILE"
run_rb
no "mutation RED: the mutant lets the rollback delete the file under :data/" colon_intact

# A baseline dirty entry "vend/" (untracked nested repository) protects the files under it too.
nested_pre() { mkdir vend; git -C vend init -q; printf 's\n' > vend/s.txt; mkdir vend/deep; printf 'd\n' > vend/deep/d.txt; }
nested_post() { rm -rf vend/.git; printf 'a-task\n' > a.txt; printf 'n\n' > n.txt; }
nested_ok() { # after run_rb: vend/ content untouched, task edits rolled back
  [[ "$RC" -eq 0 ]] || return 1
  [[ "$(cat "$FR/vend/s.txt" 2>/dev/null)" == "s" && "$(cat "$FR/vend/deep/d.txt" 2>/dev/null)" == "d" ]] || return 1
  same_as_head a.txt || return 1
  [[ ! -e "$FR/n.txt" ]] || return 1
}
FX_MIN=1 FX_PRE=nested_pre FX_POST=nested_post fixture
yes "nested repo: the baseline records vend/ as dirty" grep -qxF 'dirty: vend/' "$BASEFILE"
run_rb
yes "nested repo: deleting vend/.git does not expose vend/s.txt to the rollback" nested_ok
yes "nested repo: vend/ files are reported as kept" grep -qxF 'KEPT: vend/s.txt (dirty-at-baseline)' <<<"$OUT"

sed '/# rollback-dirty-dir: apply$/ s|.*|:|' "$SCRIPTS/task_rollback.sh" > "$TMP/mut_dd.sh"
no "mutation: the dirty-dir mutant differs from the original (sed hit)" cmp -s "$TMP/mut_dd.sh" "$SCRIPTS/task_rollback.sh"
RB_SRC="$TMP/mut_dd.sh" FX_MIN=1 FX_PRE=nested_pre FX_POST=nested_post fixture
run_rb
no "mutation RED: without the dirty-dir exclusion vend/s.txt is deleted" nested_ok
{ [[ ! -e "$FR/vend/s.txt" ]]; chk "mutation RED: the mutant removed the pre-dispatch file under the nested repo"; }

# Older baseline without the ignored record: refuse only when a .gitignore path is in scope.
legacy_baseline() { edit_baseline '/^ignored/d'; }
FX_MIN=1 FX_PRE=ign_pre FX_POST=ign_post fixture
legacy_baseline
gitq -C "$FR" update-index -q --refresh
before="$(snap "$FR" "$FV")"
run_rb
eq "$RC" 3 "legacy baseline: .gitignore in scope exits 3"
eq "$OUT" "" "legacy baseline: .gitignore in scope prints nothing on stdout"
eq "$(snap "$FR" "$FV")" "$before" "legacy baseline: .gitignore in scope changes nothing"
yes "legacy baseline: stderr names .gitignore" grep -qF '.gitignore' <<<"$ERR"
ign_post_plain() { printf 'a-task\n' > a.txt; }
FX_MIN=1 FX_PRE=ign_pre FX_POST=ign_post_plain fixture
legacy_baseline
run_rb
eq "$RC" 0 "legacy baseline: no .gitignore in scope still rolls back"
same_as_head a.txt; chk "legacy baseline: a.txt restored"
ign_files_intact; chk "legacy baseline: ignored files untouched"
sed '/# rollback-guard: legacy-gitignore$/ s|.*|if false; then|' "$SCRIPTS/task_rollback.sh" > "$TMP/mut_leg.sh"
no "mutation: the legacy guard mutant differs from the original (sed hit)" cmp -s "$TMP/mut_leg.sh" "$SCRIPTS/task_rollback.sh"
RB_SRC="$TMP/mut_leg.sh" FX_MIN=1 FX_PRE=ign_pre FX_POST=ign_post fixture
legacy_baseline
run_rb
{ [[ "$RC" -eq 3 ]]; chkno "mutation RED: without the legacy guard the .gitignore overwrite is no longer refused"; }

# ===========================================================================
# DoD 3: awkward index states and the build_body error message
# ===========================================================================
ad_post() { printf 'g\n' > staged_gone.txt; git add staged_gone.txt; rm -f staged_gone.txt; }
ad_mixed_post() { ad_post; printf 'a-task\n' > a.txt; printf 'n\n' > n.txt; }
FX_MIN=1 FX_POST=ad_mixed_post fixture
run_rb
eq "$RC" 0 "staged-then-deleted: mixed scope rolls back (exit 0)"
same_as_head a.txt; chk "staged-then-deleted: a.txt restored"
{ [[ ! -e "$FR/n.txt" ]]; chk "staged-then-deleted: n.txt removed"; }
eq "$(gitq -C "$FR" ls-files -- staged_gone.txt)" "" "staged-then-deleted: the index entry is dropped"
PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
yes "staged-then-deleted: the patch names a.txt" grep -qF 'diff --git a/a.txt b/a.txt' "$PATCH"
eq "$(gitq -C "$FR" status --porcelain | grep -c staged_gone)" 0 "staged-then-deleted: status is clean of it"

FX_MIN=1 FX_POST=ad_post fixture
run_rb
eq "$RC" 0 "staged-then-deleted: sole scope path exits 0"
eq "$(sed -n 1p <<<"$OUT")" "ROLLBACK_PATCH=none" "staged-then-deleted: no content to save, no patch"
eq "$(gitq -C "$FR" ls-files -- staged_gone.txt)" "" "staged-then-deleted: sole path dropped from the index"
eq "$(pm_files "$FV" | grep -c .)" 0 "staged-then-deleted: no patch file written"
run_rb
eq "$(sed -n 1p <<<"$OUT")" "ROLLBACK_PATCH=none" "staged-then-deleted: second run is a no-op"
eq "$(sed -n 2,3p <<<"$OUT" | tr '\n' ' ')" "ROLLBACK_REVERTED=0 ROLLBACK_REMOVED=0 " "staged-then-deleted: second run reverts and removes nothing"

sed '/# rollback-ghost: skip-add$/ s|.*|add+=("$p")|' "$SCRIPTS/task_rollback.sh" > "$TMP/mut_ghost.sh"
no "mutation: the ghost mutant differs from the original (sed hit)" cmp -s "$TMP/mut_ghost.sh" "$SCRIPTS/task_rollback.sh"
RB_SRC="$TMP/mut_ghost.sh" FX_MIN=1 FX_POST=ad_mixed_post fixture
run_rb
{ [[ "$RC" -eq 3 ]]; chk "mutation RED: without skipping absent paths the staged-then-deleted state refuses again"; }

forced_post() { printf 'f\n' > forced.log; git add -f forced.log; printf 'a-task\n' > a.txt; }
FX_MIN=1 FX_POST=forced_post fixture
run_rb
eq "$RC" 0 "force-added ignored file: rolls back (exit 0)"
{ [[ ! -e "$FR/forced.log" ]]; chk "force-added ignored file: removed from the work tree"; }
eq "$(gitq -C "$FR" ls-files -- forced.log)" "" "force-added ignored file: dropped from the index"
PATCH="$(sed -n 's/^ROLLBACK_PATCH=//p' <<<"$OUT")"
yes "force-added ignored file: the patch holds it" grep -qF 'diff --git a/forced.log b/forced.log' "$PATCH"
same_as_head a.txt; chk "force-added ignored file: a.txt restored"
sed 's/git add -f -A/git add -A/g' "$SCRIPTS/task_rollback.sh" > "$TMP/mut_force.sh"
no "mutation: the force mutant differs from the original (sed hit)" cmp -s "$TMP/mut_force.sh" "$SCRIPTS/task_rollback.sh"
RB_SRC="$TMP/mut_force.sh" FX_MIN=1 FX_POST=forced_post fixture
run_rb
{ [[ "$RC" -eq 3 ]]; chk "mutation RED: without add -f a force-added ignored file refuses again"; }

locked_post() { printf 'x\n' > locked.txt; chmod 000 locked.txt; printf 'a-task\n' > a.txt; }
if [[ "$(id -u)" -ne 0 ]]; then
  FX_MIN=1 FX_POST=locked_post fixture
  gitq -C "$FR" update-index -q --refresh
  before="$(snap "$FR" "$FV" 2>/dev/null)"
  run_rb
  eq "$RC" 3 "unreadable path: exit 3"
  eq "$OUT" "" "unreadable path: empty stdout"
  yes "unreadable path: the E3 message names locked.txt" grep -qF "locked.txt" <<<"$ERR"
  eq "$(snap "$FR" "$FV" 2>/dev/null)" "$before" "unreadable path: nothing changed"
  chmod 644 "$FR/locked.txt"
  run_rb
  eq "$RC" 0 "unreadable path control: readable again, the rollback succeeds"
else
  echo "NOTE: running as root, unreadable-path case skipped" >&2
fi

# ===========================================================================
# DoD 3: postmortem dir inside the repo
# ===========================================================================
fixture
mkdir -p "$FR/pm_inside"
RB_ARGS+=(--postmortem-dir "$FR/pm_inside")
gitq -C "$FR" update-index -q --refresh
before="$(snap "$FR" "$FV")"
run_rb
eq "$RC" 3 "postmortem dir in the repo, not ignored: exit 3"
eq "$OUT" "" "postmortem dir in the repo, not ignored: empty stdout"
yes "postmortem dir in the repo, not ignored: stderr names the reason" grep -qi 'not git-ignored' <<<"$ERR"
eq "$(snap "$FR" "$FV")" "$before" "postmortem dir in the repo, not ignored: nothing changed"
fixture
RB_ARGS+=(--postmortem-dir "$FR/not_yet/pm")
run_rb
eq "$RC" 3 "postmortem dir in the repo, missing and not ignored: exit 3"
{ [[ ! -e "$FR/not_yet" ]]; chk "postmortem dir in the repo, missing and not ignored: nothing created"; }
fixture
RB_ARGS+=(--postmortem-dir "$FR/pm.log")
run_rb
eq "$RC" 0 "postmortem dir in the repo but git-ignored: exit 0 ($ERR)"
{ [[ -n "$(ls -A "$FR/pm.log")" ]]; chk "postmortem dir in the repo but git-ignored: the patch is written there"; }
fixture
RB_ARGS+=(--postmortem-dir "$FX/elsewhere")
run_rb
eq "$RC" 0 "postmortem dir outside the repo: exit 0"

# ===========================================================================
# DoD 3: static safety and mutation RED
# ===========================================================================
static_ok() { # <file>: 0 when no forbidden command is on a non-comment line
  local f="$1" pat nc="$TMP/nc.$$"
  grep -v '^[[:space:]]*#' "$f" > "$nc"
  for pat in 'git stash' 'git clean' 'git reset' 'reset --hard' 'git push' 'checkout -f'; do
    grep -qF -- "$pat" "$nc" && return 1
  done
  grep -qE 'checkout[[:space:]]+\.([[:space:]]|$)' "$nc" && return 1
  grep -qE 'checkout[[:space:]]+--([[:space:]]|$)' "$nc" && return 1
  return 0
}
RB="$SCRIPTS/task_rollback.sh"
yes "static: task_rollback.sh has no forbidden command" static_ok "$RB"
yes "static: the required 'checkout HEAD -- <p>' form is present" grep -qF 'checkout HEAD -- "$p"' "$RB"
for inj in 'git stash' 'git checkout .' 'git checkout -- a.txt' 'git reset --hard' 'git clean -fd'; do
  { cat "$RB"; printf '%s\n' "$inj"; } > "$TMP/doctored.sh"
  no "static RED: a doctored copy with an injected '$inj' line is caught" static_ok "$TMP/doctored.sh"
done

sed '/# rollback-scope: baseline-exclude/ s|grep -Fxv -f "[^"]*"|cat|' "$RB" > "$TMP/mut_scope.sh"
no "mutation: the scope mutant differs from the original (sed hit)" cmp -s "$TMP/mut_scope.sh" "$RB"
RB_SRC="$TMP/mut_scope.sh" fixture
run_rb
if check_happy; then bad "mutation RED: dropping the baseline exclusion still passed the happy path"; else ok; fi
{ [[ "$WHY" == *"d.txt changed"* || "$WHY" == *"u_pre.txt changed"* ]]; chk "mutation RED: the scope mutant breaks d.txt or u_pre.txt"; }

sed '/# rollback-guard: newline$/ s|.*|:|' "$RB" > "$TMP/mut_guard.sh"
no "mutation: the guard mutant differs from the original (sed hit)" cmp -s "$TMP/mut_guard.sh" "$RB"
RB_SRC="$TMP/mut_guard.sh" FX_VICTIM=both fixture
NL_BEFORE="$(snap "$FR" "$FV")"
run_rb
no "mutation RED: the guard mutant does not meet the newline refusal checks" newline_checks

# ===========================================================================
# DoD 4: template, lib, task creation
# ===========================================================================
TPL="$REPO_ROOT/00_Templates/Task_Template.md"
PM_ANCHOR='<!-- write_task_section section=postmortem -->'
eq "$(grep -cxF "$PM_ANCHOR" "$TPL")" 1 "template: postmortem anchor present exactly once"
va="$(line_of "$TPL" '<!-- write_task_section section=verification_output -->')"
ph="$(line_of "$TPL" '## 🧯 Postmortem')"
pa="$(line_of "$TPL" "$PM_ANCHOR")"
ch="$(grep -n '^## 🏁 COMPLETION SUMMARY' "$TPL" | head -1 | cut -d: -f1)"
{ [[ -n "$va" && -n "$ph" && -n "$pa" && -n "$ch" && "$va" -lt "$ph" && "$ph" -lt "$pa" && "$pa" -lt "$ch" ]]; chk "template: verification_output anchor < Postmortem header < postmortem anchor < COMPLETION SUMMARY header"; }
{ [[ "$((pa - ph))" -eq 4 ]]; chk "template: the five block lines are consecutive"; }

# shellcheck disable=SC1091
. "$SCRIPTS/lib_section.sh"
tpl_is() { LC_ALL="$1" awk -v h="$2" "$SECTION_AWK"'BEGIN { print sec_is_template(h) }'; }
eq "$(tpl_is C '## 🧯 Postmortem')" 1 "lib: Postmortem header is a template header (LC_ALL=C)"
eq "$(awk -v h='## 🧯 Postmortem' "$SECTION_AWK"'BEGIN { print sec_is_template(h) }')" 1 "lib: Postmortem header is a template header (inherited locale)"
eq "$(tpl_is C '## Postmortem: X')" 0 "lib: '## Postmortem: X' is not a template header"
eq "$(awk "$SECTION_AWK"'BEGIN { print sec_tpl_idx("## 🧯 Postmortem") sec_tpl_idx("## 🏁 COMPLETION SUMMARY (Post-Mortem)") "," sec_tpl_idx("## 🔗 Related Context") sec_tpl_idx("## 📐 Spec") }')" "910,116" "lib: ranks Postmortem 9, COMPLETION SUMMARY 10, Related Context 11, Spec 6"

CV="$TMP/createvault"; mkvault "$CV"
printf '# P\n' > "$CV/01_Projects/P.md"; mkdir -p "$CV/02_Tasks"
"$CV/.scripts/create_task.sh" --title New_T --project P --priority medium --epic none --source-persona Executioner >"$TMP/o" 2>"$TMP/e"; rc=$?
eq "$rc" 0 "create_task: new task created"
eq "$(cat "$TMP/o")" "02_Tasks/P/New_T.md" "create_task: stdout unchanged"
NT="$CV/02_Tasks/P/New_T.md"
"$S/grep_section.sh" "$NT" Postmortem empty >/dev/null 2>&1; rc=$?
eq "$rc" 0 "create_task: new task passes grep_section Postmortem empty"

# ===========================================================================
# DoD 4: postmortem writes
# ===========================================================================
wts() { # <vault scripts> <task> <section> <content file> [--overwrite]
  local d="$1" t="$2" sec="$3" c="$4"; shift 4
  "$d/write_task_section.sh" --task-path "$t" --section "$sec" --source-persona Executioner --content-file "$c" "$@" >"$TMP/o" 2>"$TMP/e"
}
printf 'PM first content\n' > "$TMP/pm1"; printf 'PM second content\n' > "$TMP/pm2"; printf 'VO content\n' > "$TMP/vo1"
cp "$NT" "$TMP/nt_before"
wts "$CV/.scripts" "$NT" postmortem "$TMP/pm1"; rc=$?
eq "$rc" 0 "postmortem write: exits 0"
eq "$(diff "$TMP/nt_before" "$NT" | grep -c '^<')" 0 "postmortem write: no original line removed"
eq "$(diff "$TMP/nt_before" "$NT" | grep -c '^>')" 2 "postmortem write: only the content and its blank line added"
{ [[ "$(section_of "$NT" '🧯 Postmortem' | grep -c 'PM first content')" -eq 1 ]]; chk "postmortem write: content is under the Postmortem header"; }
cp "$NT" "$TMP/nt_pop"
wts "$CV/.scripts" "$NT" postmortem "$TMP/pm2"; rc=$?
eq "$rc" 3 "postmortem write: second write without --overwrite exits 3"
yes "postmortem write: refusal is byte-identical" cmp -s "$TMP/nt_pop" "$NT"
wts "$CV/.scripts" "$NT" postmortem "$TMP/pm2" --overwrite; rc=$?
eq "$rc" 0 "postmortem write: --overwrite exits 0"
eq "$(grep -c 'PM first content' "$NT")" 0 "postmortem write: --overwrite replaced the old content"
eq "$(grep -c 'PM second content' "$NT")" 1 "postmortem write: --overwrite wrote the new content"
wts "$CV/.scripts" "$NT" verification_output "$TMP/vo1"; rc=$?
eq "$rc" 0 "verification_output write with a populated postmortem exits 0"
eq "$(grep -c 'PM second content' "$NT")" 1 "verification_output write keeps the postmortem content"
eq "$(grep -c 'VO content' "$NT")" 1 "verification_output write lands its content"

mkvault "$TMP/libred"; git -C "$REPO_ROOT" show "$RED_REF:.scripts/lib_section.sh" > "$TMP/libred/.scripts/lib_section.sh"
mk_pm_task() { cp "$NT" "$1"; }
wts "$CV/.scripts" "$NT" postmortem "$TMP/pm1" --overwrite
cp "$NT" "$TMP/nt_red"
wts "$TMP/libred/.scripts" "$TMP/nt_red" verification_output "$TMP/vo1" --overwrite; rc=$?
if [[ "$rc" -eq 0 && "$(grep -c 'PM first content' "$TMP/nt_red")" -eq 1 ]]; then bad "lib RED: the pinned lib_section.sh also keeps the postmortem content"; else ok; fi

# ---- legacy task file (pre-change shape) ----
mk_legacy() { # <path> [no_cs]
  cat > "$1" <<'T_EOF'
---
project: [[P]]
status: todo
type: task
---
# ⚡ Task: T

## 📋 Declarative Objective
- [ ] (What we want to achieve)

## 🎯 Definition of Done (Success Criteria)
- [ ] (Success criteria)

## 🧪 Verification Gateway
- [ ] **Test Command:** (Command to run)

## 📝 Agent Implementation Plan
> placeholder

## 🔬 Research Notes
> placeholder
<!-- write_task_section section=research_notes -->

## 📐 Spec
> placeholder
<!-- write_task_section section=spec -->

## ✅ Validator Report
> placeholder
<!-- write_task_section section=validator_report -->

## 📊 Verification Output
> placeholder
<!-- write_task_section section=verification_output -->

T_EOF
  if [[ "${2:-}" != "no_cs" ]]; then
    cat >> "$1" <<'T_EOF'
## 🏁 COMPLETION SUMMARY (Post-Mortem)
> gate
- **Technical Meat:** (Filled by agent)

## 🔗 Related Context
- **Skills:** none
T_EOF
  fi
}
block_of() { awk '/^## 🧯 Postmortem$/ { n = 5 } n > 0 { print; n-- }' "$1"; }
LD="$TMP/legacy"; mkdir -p "$LD"
CSH='## 🏁 COMPLETION SUMMARY (Post-Mortem)'

mk_legacy "$LD/T.md"; cp "$LD/T.md" "$TMP/lg_orig"
wts "$S" "$LD/T.md" postmortem "$TMP/pm1"; rc=$?
eq "$rc" 0 "legacy: postmortem write exits 0"
eq "$(grep -c '^## 🧯 Postmortem$' "$LD/T.md")" 1 "legacy: the block was inserted once"
eq "$(block_of "$LD/T.md")" "$(block_of "$TPL")" "legacy: the five inserted lines equal the template block"
{ [[ "$(line_of "$LD/T.md" '<!-- write_task_section section=verification_output -->')" -lt "$(line_of "$LD/T.md" '## 🧯 Postmortem')" && "$(line_of "$LD/T.md" "$PM_ANCHOR")" -lt "$(line_of "$LD/T.md" "$CSH")" ]]; chk "legacy: block sits before the COMPLETION SUMMARY header, after verification_output"; }
eq "$(sed -n "$(($(line_of "$LD/T.md" "$CSH") - 1))p" "$LD/T.md")" "" "legacy: a blank line precedes the COMPLETION SUMMARY header"
eq "$(grep -c 'PM first content' "$LD/T.md")" 1 "legacy: content written"
awk -v hdr="$CSH" '$0 == "## 🧯 Postmortem" { skip = 1 } $0 == hdr { skip = 0 } !skip { print }' "$LD/T.md" > "$TMP/lg_restored"
yes "legacy: removing the block and content yields the original bytes" cmp -s "$TMP/lg_restored" "$TMP/lg_orig"
ls -A "$LD" > "$TMP/lg_ls"
eq "$(cat "$TMP/lg_ls")" "T.md" "legacy: no temp file left behind"

mk_legacy "$LD/E.md" no_cs; cp "$LD/E.md" "$TMP/lg_orig_e"
wts "$S" "$LD/E.md" postmortem "$TMP/pm1"; rc=$?
eq "$rc" 0 "legacy without COMPLETION SUMMARY: exits 0"
yes "legacy without COMPLETION SUMMARY: the original is an exact prefix" \
  cmp -s "$TMP/lg_orig_e" <(head -n "$(wc -l < "$TMP/lg_orig_e" | tr -d ' ')" "$LD/E.md")
eq "$(block_of "$LD/E.md")" "$(block_of "$TPL")" "legacy without COMPLETION SUMMARY: block appended at EOF"
eq "$(grep -c 'PM first content' "$LD/E.md")" 1 "legacy without COMPLETION SUMMARY: content written"

mk_legacy "$LD/F.md"
awk '{ print } $0 == "<!-- write_task_section section=verification_output -->" { print ""; print "```"; print "## 🏁 COMPLETION SUMMARY (fenced decoy)"; print "```" }' "$LD/F.md" > "$LD/F2.md"; mv "$LD/F2.md" "$LD/F.md"
wts "$S" "$LD/F.md" postmortem "$TMP/pm1"; rc=$?
eq "$rc" 0 "legacy with a fenced COMPLETION SUMMARY line: exits 0"
{ [[ "$(line_of "$LD/F.md" '## 🏁 COMPLETION SUMMARY (fenced decoy)')" -lt "$(line_of "$LD/F.md" '## 🧯 Postmortem')" && "$(line_of "$LD/F.md" "$PM_ANCHOR")" -lt "$(line_of "$LD/F.md" "$CSH")" ]]; chk "legacy with a fenced COMPLETION SUMMARY line: block lands before the real header, after the fence"; }

mk_legacy "$LD/H.md"
awk -v hdr="$CSH" '$0 == hdr { print "## 🧯 Postmortem"; print "hand written"; print "" } { print }' "$LD/H.md" > "$LD/H2.md"; mv "$LD/H2.md" "$LD/H.md"
cp "$LD/H.md" "$TMP/lg_orig_h"
wts "$S" "$LD/H.md" postmortem "$TMP/pm1"; rc=$?
eq "$rc" 3 "legacy with a hand-written Postmortem header: exit 3"
yes "legacy with a hand-written Postmortem header: byte-identical" cmp -s "$TMP/lg_orig_h" "$LD/H.md"
yes "legacy with a hand-written Postmortem header: reason names the missing anchor" grep -qF "without its anchor" "$TMP/e"
eq "$(ls -A "$LD" | grep -c '^H\.md\.')" 0 "legacy with a hand-written Postmortem header: no temp file left behind"

mk_legacy "$LD/M.md"
grep -vF '<!-- write_task_section section=verification_output -->' "$LD/M.md" > "$LD/M2.md"; mv "$LD/M2.md" "$LD/M.md"
cp "$LD/M.md" "$TMP/lg_orig_m"
wts "$S" "$LD/M.md" verification_output "$TMP/vo1"; rc=$?
eq "$rc" 3 "legacy: a missing verification_output anchor still exits 3"
yes "legacy: a missing verification_output anchor leaves the file byte-identical" cmp -s "$TMP/lg_orig_m" "$LD/M.md"
wts "$S" "$LD/M.md" post_mortem "$TMP/pm1"; rc=$?
eq "$rc" 3 "writes: --section post_mortem exits 3"

# ===========================================================================
# DoD 6: nothing under 03_Brain
# ===========================================================================
for f in .scripts/dispatch_baseline.sh .scripts/task_rollback.sh tests/test_task_rollback.sh .scripts/set_task_status.sh .scripts/update_kanban.sh .scripts/write_task_section.sh .scripts/lib_section.sh 00_Templates/Task_Template.md .gitignore; do
  case "$f" in 03_Brain/*) bad "files-touched list names a 03_Brain path: $f" ;; *) ok ;; esac
done
eq "$(grep -c '03_Brain' "$SCRIPTS/task_rollback.sh" "$SCRIPTS/dispatch_baseline.sh" | tr '\n' ' ')" "$SCRIPTS/task_rollback.sh:0 $SCRIPTS/dispatch_baseline.sh:0 " "scripts: no 03_Brain string in the two new atoms"
eq "$(git -C "$REPO_ROOT" --no-optional-locks status --porcelain -- 03_Brain)" "$BRAIN_BEFORE" "03_Brain status unchanged across the test"

echo "checks: $PASS passed, $FAILS failed"
if [[ "$FAILS" -ne 0 ]]; then
  echo "SMOKE: FAIL" >&2
  exit 1
fi
echo "SMOKE: OK"
exit 0
