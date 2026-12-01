#!/usr/bin/env bash
# test_attention_human_only.sh - gateway for Attention_Queue_Human_Only_Rework.
# Covers the human_only state and --trigger enum (queue_attention.sh), the sweep atom
# (sweep_attention.sh), the --host-project flag (stale_lock_scan.sh) and the template docs.
# Everything runs on mktemp fixtures with an explicit --queue-file, from fixture-vault
# copies of the atoms (invoked as /bin/bash, so bash 3.2 compatibility is exercised).
# The live Needs_Attention.md is only read as bytes: section G compares its sha before
# and after the whole run.
# AQH_RED_REF (default 2dc2fa4) is the commit that holds the pre-change atoms and template;
# the RED controls read them with git show.
set -uo pipefail
unset TITAN_SESSION_ID

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$TMP"' EXIT
export TELEMETRY_DIR="$TMP/tel"
RED_REF="${AQH_RED_REF:-2dc2fa4}"
TAB="$(printf '\t')"
FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
has() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 (missing '$3' in '$2')" ;; esac; }
shof() { if [ -f "$1" ]; then shasum "$1" | cut -d' ' -f1; else echo absent; fi; }

# ============================ G: live queue sha, first step ============================
LQ="$REPO_ROOT/Needs_Attention.md"
SHA0="$(shof "$LQ")"

# ============================ fixture vaults ============================
mk() { # path status [body]
  printf -- '---\nproject: [[P]]\nstatus: %s\n---\n\n# T\n%s\n' "$2" "${3:-}" > "$1"
}

mk_tasks() { # vault
  local A="$1/99_Archive/Tasks/2026/P" L="$1/02_Tasks/P"
  mkdir -p "$A" "$L"
  mk "$A/A1.md" done
  mk "$A/A1d.md" done
  mk "$A/C1.2 Alpha - beta.md" done
  mk "$A/HO.md" done
  mk "$A/A2.md" cancelled
  mk "$L/A3.md" blocked;       mk "$A/A3.md" done
  mk "$A/A4.md" todo "status: done"
  mk "$L/O1.md" blocked
  mk "$L/O2.md" in_progress
  mk "$A/O3.md" done
  mk "$A/O5.md" cancelled
  mk "$L/L1.md" in_progress
  mk "$A/CK.md" done
  mk "$L/SP.md" blocked
}

mk_vault() { # dir
  local v="$1" s
  mkdir -p "$v/.scripts" "$v/00_Templates"
  for s in queue_attention resolve_attention sweep_attention stale_lock_scan persona_check emit_telemetry; do
    cp "$REPO_ROOT/.scripts/$s.sh" "$v/.scripts/$s.sh"
    chmod +x "$v/.scripts/$s.sh"
  done
  cp "$REPO_ROOT/00_Templates/Needs_Attention_Template.md" "$v/00_Templates/"
  printf '{\n  "persona": "Executioner",\n  "session_id": "aqh",\n  "started_at": "2026-12-01T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$v/.session_state.json"
  mk_tasks "$v"
}

V="$TMP/v space"; mk_vault "$V"
VS="$V/.scripts"
mkdir -p "$TMP/q"

run() { # script-path args...
  local s="$1"; shift
  OUT="$(/bin/bash "$s" "$@" 2>"$TMP/err")"; RC=$?; ERR="$(cat "$TMP/err")"
}
QF=""
qq() { run "$VS/queue_attention.sh" --queue-file "$QF" --source-persona Executioner "$@"; }
open_count() { # queue task-substring
  awk '/^## Open/{f=1; next} f' "$1" | grep -c '^- \[ \]' || true
}

# ============================ Q: queue_attention (DoD 1) ============================
QF="$TMP/q/q1.md"
qq --task T --state human_only --trigger H1 --source orchestrator --run-id r1 --reason "needs spend ok"
eq "Q1 human_only with H1 exits 0" "$RC" 0
has "Q1 stdout starts with queued:" "$OUT" "queued: "
case "$OUT" in "queued: "*) pass "Q1 stdout prefix" ;; *) fail "Q1 stdout prefix ($OUT)" ;; esac
eq "Q1 line shape" "$(grep -cE '^- \[ \] \[\[T\]\] \| state: human_only \| trigger: H1 \| source: orchestrator \| run_id: r1 \| queued: [0-9TZ:-]+ \| reason: .+$' "$QF")" 1

