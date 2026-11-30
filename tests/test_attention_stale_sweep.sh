#!/usr/bin/env bash
# test_attention_stale_sweep.sh - gateway for Attention_Queue_Stale_Entry_Sweep.
# Detects unchecked Needs_Attention entries whose task is archived done, proves the
# resolve_attention.sh re-escalated-triple fix (RED control against ASW_RED_REF), and
# fingerprints task statuses. The live section only reads the live queue.
# ASW_SKIP_LIVE=1 makes the live section report-only (INFO: lines, no effect on exit code);
# aggregators set it so a live-state check cannot turn unrelated gateways red.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$TMP"' EXIT
RED_REF="${ASW_RED_REF:-6e80a68}"
SWEEP_NOTE="task closed - archived as done (Attention_Queue_Stale_Entry_Sweep)"
TAB="$(printf '\t')"
FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
# Live-section failures degrade to INFO under ASW_SKIP_LIVE=1.
live_fail() {
  if [ "${ASW_SKIP_LIVE:-0}" = 1 ]; then echo "INFO: $1"; else fail "$1"; fi
}

yaml() { # file key
  awk -v k="$2" '/^---$/{c++; if(c==2)exit; next}
                 c==1 && $0 ~ "^" k ":"{sub("^" k ":[[:space:]]*",""); sub(/[[:space:]]*$/,""); print; exit}' "$1"
}

# list_md <dir>: every regular .md file under dir, one path per line.
list_md() { [ -d "$1" ] && find "$1" -type f -name '*.md' 2>/dev/null; return 0; }

# scan <vault_root> <queue_file>
# Open entries:    <class>\t<task>\t<state>\t<run_id>
# Checked entries: CHECKED\t<class>\t<task>\t<state>\t<run_id>\t<sweep 0|1>
scan() {
  local root="$1" queue="$2" idx f b line task state run rest cls ts head sweep p st
  idx="$(mktemp -d "$TMP/idx.XXXXXX")"
  : > "$idx/live"; : > "$idx/arch"
  while IFS= read -r f; do b="${f##*/}"; printf '%s\n' "${b%.md}" >> "$idx/live"; done < <(list_md "$root/02_Tasks")
  while IFS= read -r f; do b="${f##*/}"; printf '%s\t%s\n' "${b%.md}" "$f" >> "$idx/arch"; done < <(list_md "$root/99_Archive/Tasks")

  while IFS= read -r line; do
    case "$line" in
      "- [ ] [["*) ;;
      "- [x] [["*) ;;
      *) continue ;;
    esac
    rest="${line#- \[?\] \[\[}"
    task="${rest%%\]\]*}"
    state=""; run=""
    case "$line" in *"| state: "*) rest="${line#*"| state: "}"; state="${rest%% *}" ;; esac
    case "$line" in *"| run_id: "*) rest="${line#*"| run_id: "}"; run="${rest%% *}" ;; esac

    if grep -Fxq -- "$task" "$idx/live"; then
      cls=LIVE
    elif TASK="$task" awk -F'\t' '$1==ENVIRON["TASK"]{f=1} END{exit !f}' "$idx/arch"; then
      cls=ARCHIVED_OTHER
      while IFS= read -r p; do
        st="$(yaml "$p" status)"
        if [ "$st" = done ]; then cls=ARCHIVED_DONE; break; fi
      done < <(TASK="$task" awk -F'\t' '$1==ENVIRON["TASK"]{print $2}' "$idx/arch")
    else
      cls=UNKNOWN
    fi

    case "$line" in
      "- [ ] [["*) printf '%s\t%s\t%s\t%s\n' "$cls" "$task" "$state" "$run" ;;
      *)
        sweep=0
        if [[ "$line" == *" | note: $SWEEP_NOTE" ]]; then
          head="${line%" | note: $SWEEP_NOTE"}"
          ts="${head##* | resolved_at: }"
          if [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] \
             && [[ "$head" == *" | resolved: duplicate | resolved_at: $ts" ]]; then sweep=1; fi
        fi
        printf 'CHECKED\t%s\t%s\t%s\t%s\t%s\n' "$cls" "$task" "$state" "$run" "$sweep" ;;
    esac
  done < <(awk '/^## Open/ && !f {f=1; next} f && /^## / {exit} f' "$queue")
}

