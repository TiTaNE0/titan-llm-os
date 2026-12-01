#!/usr/bin/env bash
# Live post-sweep state (read only). Pins the 2026-11-30 snapshot (28 swept, 8 open), so it is gated:
# it runs only with ACC_SKIP_GATEWAY=1 AND ACC_LIVE_SWEEP=1, otherwise it reports SKIP and exits 0 (the
# snapshot goes stale legitimately once those 8 tasks close). Uses its own parser, not the gateway's.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
if [ "${ACC_SKIP_GATEWAY:-}" != 1 ] || [ "${ACC_LIVE_SWEEP:-}" != 1 ]; then echo "SKIP: live post-sweep checks need ACC_LIVE_SWEEP=1"; echo PASS; exit 0; fi
unset TELEMETRY_DIR
Q="$VAULT/Needs_Attention.md"
[ -f "$Q" ] || { fail "live queue missing"; finish; }
SHA0="$(shasum "$Q" | cut -d' ' -f1)"
OPEN="$(awk '/^## Open/{f=1;next} f&&/^## /{exit} f' "$Q")"
field() { printf '%s' "$1" | awk -v k="$2" '{i=index($0,"| " k ": "); if(i){r=substr($0,i+length(k)+4); sub(/ .*/,"",r); print r}}'; }
name() { printf '%s' "$1" | sed 's/^- \[.\] \[\[//; s/\]\].*//'; }
status_of() { awk '/^---$/{c++; if(c==2)exit; next} c==1 && /^status:/{sub(/^status:[[:space:]]*/,""); print; exit}' "$1"; }
arch_status() { local f; f="$(find "$VAULT/99_Archive/Tasks" -type f -name "$1.md" | head -1)"; [ -n "$f" ] && status_of "$f"; }
live_status() { local f; f="$(find "$VAULT/02_Tasks" -type f -name "$1.md" | head -1)"; [ -n "$f" ] && status_of "$f"; }

# DoD 1 and 2 against the live queue
UNCH="$(printf '%s\n' "$OPEN" | grep '^- \[ \] \[\[')"
CHK="$(printf '%s\n' "$OPEN" | grep -F "| note: $SWEEP_NOTE")"
stale=0
while IFS= read -r l; do t="$(name "$l")"; [ -z "$(live_status "$t")" ] && [ "$(arch_status "$t")" = done ] && { stale=$((stale+1)); echo "stale: $t" >&2; }; done <<< "$UNCH"
eq "no open entry points at a task archived done" "$stale" 0
eq "exactly 8 open entries remain" "$(printf '%s\n' "$UNCH" | grep -c .)" 8
WANT_OPEN="Goal_Based_Inner_Loops|spec_gate|run-20260707T142150
C10.9 Invitation performance QA and docs sync|close_gate|run-20261106T172618Z
C10.9 Invitation performance QA and docs sync|orphaned_lock|run-20261107T162047Z
Publish privacy policy and support domain|spec_gate|run-20261119T051431Z
Add tap affordance to learning cards|spec_gate|run-20261120T105422Z
Fix privacy manifest install ID declaration|spec_gate|run-20261121T024608Z
Fix project.yml resources path entry|spec_gate|run-20261121T024608Z
First_Real_Intuiscale_Campaign_Killrate_And_Live_Data|spec_gate|run-20261121T075626Z"
GOT_OPEN="$(while IFS= read -r l; do printf '%s|%s|%s\n' "$(name "$l")" "$(field "$l" state)" "$(field "$l" run_id)"; done <<< "$UNCH" | LC_ALL=C sort)"
eq "the open set is exactly the 8 live-task entries" "$GOT_OPEN" "$(printf '%s\n' "$WANT_OPEN" | LC_ALL=C sort)"
eq "no open entry carries a resolved field (unchanged shape)" "$(printf '%s\n' "$UNCH" | grep -c '| resolved: ')" 0
while IFS= read -r l; do t="$(name "$l")"
  case "$(live_status "$t")" in blocked|delegated|todo) pass "open entry [[$t]] still has a live task in 02_Tasks" ;; *) fail "open entry [[$t]]: no live blocked/delegated/todo task (got '$(live_status "$t")')" ;; esac
done <<< "$UNCH"