for t in H2 H3 H4; do
  qq --task "T$t" --state human_only --trigger "$t" --source orchestrator --run-id "r$t" --reason "why $t"
  eq "Q2 $t exits 0" "$RC" 0
  eq "Q2 $t line carries trigger" "$(grep -cF -- "- [ ] [[T$t]] | state: human_only | trigger: $t | source: orchestrator | run_id: r$t | queued: " "$QF")" 1
done

SHAQ="$(shof "$QF")"
qq --task T3x --state human_only --source orchestrator --run-id r3x --reason why
eq "Q3 human_only without trigger exits 3" "$RC" 3
has "Q3 message" "$ERR" "E3: --state human_only requires --trigger"
eq "Q3 queue unchanged" "$(shof "$QF")" "$SHAQ"

for bad in H5 h1 "" "H1 | state: close_gate"; do
  qq --task T4x --state human_only --trigger "$bad" --source orchestrator --run-id r4x --reason why
  eq "Q4 trigger '$bad' exits 3" "$RC" 3
  eq "Q4 trigger '$bad' queue unchanged" "$(shof "$QF")" "$SHAQ"
done
qq --task T4x --state human_only --trigger H5 --source orchestrator --run-id r4x --reason why
has "Q4 invalid message" "$ERR" "E3: invalid --trigger 'H5' (allowed: H1 H2 H3 H4)"

qq --task T5 --state spec_gate --trigger H1 --source orchestrator --run-id r5 --reason why
eq "Q5 trigger with another state exits 3" "$RC" 3
has "Q5 message" "$ERR" "E3: --trigger is only valid with --state human_only"
eq "Q5 queue unchanged" "$(shof "$QF")" "$SHAQ"

QF="$TMP/q/q6.md"
for st in spec_gate close_gate retries_exhausted no_progress orphaned_lock panel_escalate retro_promote drift_conflict publish_gate; do
  qq --task "S6_$st" --state "$st" --source orchestrator --run-id r6 --reason why
  eq "Q6 $st exits 0" "$RC" 0
  eq "Q6 $st old shape" "$(grep -cE "^- \[ \] \[\[S6_$st\]\] \| state: $st \| source: orchestrator \| run_id: r6 \| queued: [0-9TZ:-]+ \| reason: why\$" "$QF")" 1
done
# the seeded template header documents the field, so look only at entry lines
eq "Q6 no legacy entry line has trigger" "$(awk '/^## Open/{f=1; next} f' "$QF" | grep -c 'trigger:' || true)" 0

QF="$TMP/q/q7.md"
qq --task T7 --state human_only --trigger H1 --source orchestrator --run-id r7 --reason why
qq --task T7 --state human_only --trigger H2 --source orchestrator --run-id r7 --reason why
eq "Q7 repeat with another trigger exits 0" "$RC" 0
case "$OUT" in "no-op:"*) pass "Q7 prints no-op" ;; *) fail "Q7 prints no-op ($OUT)" ;; esac
eq "Q7 exactly one open line" "$(awk '/^## Open/{f=1; next} f' "$QF" | grep -cF '[[T7]]')" 1
eq "Q7 first trigger kept" "$(grep -cF 'state: human_only | trigger: H1 |' "$QF")" 1

run "$VS/resolve_attention.sh" --task T7 --state human_only --run-id r7 --resolution wont_fix --source-persona Executioner --queue-file "$QF"
eq "Q8 resolve exits 0" "$RC" 0
eq "Q8 line checked and trigger kept" "$(grep -cF -- '- [x] [[T7]] | state: human_only | trigger: H1 | source: orchestrator | run_id: r7 | queued: ' "$QF")" 1
eq "Q8 no open line left" "$(open_count "$QF")" 0