# fp_lines <root>: <relpath>\t<status> for every task file, sorted.
fp_lines() {
  local root="$1" f
  { list_md "$root/02_Tasks"; list_md "$root/99_Archive/Tasks"; } | while IFS= read -r f; do
    printf '%s\t%s\n' "${f#"$root"/}" "$(yaml "$f" status)"
  done | LC_ALL=C sort
}
fp_sha() { fp_lines "$1" | shasum | cut -d' ' -f1; }

# class_of <scan_out> <run_id>: class of the open entry with that run id.
class_of() { printf '%s\n' "$1" | awk -F'\t' -v r="$2" '$1!="CHECKED" && $4==r {print $1; exit}'; }
task_of() { printf '%s\n' "$1" | awk -F'\t' -v r="$2" '$1!="CHECKED" && $4==r {print $2; exit}'; }

# ============================ fixture section ============================
V="$TMP/v"; mkdir -p "$V/02_Tasks/P" "$V/99_Archive/Tasks/2026/P"
mk() { # path status [body]
  printf -- '---\nproject: [[P]]\nstatus: %s\n---\n\n# T\n%s\n' "$2" "${3:-}" > "$1"
}
A="$V/99_Archive/Tasks/2026/P"; L="$V/02_Tasks/P"
mk "$A/T1 Done.md" done
mk "$L/T2 Live.md" blocked
mk "$L/T3 Both.md" todo;      mk "$A/T3 Both.md" done
mk "$A/T4 Cancelled.md" cancelled
mk "$A/T5 Done Checked.md" done
mk "$A/C1.2 Alpha - beta.md" done
mk "$A/T10 Todo Body Done.md" todo "status: done"
q="| source: orchestrator | queued: 2026-11-01T00:00:00Z"
cat > "$V/Needs_Attention.md" <<EOF
# Needs Attention
- [ ] [[<task>]] | state: <state> | source: <source> | run_id: <run_id> | queued: <ISO8601> | reason: <reason>
- [ ] [[T1 Done]] | state: close_gate | source: x | run_id: above | queued: q | reason: above open
## Open
- [ ] [[T1 Done]] | state: close_gate | run_id: fx1 $q | reason: r1
- [ ] [[T2 Live]] | state: spec_gate | run_id: fx2 $q | reason: r2
- [ ] [[T3 Both]] | state: spec_gate | run_id: fx3 $q | reason: r3
- [ ] [[T4 Cancelled]] | state: spec_gate | run_id: fx4 $q | reason: r4
- [x] [[T5 Done Checked]] | state: close_gate | run_id: fx5 $q | reason: r5 | resolved: duplicate | resolved_at: 2026-11-02T00:00:00Z
- [ ] [[T2 Live]] | state: close_gate | run_id: fx7 $q | reason: mentions [[T1 Done]] | state: close_gate | run_id: x
- [ ] [[C1.2 Alpha - beta]] | state: orphaned_lock | run_id: fx8 $q | reason: r8
- [ ] [[T9 Missing]] | state: spec_gate | run_id: fx9 $q | reason: r9
- [ ] [[T10 Todo Body Done]] | state: spec_gate | run_id: fx10 $q | reason: r10
## Resolved
- [ ] [[T1 Done]] | state: close_gate | run_id: after | queued: q | reason: after heading
EOF
FX="$(scan "$V" "$V/Needs_Attention.md")"
eq "F1 archived done open entry is ARCHIVED_DONE" "$(class_of "$FX" fx1)" ARCHIVED_DONE
eq "F2 live blocked task is LIVE" "$(class_of "$FX" fx2)" LIVE
eq "F3 same name live and archived done is LIVE" "$(class_of "$FX" fx3)" LIVE
eq "F4 archived cancelled is ARCHIVED_OTHER" "$(class_of "$FX" fx4)" ARCHIVED_OTHER
eq "F5 checked entry is not an open entry" "$(class_of "$FX" fx5)" ""
eq "F5 checked entry classified ARCHIVED_DONE, sweep 0" \
  "$(printf '%s\n' "$FX" | awk -F'\t' '$1=="CHECKED" && $5=="fx5" {print $2 ":" $6}')" "ARCHIVED_DONE:0"
eq "F6 lines above Open and after next heading ignored" \
  "$(printf '%s\n' "$FX" | grep -cE "[${TAB}](above|after)[${TAB}]?\$")" 0
