#!/usr/bin/env bash
# DoD 1 enabler: resolve_attention.sh must resolve a re-escalated triple (checked line above an unchecked
# identical one) instead of no-oping, without changing its other contracts (exit codes, persona gate).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
RA="--task Re --state orphaned_lock --run-id run-R"
mkq() { # <dir> : queue with checked line then unchecked identical line (plus a different state line)
  mkdir -p "$1"; cp -R "$SB/.scripts" "$1/.scripts"; cp "$SB/.session_state.json" "$1/"
  cat > "$1/Needs_Attention.md" <<EOQ
# Needs Attention
## Open
- [x] [[Re]] | state: orphaned_lock | source: orchestrator | run_id: run-R | queued: t1 | reason: r | resolved: fixed_code | resolved_at: 2026-11-22T01:00:00Z
- [ ] [[Re]] | state: orphaned_lock | source: orchestrator | run_id: run-R | queued: t2 | reason: r
- [ ] [[Re]] | state: close_gate | source: orchestrator | run_id: run-R | queued: t3 | reason: other state
EOQ
}
sandbox "$TMP/sb"
mkq "$TMP/a"
out="$("$TMP/a/.scripts/resolve_attention.sh" $RA --resolution duplicate --source-persona Executioner --note "$SWEEP_NOTE" 2>&1)"; rc=$?
eq "fixed script exits 0 on a re-escalated triple" "$rc" 0
case "$out" in resolved:*) pass "fixed script prints resolved:" ;; *) fail "fixed script output: $out" ;; esac
eq "the unchecked duplicate is flipped" "$(grep -c '^- \[x\] \[\[Re\]\] | state: orphaned_lock' "$TMP/a/Needs_Attention.md")" 2
eq "the different-state entry stays unchecked and unchanged" "$(grep -c '^- \[ \] \[\[Re\]\] | state: close_gate | source: orchestrator | run_id: run-R | queued: t3 | reason: other state$' "$TMP/a/Needs_Attention.md")" 1
out="$("$TMP/a/.scripts/resolve_attention.sh" $RA --resolution duplicate --source-persona Executioner 2>&1)"; rc=$?
eq "second identical call exits 0" "$rc" 0
has "second identical call is an idempotent no-op" "$out" "no-op"
eq "no-op leaves the queue stable (still two checked orphaned_lock lines)" "$(grep -c '^- \[x\] \[\[Re\]\] | state: orphaned_lock' "$TMP/a/Needs_Attention.md")" 2
out="$("$TMP/a/.scripts/resolve_attention.sh" --task Absent --state orphaned_lock --run-id run-R --resolution duplicate --source-persona Executioner 2>&1)"; rc=$?
eq "absent triple exits 3 (E3)" "$rc" 3
has "absent triple reports E3 no open entry" "$out" "E3: no open entry"
out="$("$TMP/a/.scripts/resolve_attention.sh" $RA --resolution duplicate --source-persona Planner 2>&1)"; rc=$?
eq "non-Executioner persona still exits 4" "$rc" 4
# two identical unchecked lines: one call flips only the first
mkdir -p "$TMP/b"; cp -R "$SB/.scripts" "$TMP/b/.scripts"; cp "$SB/.session_state.json" "$TMP/b/"
printf '# NA\n## Open\n- [ ] [[Re]] | state: orphaned_lock | run_id: run-R | queued: t | reason: x\n- [ ] [[Re]] | state: orphaned_lock | run_id: run-R | queued: t | reason: x\n' > "$TMP/b/Needs_Attention.md"
"$TMP/b/.scripts/resolve_attention.sh" $RA --resolution duplicate --source-persona Executioner >/dev/null 2>&1
eq "one call flips only the first of two identical open entries" "$(grep -c '^- \[x\]' "$TMP/b/Needs_Attention.md"):$(grep -c '^- \[ \]' "$TMP/b/Needs_Attention.md")" "1:1"
# RED control: the pre-fix script (git history of the sandbox) cannot resolve the re-escalated triple
mkq "$TMP/c"; git -C "$SB" show HEAD:.scripts/resolve_attention.sh > "$TMP/c/.scripts/resolve_attention.sh"; chmod +x "$TMP/c/.scripts/resolve_attention.sh"
out="$("$TMP/c/.scripts/resolve_attention.sh" $RA --resolution duplicate --source-persona Executioner 2>&1)"
has "RED control: pre-fix script no-ops on the re-escalated triple" "$out" "no-op"
eq "RED control: pre-fix script leaves the unchecked duplicate" "$(grep -c '^- \[ \] \[\[Re\]\] | state: orphaned_lock' "$TMP/c/Needs_Attention.md")" 1
finish