# Q9: route verdict reads the state token after the trigger-bearing line
mkdir -p "$V/02_Tasks/Proj"
printf -- '---\nproject: [[Proj]]\nstatus: in_progress\ntype: task\norchestrator_run_id: run-DEAD\n---\n# H\n' > "$V/02_Tasks/Proj/H.md"
QF="$TMP/q/q9.md"
qq --task H --state human_only --trigger H4 --source orchestrator --run-id run-DEAD --reason creds
run "$VS/stale_lock_scan.sh" --project Proj --live-run-id run-LIVE --route --queue-file "$QF"
eq "Q9 route escalates on human_only" "$OUT" "escalated${TAB}H${TAB}human_only"

# Q10 RED: the pre-change atom refuses both
if git -C "$REPO_ROOT" cat-file -e "$RED_REF^{commit}" 2>/dev/null; then
  RV="$TMP/redv"; mkdir -p "$RV/.scripts"
  cp "$REPO_ROOT/.scripts/persona_check.sh" "$REPO_ROOT/.scripts/emit_telemetry.sh" "$RV/.scripts/"
  git -C "$REPO_ROOT" show "$RED_REF:.scripts/queue_attention.sh" > "$RV/.scripts/queue_attention.sh"
  git -C "$REPO_ROOT" show "$RED_REF:.scripts/stale_lock_scan.sh" > "$RV/.scripts/stale_lock_scan.sh"
  chmod +x "$RV/.scripts/"*.sh
  cp "$V/.session_state.json" "$RV/"
  run "$RV/.scripts/queue_attention.sh" --task T --state human_only --source orchestrator --run-id r --reason why --source-persona Executioner --queue-file "$TMP/q/red.md"
  eq "Q10 RED: old atom refuses human_only" "$RC" 3
  run "$RV/.scripts/queue_attention.sh" --task T --state spec_gate --trigger H1 --source orchestrator --run-id r --reason why --source-persona Executioner --queue-file "$TMP/q/red.md"
  eq "Q10 RED: old atom refuses --trigger" "$RC" 3
  RED_OK=1
else
  RED_OK=0
  fail "Q10 RED ref $RED_REF does not resolve"
fi

# ============================ S: sweep_attention (DoD 2) ============================
QTS="2026-11-01T00:00:00Z"
ent() { # task state run [trigger]
  if [ -n "${4:-}" ]; then
    printf -- '- [ ] [[%s]] | state: %s | trigger: %s | source: orchestrator | run_id: %s | queued: %s | reason: r %s\n' "$1" "$2" "$4" "$3" "$QTS" "$3"
  else
    printf -- '- [ ] [[%s]] | state: %s | source: orchestrator | run_id: %s | queued: %s | reason: r %s\n' "$1" "$2" "$3" "$QTS" "$3"
  fi
}
SENT_ABOVE='- [ ] [[A1]] | state: spec_gate | source: x | run_id: above | queued: q | reason: above open'
SENT_AFTER='- [ ] [[A1]] | state: spec_gate | source: x | run_id: after | queued: q | reason: after heading'
write_main_queue() { # path
  {
    echo "# Needs Attention"
    echo '- [ ] [[<task>]] | state: <state> | source: <source> | run_id: <run_id> | queued: <ISO8601> | reason: <reason>'
    echo "$SENT_ABOVE"
    echo "## Open"
    ent A1 spec_gate rA1
    ent A1d close_gate rA1d
    ent A1d close_gate rA1d
    ent "C1.2 Alpha - beta" retries_exhausted rC1
    ent HO human_only rHO H1
    ent A2 spec_gate rA2
    ent A3 panel_escalate rA3
    ent A4 spec_gate rA4
    ent O1 orphaned_lock rO1
    ent O2 orphaned_lock rO2
    ent O3 orphaned_lock rO3
    ent O5 orphaned_lock rO5
    ent O4 orphaned_lock rO4
    ent L1 close_gate rL1
    echo "- [x] [[CK]] | state: close_gate | source: orchestrator | run_id: rCK | queued: $QTS | reason: r | resolved: fixed_code | resolved_at: 2026-11-02T00:00:00Z"
    echo "## Resolved"
    echo "$SENT_AFTER"
  } > "$1"
}
NOTE_A="sweep: task archived as done"
NOTE_B="sweep: orphaned_lock task no longer in_progress"