eq "F7 spoofed reason does not change fields (task)" "$(task_of "$FX" fx7)" "T2 Live"
eq "F7 spoofed reason does not change fields (class)" "$(class_of "$FX" fx7)" LIVE
eq "F8 name with spaces dot dash round-trips" "$(task_of "$FX" fx8)" "C1.2 Alpha - beta"
eq "F8 archived done is ARCHIVED_DONE" "$(class_of "$FX" fx8)" ARCHIVED_DONE
eq "F9 missing task is UNKNOWN" "$(class_of "$FX" fx9)" UNKNOWN
eq "F10 frontmatter todo with body status done is ARCHIVED_OTHER" "$(class_of "$FX" fx10)" ARCHIVED_OTHER
eq "fixture STALE set is exactly F1 and F8" \
  "$(printf '%s\n' "$FX" | awk -F'\t' '$1=="ARCHIVED_DONE" {print $2}' | LC_ALL=C sort | tr '\n' ',')" \
  "C1.2 Alpha - beta,T1 Done,"

FP0="$(fp_sha "$V")"
sed 's/^status: done$/status: blocked/' "$A/T1 Done.md" > "$TMP/x" && cat "$TMP/x" > "$A/T1 Done.md"
FP1="$(fp_sha "$V")"
if [ "$FP0" != "$FP1" ]; then pass "fingerprint changes when a frontmatter status changes"; else fail "fingerprint unchanged after status change"; fi
printf 'extra body line\n' >> "$A/T4 Cancelled.md"
eq "fingerprint ignores body-only changes" "$(fp_sha "$V")" "$FP1"

# ============================ resolve regression ============================
mkvault() { # dir script_source_file
  mkdir -p "$1/.scripts"
  cp "$REPO_ROOT/.scripts/persona_check.sh" "$REPO_ROOT/.scripts/emit_telemetry.sh" "$1/.scripts/"
  cp "$2" "$1/.scripts/resolve_attention.sh"
  chmod +x "$1/.scripts/"*.sh
  printf '{\n  "persona": "Executioner",\n  "session_id": "asw",\n  "started_at": "2026-06-14T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$1/.session_state.json"
  cat > "$1/Needs_Attention.md" <<EOF
# Needs Attention
## Open
- [x] [[Re]] | state: orphaned_lock | source: orchestrator | run_id: run-R | queued: 2026-11-22T00:00:00Z | reason: r | resolved: fixed_code | resolved_at: 2026-11-22T01:00:00Z
- [ ] [[Re]] | state: orphaned_lock | source: orchestrator | run_id: run-R | queued: 2026-11-22T02:00:00Z | reason: r
EOF
}
export TELEMETRY_DIR="$TMP/tel"; mkdir -p "$TELEMETRY_DIR"
call() { # vault args... (stdout+rc captured via globals)
  local v="$1"; shift
  OUT="$("$v/.scripts/resolve_attention.sh" "$@" --source-persona Executioner 2>&1)"; RC=$?
}
RARGS="--task Re --state orphaned_lock --run-id run-R"
n_unchecked() { grep -c '^- \[ \] \[\[Re\]\]' "$1/Needs_Attention.md"; }
n_checked() { grep -c '^- \[x\] \[\[Re\]\]' "$1/Needs_Attention.md"; }

mkvault "$TMP/r" "$REPO_ROOT/.scripts/resolve_attention.sh"
call "$TMP/r" $RARGS --resolution duplicate --note "$SWEEP_NOTE"
eq "R1 exit 0" "$RC" 0
case "$OUT" in resolved:*) pass "R1 stdout starts with resolved:" ;; *) fail "R1 stdout: $OUT" ;; esac
eq "R1 no unchecked Re lines" "$(n_unchecked "$TMP/r")" 0
eq "R1 two checked Re lines" "$(n_checked "$TMP/r")" 2
LASTLINE="$(grep '^- \[x\] \[\[Re\]\]' "$TMP/r/Needs_Attention.md" | tail -1)"
if [[ "$LASTLINE" == *" | resolved: duplicate | resolved_at: "*"Z | note: $SWEEP_NOTE" ]]; then
  pass "R1 newly checked line ends with the sweep suffix"; else fail "R1 suffix: $LASTLINE"; fi
call "$TMP/r" $RARGS --resolution duplicate --note "$SWEEP_NOTE"
eq "R2 repeat exit 0" "$RC" 0
case "$OUT" in *no-op*) pass "R2 repeat is a no-op" ;; *) fail "R2 stdout: $OUT" ;; esac

