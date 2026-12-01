#!/usr/bin/env bash
# DoD 2 edge handling: skip behaviour for odd names and spoofed lines, arguments, persona, missing queue.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
mkvault g

echo "-- spoof: a live task's line quotes another entry's triple in its reason"
Q="$TMP/sp.md"; A="$MV/99_Archive/Tasks/2026/P"; L="$MV/02_Tasks/P"
mk_task "$A/A1.md" done; mk_task "$L/Live.md" blocked
cat > "$Q" <<'EOQ'
# Needs Attention
## Open
- [ ] [[Live]] | state: close_gate | source: orchestrator | run_id: rl | queued: 2026-11-20T00:00:00Z | reason: x [[A1]] | state: spec_gate | run_id: fxA1 y
- [ ] [[A1]] | state: spec_gate | source: orchestrator | run_id: fxA1 | queued: 2026-11-20T00:00:00Z | reason: real
EOQ
S0="$(sha_of "$Q")"
out="$(sweep "$Q" 2>"$TMP/e")"; rc=$?
eq "exit 0" "$rc" 0
has "ambiguous_match is reported" "$(cat "$TMP/e")" "ambiguous_match"
eq "both lines stay unchecked and byte-identical" "$(sha_of "$Q")" "$S0"
eq "nothing resolved" "$out" "sweep: resolved=0 skipped=1 failed=0"
cp "$Q" "$TMP/sp2.md"
/bin/bash "$MV/.scripts/resolve_attention.sh" --task A1 --state spec_gate --run-id fxA1 --resolution duplicate --source-persona Executioner --queue-file "$TMP/sp2.md" >/dev/null 2>&1
has "RED control: a direct resolve would have flipped the spoof line" "$(sed -n 3p "$TMP/sp2.md")" "- [x] [[Live]]"

echo "-- spoof placed after the real line: the real entry is swept, the spoof line is left"
cat > "$Q" <<'EOQ'
## Open
- [ ] [[A1]] | state: spec_gate | source: orchestrator | run_id: fxA1 | queued: 2026-11-20T00:00:00Z | reason: real
- [ ] [[Live]] | state: close_gate | source: orchestrator | run_id: rl | queued: 2026-11-20T00:00:00Z | reason: x [[A1]] | state: spec_gate | run_id: fxA1 y
EOQ
out="$(sweep "$Q" 2>/dev/null)"
has "real entry swept" "$out" "swept${TAB}A1${TAB}spec_gate${TAB}fxA1${TAB}archived_done"
has "real line flipped" "$(sed -n 2p "$Q")" "- [x] [[A1]]"
has "spoof carrier line untouched" "$(sed -n 3p "$Q")" "- [ ] [[Live]]"

echo "-- backslash in a task name: skipped, stays open"
mk_task "$A/Back\\slash.md" done
cat > "$Q" <<'EOQ'
## Open
- [ ] [[Back\slash]] | state: spec_gate | source: orchestrator | run_id: bs | queued: 2026-11-20T00:00:00Z | reason: r
EOQ
S0="$(sha_of "$Q")"
out="$(sweep "$Q" 2>"$TMP/e")"; rc=$?
eq "exit 0" "$rc" 0
has "unsupported_name skip line" "$(cat "$TMP/e")" "unsupported_name"
eq "queue unchanged" "$(sha_of "$Q")" "$S0"
eq "summary" "$out" "sweep: resolved=0 skipped=1 failed=0"

echo "-- regex-special and spaced names are matched literally"
for n in 'R(1)+[x] *.md' 'Sp  ace' 'Ünï cödé'; do mk_task "$A/$n.md" done; done
cat > "$Q" <<'EOQ'
## Open
- [ ] [[R(1)+[x] *.md]] | state: spec_gate | source: orchestrator | run_id: rx | queued: 2026-11-20T00:00:00Z | reason: r
- [ ] [[Sp  ace]] | state: spec_gate | source: orchestrator | run_id: sp | queued: 2026-11-20T00:00:00Z | reason: r
- [ ] [[Ünï cödé]] | state: spec_gate | source: orchestrator | run_id: un | queued: 2026-11-20T00:00:00Z | reason: r
EOQ
out="$(sweep "$Q" 2>&1)"; rc=$?
eq "exit 0" "$rc" 0
eq "all three odd-but-legal names resolved" "$(printf '%s\n' "$out" | tail -1)" "sweep: resolved=3 skipped=0 failed=0"
eq "three flipped lines" "$(grep -c '^- \[x\]' "$Q")" 3

echo "-- entry whose run id is substring of another run id is resolved on its own triple only"
mk_task "$A/Pre.md" done
cat > "$Q" <<'EOQ'
## Open
- [ ] [[Pre]] | state: spec_gate | source: orchestrator | run_id: r1 | queued: 2026-11-20T00:00:00Z | reason: r
- [ ] [[Pre]] | state: spec_gate | source: orchestrator | run_id: r10 | queued: 2026-11-20T00:00:00Z | reason: r
EOQ
out="$(sweep "$Q" 2>&1)"; eq "both resolved (distinct triples)" "$(printf '%s\n' "$out" | tail -1)" "sweep: resolved=2 skipped=0 failed=0"
eq "two flipped" "$(grep -c '^- \[x\] \[\[Pre\]\]' "$Q")" 2

echo "-- missing queue file"
NQ="$TMP/none/missing.md"; mkdir -p "$TMP/none"
out="$(sweep "$NQ" 2>&1)"; rc=$?
eq "exit 0" "$rc" 0
eq "summary" "$out" "sweep: resolved=0 skipped=0 failed=0"
[ ! -e "$NQ" ] && pass "queue file not created" || fail "queue file was created"
eq "no stray files" "$(ls -A "$TMP/none" | wc -l | tr -d ' ')" 0

echo "-- empty Open section and queue with only checked entries"
printf '## Open\n- [x] [[A1]] | state: spec_gate | source: orchestrator | run_id: z | queued: 2026-11-20T00:00:00Z | reason: r | resolved: fixed_code | resolved_at: 2026-11-21T00:00:00Z\n' > "$Q"; S0="$(sha_of "$Q")"
out="$(sweep "$Q" 2>&1)"; eq "nothing to sweep" "$out" "sweep: resolved=0 skipped=0 failed=0"; eq "unchanged" "$(sha_of "$Q")" "$S0"

echo "-- arguments and persona"
sweep_raw() { /bin/bash "$MV/.scripts/sweep_attention.sh" "$@" >/dev/null 2>&1; }
sweep_raw --source-persona Architect --queue-file "$Q"; eq "Architect source persona exits 4" "$?" 4
sweep_raw --queue-file "$Q"; eq "missing --source-persona exits 3" "$?" 3
sweep_raw --source-persona Executioner --queue-file "$Q" --bogus; eq "unknown arg exits 3" "$?" 3
S0="$(sha_of "$Q")"; sweep_raw --source-persona Architect --queue-file "$Q"; eq "persona refusal leaves queue unchanged" "$(sha_of "$Q")" "$S0"
mkvault wp Architect; QW="$TMP/wp.md"; main_fixture "$MV" "$QW"; S0="$(sha_of "$QW")"
sweep_raw --source-persona Executioner --queue-file "$QW"; eq "live persona not Executioner exits 4" "$?" 4
eq "persona refusal queue unchanged" "$(sha_of "$QW")" "$S0"
out="$(/bin/bash "$MV/.scripts/sweep_attention.sh" --help 2>&1)"; rc=$?; eq "--help exits 0" "$rc" 0; has "usage names the flags" "$out" "--source-persona"
finish