fp_lines() {
  local root="$1" f
  { find "$root/02_Tasks" -type f -name '*.md'; find "$root/99_Archive/Tasks" -type f -name '*.md'; } 2>/dev/null | while IFS= read -r f; do
    printf '%s\t%s\n' "${f#"$root"/}" "$(awk '/^---$/{c++; if(c==2)exit; next} c==1 && /^status:/{print; exit}' "$f")"
  done | LC_ALL=C sort
}
fp_sha() { fp_lines "$1" | shasum | cut -d' ' -f1; }

SQ="$TMP/q/sweep.md"; write_main_queue "$SQ"; cp "$SQ" "$TMP/q/sweep.before"
FP0="$(fp_sha "$V")"
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$SQ"
S_OUT="$OUT"; S_ERR="$ERR"
eq "S1 exit 0" "$RC" 0
EXPECT="$(printf '%s\n' \
  "swept${TAB}A1${TAB}spec_gate${TAB}rA1${TAB}archived_done" \
  "swept${TAB}A1d${TAB}close_gate${TAB}rA1d${TAB}archived_done" \
  "swept${TAB}A1d${TAB}close_gate${TAB}rA1d${TAB}archived_done" \
  "swept${TAB}C1.2 Alpha - beta${TAB}retries_exhausted${TAB}rC1${TAB}archived_done" \
  "swept${TAB}HO${TAB}human_only${TAB}rHO${TAB}archived_done" \
  "swept${TAB}O1${TAB}orphaned_lock${TAB}rO1${TAB}orphan_not_in_progress" \
  "swept${TAB}O3${TAB}orphaned_lock${TAB}rO3${TAB}archived_done" \
  "swept${TAB}O5${TAB}orphaned_lock${TAB}rO5${TAB}orphan_not_in_progress" | LC_ALL=C sort)"
eq "S1 swept set and rules" "$(printf '%s\n' "$S_OUT" | grep "^swept${TAB}" | LC_ALL=C sort)" "$EXPECT"
eq "S2 summary" "$(printf '%s\n' "$S_OUT" | tail -1)" "sweep: resolved=8 skipped=1 failed=0"
eq "S2 skip line for the task without a file" "$S_ERR" "skip${TAB}O4${TAB}orphaned_lock${TAB}rO4${TAB}task_not_found"

RE_TAIL=' \| resolved: duplicate \| resolved_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| note: '
resolved_ok() { # queue task state run note
  local l re
  re="$RE_TAIL$5\$"
  while IFS= read -r l; do
    [[ "$l" =~ $re ]] && return 0
  done < <(grep -F -- "- [x] [[$2]] | state: $3 " "$1" | grep -F -- " run_id: $4 ")
  return 1
}
S3=0
for row in "A1|spec_gate|rA1|$NOTE_A" "A1d|close_gate|rA1d|$NOTE_A" "C1.2 Alpha - beta|retries_exhausted|rC1|$NOTE_A" \
           "HO|human_only|rHO|$NOTE_A" "O1|orphaned_lock|rO1|$NOTE_B" "O3|orphaned_lock|rO3|$NOTE_A" "O5|orphaned_lock|rO5|$NOTE_B"; do
  IFS='|' read -r t s r n <<EOF
$row
EOF
  resolved_ok "$SQ" "$t" "$s" "$r" "$n" || { S3=$((S3 + 1)); echo "  S3 miss: $row"; }
done
eq "S3 resolved suffixes (class duplicate, timestamp, rule note)" "$S3" 0
eq "S3 both A1d lines checked" "$(grep -cF -- '- [x] [[A1d]] | state: close_gate ' "$SQ")" 2
eq "S3 HO keeps its trigger" "$(grep -cF -- '- [x] [[HO]] | state: human_only | trigger: H1 | ' "$SQ")" 1