if git -C "$REPO_ROOT" cat-file -e "$RED_REF^{commit}" 2>/dev/null; then
  git -C "$REPO_ROOT" show "$RED_REF:.scripts/resolve_attention.sh" > "$TMP/red_resolve.sh"
  mkvault "$TMP/r3" "$TMP/red_resolve.sh"
  call "$TMP/r3" $RARGS --resolution duplicate --note "$SWEEP_NOTE"
  case "$OUT" in *no-op*) pass "R3 pre-fix script no-ops on the re-escalated triple" ;; *) fail "R3 expected no-op, got: $OUT" ;; esac
  eq "R3 pre-fix script leaves one unchecked Re line" "$(n_unchecked "$TMP/r3")" 1
else
  fail "R3 RED ref $RED_REF does not resolve"
fi

call "$TMP/r" --task Absent --state orphaned_lock --run-id run-R --resolution duplicate
eq "R4 absent triple exits 3" "$RC" 3
unset TELEMETRY_DIR

# ============================ live section ============================
LQ="$REPO_ROOT/Needs_Attention.md"
if [ ! -f "$LQ" ]; then
  live_fail "live queue missing: $LQ"
else
  SHA0="$(shasum "$LQ" | cut -d' ' -f1)"
  LV="$(scan "$REPO_ROOT" "$LQ")"
  STALE_OPEN=0; SWEPT_COUNT=0; OPEN_REMAINING=0
  while IFS="$TAB" read -r c t s r _; do
    [ -n "$c" ] || continue
    if [ "$c" = ARCHIVED_DONE ]; then
      STALE_OPEN=$((STALE_OPEN + 1))
      printf 'STALE\t%s\t%s\t%s\n' "$t" "$s" "$r"
      live_fail "stale open entry: [[$t]] / $s / $r (task archived done)"
    fi
  done <<EOF
$LV
EOF
  while IFS="$TAB" read -r c cls t s r sw; do
    [ "$c" = CHECKED ] && [ "$sw" = 1 ] || continue
    SWEPT_COUNT=$((SWEPT_COUNT + 1))
    printf 'SWEPT\t%s\t%s\t%s\n' "$t" "$s" "$r"
    [ "$cls" = ARCHIVED_DONE ] || live_fail "swept entry [[$t]] / $s / $r is not ARCHIVED_DONE (class $cls)"
  done <<EOF
$LV
EOF
  while IFS= read -r line; do
    case "$line" in "- [ ] [["*) ;; *) continue ;; esac
    rest="${line#- \[?\] \[\[}"; t="${rest%%\]\]*}"
    case "$line" in *"| state: "*) rest="${line#*"| state: "}"; s="${rest%% *}" ;; *) s="" ;; esac
    case "$line" in *"| run_id: "*) rest="${line#*"| run_id: "}"; r="${rest%% *}" ;; *) r="" ;; esac
    cls="$(printf '%s\n' "$LV" | awk -F'\t' -v t="$t" -v r="$r" '$1!="CHECKED" && $2==t && $4==r {print $1; exit}')"
    OPEN_REMAINING=$((OPEN_REMAINING + 1))
    printf 'OPEN\t%s\t%s\t%s\t%s\n' "$cls" "$t" "$s" "$r"
    if [ "$cls" = LIVE ] && [[ "$line" == *"| resolved: "* ]]; then
      live_fail "live open entry carries a resolved field: [[$t]] / $s / $r"
    fi
  done < <(awk '/^## Open/ && !f {f=1; next} f && /^## / {exit} f' "$LQ")
  echo "STALE_OPEN=$STALE_OPEN"
  echo "SWEPT_COUNT=$SWEPT_COUNT"
  echo "OPEN_REMAINING=$OPEN_REMAINING"
  FPL="$(fp_lines "$REPO_ROOT")"
  echo "TASKS_COUNT=$(printf '%s\n' "$FPL" | grep -c .)"
  echo "TASKS_STATUS_FP=$(printf '%s\n' "$FPL" | shasum | cut -d' ' -f1)"
  SHA1="$(shasum "$LQ" | cut -d' ' -f1)"
  [ "$SHA0" = "$SHA1" ] || live_fail "live queue changed during the test (read-only violated)"
fi

# ============================ result ============================
if [ "$FAILS" -eq 0 ]; then echo "SWEEP: OK"; exit 0; fi
echo "$FAILS check(s) failed"
exit 1
