#!/usr/bin/env bash
# DoD 4: no task status changes and nothing but the queue is written. The gateway fingerprint is the
# evidence the coordinator compares before and after the sweep, so it must also be sensitive to a change.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
sandbox "$TMP/sb"
others() { (cd "$SB" && find . -path ./.git -prune -o -type f ! -name Needs_Attention.md -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum | cut -d' ' -f1); }
files() { (cd "$SB" && find . -path ./.git -prune -o -print | LC_ALL=C sort | shasum | cut -d' ' -f1); }
gw; FP0="$(kv TASKS_STATUS_FP)"; N0="$(kv TASKS_COUNT)"; T0="$(tree_fp)"; O0="$(others)"; F0="$(files)"
H0="$(shasum "$SB/Needs_Attention.md" | cut -d' ' -f1)"; gw
eq "gateway is read-only on the queue (sha unchanged across a run)" "$(shasum "$SB/Needs_Attention.md" | cut -d' ' -f1)" "$H0"
sweep; gw
eq "sweep calls clean" "$SWEEP_BAD" 0
eq "TASKS_STATUS_FP identical before and after the sweep" "$(kv TASKS_STATUS_FP)" "$FP0"
eq "TASKS_COUNT identical before and after the sweep" "$(kv TASKS_COUNT)" "$N0"
eq "task files byte-identical under 02_Tasks and 99_Archive" "$(tree_fp)" "$T0"
eq "no file other than the queue changed (content)" "$(others)" "$O0"
eq "no file added or removed by the sweep (no stray temp files)" "$(files)" "$F0"
eq "queue itself did change (sweep not a no-op)" "$([ "$(shasum "$SB/Needs_Attention.md" | cut -d' ' -f1)" != "$H0" ] && echo changed)" changed
# sensitivity: a status change is detected by the fingerprint, a body change is not
sed -i '' 's/^status: done$/status: blocked/' "$SB/99_Archive/Tasks/2026/P/Done One.md"; gw
if [ "$(kv TASKS_STATUS_FP)" != "$FP0" ]; then pass "fingerprint detects a task status change"; else fail "fingerprint blind to status change"; fi
sed -i '' 's/^status: blocked$/status: done/' "$SB/99_Archive/Tasks/2026/P/Done One.md"; gw
eq "fingerprint returns when the status is restored" "$(kv TASKS_STATUS_FP)" "$FP0"
printf 'body edit\n' >> "$SB/02_Tasks/P/Live Todo.md"; gw
eq "fingerprint ignores body-only edits" "$(kv TASKS_STATUS_FP)" "$FP0"
mv "$SB/02_Tasks/P/Live Todo.md" "$TMP/gone.md"; gw
eq "TASKS_COUNT detects a removed task file" "$(kv TASKS_COUNT)" "$((N0 - 1))"
# resolve_attention writes only the queue: it names no repo path other than its own vault dir
eq "resolve_attention.sh references no project repo path" "$(grep -cE 'stagepass|Intuiscale|claude-agent-kit|AI_Workflow' "$VAULT/.scripts/resolve_attention.sh")" 0
finish