cmp_out="$(awk 'NR==FNR {a[NR]=$0; n=NR; next} {b[FNR]=$0; m=FNR}
  END {
    ch=0; bad=0
    for (i=1;i<=n;i++) if (a[i]!=b[i]) {
      ch++
      if (substr(a[i],1,6)!="- [ ] " || substr(b[i],1,6)!="- [x] " || index(b[i], substr(a[i],7) " | resolved: duplicate | resolved_at: ")!=7) bad++
    }
    print n, m, ch, bad
  }' "$TMP/q/sweep.before" "$SQ")"
eq "S4 line count same, 8 lines changed, all changes are candidate flips" "$cmp_out" "$(wc -l < "$TMP/q/sweep.before" | tr -d ' ') $(wc -l < "$SQ" | tr -d ' ') 8 0"
eq "S4 line above Open untouched" "$(grep -cFx -- "$SENT_ABOVE" "$SQ")" 1
eq "S4 line after Resolved untouched" "$(grep -cFx -- "$SENT_AFTER" "$SQ")" 1

SHA_S="$(shof "$SQ")"
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$SQ"
eq "S5 second run exit 0" "$RC" 0
eq "S5 second run summary" "$OUT" "sweep: resolved=0 skipped=1 failed=0"
eq "S5 queue unchanged by second run" "$(shof "$SQ")" "$SHA_S"
eq "S6 task status fingerprint unchanged" "$(fp_sha "$V")" "$FP0"

# S7: a reason text that claims another entry's triple must not get that entry resolved
SP="$TMP/q/spoof.md"
{
  echo "## Open"
  echo "- [ ] [[SP]] | state: close_gate | source: orchestrator | run_id: rSP | queued: $QTS | reason: claims [[A1]] | state: spec_gate | run_id: fxA1 tail"
  echo "- [ ] [[A1]] | state: spec_gate | source: orchestrator | run_id: fxA1 | queued: $QTS | reason: real"
} > "$SP"
SHA_SP="$(shof "$SP")"
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$SP"
eq "S7 exit 0" "$RC" 0
eq "S7 ambiguous skip on stderr" "$ERR" "skip${TAB}A1${TAB}spec_gate${TAB}fxA1${TAB}ambiguous_match"
eq "S7 summary" "$OUT" "sweep: resolved=0 skipped=1 failed=0"
eq "S7 both lines stay unchecked, queue byte-identical" "$(shof "$SP")" "$SHA_SP"
cp "$SP" "$TMP/q/spoof.red"
run "$VS/resolve_attention.sh" --task A1 --state spec_gate --run-id fxA1 --resolution duplicate --source-persona Executioner --queue-file "$TMP/q/spoof.red"
eq "S7 RED: a direct resolve call exits 0" "$RC" 0
eq "S7 RED: a direct resolve call flips the spoof line" "$(grep -cF -- '- [x] [[SP]] | state: close_gate' "$TMP/q/spoof.red")" 1

# S8
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$TMP/q/nope.md"
eq "S8 missing queue exits 0" "$RC" 0
eq "S8 missing queue summary" "$OUT" "sweep: resolved=0 skipped=0 failed=0"
if [ -e "$TMP/q/nope.md" ]; then fail "S8 queue file was created"; else pass "S8 no queue file created"; fi

# S9
run "$VS/sweep_attention.sh" --source-persona Architect --queue-file "$SQ"
eq "S9 Architect exits 4" "$RC" 4
run "$VS/sweep_attention.sh" --queue-file "$SQ"
eq "S9 missing --source-persona exits 3" "$RC" 3
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$SQ" --bogus
eq "S9 unknown arg exits 3" "$RC" 3