eq "28 entries carry the sweep note" "$(printf '%s\n' "$CHK" | grep -c .)" 28
bad=0; notdone=0
while IFS= read -r l; do
  [[ "$l" == "- [x] "* ]] || bad=$((bad+1))
  [[ "$l" =~ \|\ resolved:\ duplicate\ \|\ resolved_at:\ [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\ \|\ note:\ task\ closed\ -\ archived\ as\ done\ \(Attention_Queue_Stale_Entry_Sweep\)$ ]] || bad=$((bad+1))
  [ "$(arch_status "$(name "$l")")" = done ] || notdone=$((notdone+1))
done <<< "$CHK"
eq "every swept line is checked with the exact script-written suffix (resolution duplicate, closed note)" "$bad" 0
eq "every swept entry belongs to a task archived with status done" "$notdone" 0
WANT_SWEPT="C7.3 SQLite volume and backup cron|close_gate|run-20261101T210812Z
C9.20 UI Overhaul performance|close_gate|run-20261105T102847Z
C10.1 Invitation contract and ADR|spec_gate|run-20261106T122205Z
C10.1 Invitation contract and ADR|close_gate|run-20261106T122205Z
C10.7 Invitation tenant assets and hero video|spec_gate|run-20261106T122205Z
C10.3 Invitation engine shell|spec_gate|run-20261106T122205Z
C10.3 Invitation engine shell|close_gate|run-20261106T122205Z
C10.7 Invitation tenant assets and hero video|close_gate|run-20261106T172618Z
C12.5 Games Catalog and Per-Stage Game Picker|close_gate|run-20261113T004151Z
Teaser widget follows host app language|spec_gate|run-20261114T230657Z
Mashov PIN gate real access control|spec_gate|run-20261116T081223Z
Mashov PIN gate real access control|close_gate|run-20261116T081223Z
Mashov app shell navigation for desktop phone and iPad|no_progress|run-20261116T081223Z
Admin event start time required and date edit keeps time|close_gate|run-20261116T150928Z
Replace hard-coded 62 percent peer claim on verdict|spec_gate|run-20261119T051917Z
Localize decimal separators in latency values|orphaned_lock|run-20261120T101739Z
C11.28 WebKit select height under the built CSS|spec_gate|run-20261121T024420Z
Content Security Policy and Public Launch Hardening|orphaned_lock|run-20261122T045700Z
Moderation_Foundation|orphaned_lock|run-20261122T045700Z
Native Dialog Migration for Overlays|orphaned_lock|run-20261122T063857Z
Moderation_Anthropic_Adapter|orphaned_lock|run-20261122T074206Z
Modern Web Guidance Wider Audit|orphaned_lock|run-20261122T100902Z
C15.5 Goods ownership - private libraries and a read-only starter catalog|orphaned_lock|run-20261126T173314Z
Rewrite intuiscale.app privacy policy to match the app|orphaned_lock|run-20261127T194939Z
Rewrite intuiscale.app privacy policy to match the app|orphaned_lock|run-20261127T195118Z
C17.7 Landing funnel events - first-party table server recorder and client emitter|orphaned_lock|run-20261129T123717Z
C17.8 Landing A Flip pass - first viewport pass flip and describe card|orphaned_lock|run-20261129T150615Z
Setup Vibe - Mistral Vibe CLI as a kit harness|orphaned_lock|run-20261129T150615Z"
GOT_SWEPT="$(while IFS= read -r l; do printf '%s|%s|%s\n' "$(name "$l")" "$(field "$l" state)" "$(field "$l" run_id)"; done <<< "$CHK" | LC_ALL=C sort)"
eq "the swept set is exactly the 28 snapshot entries (task / state / run id)" "$GOT_SWEPT" "$(printf '%s\n' "$WANT_SWEPT" | LC_ALL=C sort)"
eq "the re-escalated Modern Web Guidance entry has both lines checked" "$(printf '%s\n' "$OPEN" | grep -c '^- \[x\] \[\[Modern Web Guidance Wider Audit\]\] | state: orphaned_lock .*run_id: run-20261122T100902Z ')" 2

# the real gateway, strict mode, against the live vault (its own skip env is for aggregators only)
GRC=0; GOUT="$(cd "$VAULT" && bash tests/test_attention_stale_sweep.sh 2>&1)" || GRC=$?
eq "task gateway exits 0 on the live vault" "$GRC" 0
hasnt "gateway prints no FAIL: line" "$GOUT" "FAIL:"
eq "STALE_OPEN=0" "$(printf '%s\n' "$GOUT" | sed -n 's/^STALE_OPEN=//p')" 0
eq "SWEPT_COUNT=28" "$(printf '%s\n' "$GOUT" | sed -n 's/^SWEPT_COUNT=//p')" 28
eq "OPEN_REMAINING=8" "$(printf '%s\n' "$GOUT" | sed -n 's/^OPEN_REMAINING=//p')" 8

# DoD 4: nothing but the allowed files changed in the vault repo; the read-only checks changed no queue
eq "live queue untouched by this test" "$(shasum "$Q" | cut -d' ' -f1)" "$SHA0"
EXTRA="$(cd "$VAULT" && git status --porcelain --untracked-files=all | cut -c4- | LC_ALL=C sort -u | grep -vxF -e Welcome.md -e 05_Content/accounts/titan_proxy/channels/articles/LEDGER.md -e .scripts/resolve_attention.sh -e tests/test_attention_stale_sweep.sh -e tests/test_chain_consolidation.sh | grep -v '^tests/acceptance/Attention_Queue_Stale_Entry_Sweep/')"
eq "vault repo changes limited to the task files (plus pre-existing baseline)" "$EXTRA" ""
finish