# S10: resolve_attention fails, the sweep reports it and writes nothing itself
V2="$TMP/v2 space"; mk_vault "$V2"
printf '#!/bin/bash\nexit 1\n' > "$V2/.scripts/resolve_attention.sh"; chmod +x "$V2/.scripts/resolve_attention.sh"
Q10="$TMP/q/s10.md"; write_main_queue "$Q10"; SHA10="$(shof "$Q10")"
run "$V2/.scripts/sweep_attention.sh" --source-persona Executioner --queue-file "$Q10"
eq "S10 exits 1 when resolve fails" "$RC" 1
has "S10 stderr has a failed line" "$ERR" "failed${TAB}A1${TAB}spec_gate${TAB}rA1${TAB}rc=1"
has "S10 summary counts failures" "$(printf '%s\n' "$OUT" | tail -1)" "failed=8"
eq "S10 queue unchanged" "$(shof "$Q10")" "$SHA10"

# S12: the only queue writer is resolve_attention.sh
V3="$TMP/v3 space"; mk_vault "$V3"
CALLS="$TMP/calls.log"; : > "$CALLS"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "$CALLS_LOG"\nexit 0\n' > "$V3/.scripts/resolve_attention.sh"; chmod +x "$V3/.scripts/resolve_attention.sh"
Q12="$TMP/q/s12.md"; write_main_queue "$Q12"; SHA12="$(shof "$Q12")"
CALLS_LOG="$CALLS" run "$V3/.scripts/sweep_attention.sh" --source-persona Executioner --queue-file "$Q12"
S12_OUT="$OUT"
eq "S12a queue unchanged, the sweep wrote nothing itself" "$(shof "$Q12")" "$SHA12"
want_call() { # task state run rule
  local n="$NOTE_A"; [ "$4" = orphan_not_in_progress ] && n="$NOTE_B"
  printf -- '--task %s --state %s --run-id %s --resolution duplicate --note %s --source-persona Executioner --queue-file %s\n' "$1" "$2" "$3" "$n" "$Q12"
}
WANT_CALLS="$(
  while IFS="$TAB" read -r _ t s r rule; do want_call "$t" "$s" "$r" "$rule"; done <<EOF
$EXPECT
EOF
)"
eq "S12b one recorded call per expected candidate (A1d twice)" "$(LC_ALL=C sort "$CALLS")" "$(printf '%s\n' "$WANT_CALLS" | LC_ALL=C sort)"
eq "S12b call count" "$(wc -l < "$CALLS" | tr -d ' ')" 8
SWEPT_CALLS="$(printf '%s\n' "$S12_OUT" | grep "^swept${TAB}" | while IFS="$TAB" read -r _ t s r rule; do want_call "$t" "$s" "$r" "$rule"; done)"
eq "S12c swept lines match the calls one for one" "$(printf '%s\n' "$SWEPT_CALLS" | LC_ALL=C sort)" "$(LC_ALL=C sort "$CALLS")"
# S12r RED: a sweep that flips the line itself changes the queue, so S12a can tell
cat > "$TMP/mutline" <<'EOF'
  T="- [ ] [[$task]] | state: $state " awk 'index($0,ENVIRON["T"])==1 && !d {sub(/^- \[ \]/,"- [x]"); d=1} {print}' "$QUEUE" > "$QUEUE.m" && mv "$QUEUE.m" "$QUEUE"
EOF
if awk -v mf="$TMP/mutline" 'index($0, "resolve_attention.sh\" \"${args[@]}\"") {while ((getline l < mf) > 0) print l; close(mf); n++; next} {print} END {exit (n != 1)}' \
     "$V3/.scripts/sweep_attention.sh" > "$V3/.scripts/sweep_mut.sh"; then
  chmod +x "$V3/.scripts/sweep_mut.sh"
  Q12R="$TMP/q/s12r.md"; write_main_queue "$Q12R"; SHA12R="$(shof "$Q12R")"
  CALLS_LOG="$CALLS" run "$V3/.scripts/sweep_mut.sh" --source-persona Executioner --queue-file "$Q12R"
  if [ "$(shof "$Q12R")" != "$SHA12R" ]; then pass "S12r RED: a direct in-place flip changes the queue sha"; else fail "S12r RED: mutant did not change the queue"; fi
else
  fail "S12r RED: the sed mutation did not apply"
fi

# S11: names with a backslash cannot round-trip through awk -v in resolve_attention.sh
mk "$V/99_Archive/Tasks/2026/P/Back\\slash.md" done
Q11="$TMP/q/s11.md"
{ echo "## Open"; ent 'Back\slash' spec_gate rBS; } > "$Q11"; SHA11="$(shof "$Q11")"
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$Q11"
eq "S11 exit 0" "$RC" 0
eq "S11 unsupported_name skip" "$ERR" "skip${TAB}Back\\slash${TAB}spec_gate${TAB}rBS${TAB}unsupported_name"
eq "S11 entry stays open, queue unchanged" "$(shof "$Q11")" "$SHA11"

# S13: resolve_attention.sh strips one leading [[ from --task, so a parsed name starting
# with [[ would flip the earlier [[X]] line instead (live X in progress, archived-done [[X)
V4="$TMP/v4 space"; mk_vault "$V4"
mk "$V4/02_Tasks/P/X.md" in_progress
mk "$V4/99_Archive/Tasks/2026/P/[[X.md" done
write_s13_queue() { # path
  { echo "## Open"; ent X spec_gate r1; ent '[[X' spec_gate r1; } > "$1"
}
Q13="$TMP/q/s13.md"; write_s13_queue "$Q13"; SHA13="$(shof "$Q13")"
run "$V4/.scripts/sweep_attention.sh" --source-persona Executioner --queue-file "$Q13"
eq "S13 exit 0" "$RC" 0
eq "S13 [[-prefixed name reported unsupported_name" "$ERR" "skip${TAB}[[X${TAB}spec_gate${TAB}r1${TAB}unsupported_name"
eq "S13 summary" "$OUT" "sweep: resolved=0 skipped=1 failed=0"
eq "S13 live X entry stays open, queue unchanged" "$(shof "$Q13")" "$SHA13"
run "$V4/.scripts/sweep_attention.sh" --source-persona Executioner --queue-file "$Q13"
eq "S13 second run: same skip" "$ERR" "skip${TAB}[[X${TAB}spec_gate${TAB}r1${TAB}unsupported_name"
eq "S13 second run changes nothing" "$(shof "$Q13")" "$SHA13"
# S13r RED: without the new case the same fixture flips the live X line
if awk 'index($0, "case \"$task\" in \"[[\"*)") {n++; next} {print} END {exit (n != 1)}' \
     "$V4/.scripts/sweep_attention.sh" > "$V4/.scripts/sweep_mut.sh"; then
  chmod +x "$V4/.scripts/sweep_mut.sh"
  Q13R="$TMP/q/s13r.md"; write_s13_queue "$Q13R"
  run "$V4/.scripts/sweep_mut.sh" --source-persona Executioner --queue-file "$Q13R"
  has "S13r RED: mutant reports the entry swept" "$OUT" "swept${TAB}[[X${TAB}spec_gate${TAB}r1"
  eq "S13r RED: mutant flips the live X line" "$(grep -c '^- \[x\] \[\[X\]\]' "$Q13R")" 1
  eq "S13r RED: mutant leaves the [[[[X line open" "$(grep -c '^- \[ \] \[\[\[\[X\]\]' "$Q13R")" 1
else
  fail "S13r RED: the mutation did not apply"
fi

# ============================ L: stale_lock_scan --host-project (DoD 3) ============================
mkdir -p "$V/02_Tasks/ProjL"
printf -- '---\nproject: [[ProjL]]\nstatus: in_progress\ntype: task\norchestrator_run_id: run-DEAD\n---\n# Orph\n' > "$V/02_Tasks/ProjL/Orph.md"
scan() { run "$VS/stale_lock_scan.sh" --project ProjL --live-run-id run-LIVE "$@"; }
scan;                          BASE_OUT="$OUT"; eq "L0 baseline prints the orphan" "$BASE_OUT" "Orph"
scan --host-project ProjL;     eq "L1 host equals project prints the same orphans" "$OUT" "$BASE_OUT"
scan --host-project Other;     eq "L2 other host: empty stdout" "$OUT" ""; eq "L2 exit 0" "$RC" 0; eq "L2 empty stderr" "$ERR" ""
run "$VS/stale_lock_scan.sh" --project Missing --live-run-id run-LIVE --host-project Other
eq "L3 missing tasks dir with another host: exit 0" "$RC" 0; eq "L3 no stdout" "$OUT" ""; eq "L3 no stderr" "$ERR" ""
run "$VS/stale_lock_scan.sh" --project Missing --live-run-id run-LIVE
eq "L3 same call without the flag exits 2" "$RC" 2
QL="$TMP/q/l.md"; : > "$QL"
run "$VS/stale_lock_scan.sh" --project ProjL --live-run-id run-LIVE --route --queue-file "$QL"; ROUTE0="$OUT"
run "$VS/stale_lock_scan.sh" --project ProjL --live-run-id run-LIVE --route --queue-file "$QL" --host-project Other
eq "L4 --route ignores --host-project" "$OUT" "$ROUTE0"
eq "L4 route verdict is a resume" "$ROUTE0" "resume${TAB}Orph${TAB}run-DEAD"
scan --host-project "";        eq "L5 empty --host-project prints the same output" "$OUT" "$BASE_OUT"
if [ "${RED_OK:-0}" = 1 ]; then
  run "$RV/.scripts/stale_lock_scan.sh" --project ProjL --live-run-id run-LIVE --tasks-dir "$V/02_Tasks/ProjL" --host-project Other
  eq "L6 RED: the old scan rejects --host-project with exit 2" "$RC" 2
else
  fail "L6 RED ref $RED_REF does not resolve"
fi

# ============================ T: template (DoD 4) ============================
TPL="$V/00_Templates/Needs_Attention_Template.md"
TPL_TEXT="$(cat "$TPL")"
for needle in 'human_only' \
  '- [ ] [[<task>]] | state: human_only | trigger: <H1|H2|H3|H4> | source: <source> | run_id: <run_id> | queued: <ISO8601> | reason: <reason>' \
  'H1 spend' 'H2 irreversible external action' 'H3 business pivot' 'H4 owner hands or credentials' 'sweep_attention.sh'; do
  has "T1 template has: $needle" "$TPL_TEXT" "$needle"
done
eq "T2 last non-empty line is ## Open" "$(grep -v '^[[:space:]]*$' "$TPL" | tail -1)" "## Open"
eq "T2 no entry line outside a fenced block above Open" "$(awk '/^```/{fence=!fence; next} /^## Open/{exit} !fence && /^- \[ \] \[\[/{n++} END{print n+0}' "$TPL")" 0
QF="$TMP/q/t3.md"
qq --task T3Task --state spec_gate --source orchestrator --run-id rT3 --reason seeded
eq "T3 seeding exits 0" "$RC" 0
eq "T3 seeded queue has exactly one unchecked line after Open" "$(open_count "$QF")" 1
eq "T3 seeded queue keeps the template header" "$(grep -c '^## Entry schema' "$QF")" 1
run "$VS/sweep_attention.sh" --source-persona Executioner --queue-file "$QF"
eq "T3 sweep of a seeded queue: resolved=0" "$(printf '%s\n' "$OUT" | tail -1 | grep -o 'resolved=[0-9]*')" "resolved=0"
if [ "${RED_OK:-0}" = 1 ]; then
  eq "T4 RED: the old template lacks human_only" "$(git -C "$REPO_ROOT" show "$RED_REF:00_Templates/Needs_Attention_Template.md" | grep -c 'human_only' || true)" 0
else
  fail "T4 RED ref $RED_REF does not resolve"
fi

# ============================ G: live queue sha, last step ============================
SHA1="$(shof "$LQ")"
eq "G1 live Needs_Attention.md bytes unchanged" "$SHA1" "$SHA0"

if [ "$FAILS" -eq 0 ]; then echo "HUMAN_ONLY: OK"; exit 0; fi
echo "$FAILS check(s) failed"
exit 1
