#!/usr/bin/env bash
# DoD 6: file name unchanged (wiki-links keep resolving), frontmatter version 2.1, dated changelog listing the
# v2.1 changes. Also: section numbering 1-15 intact and internal section references resolve.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
valid_date() { awk -v d="$1" 'BEGIN { if (d !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) exit 1
  y = substr(d,1,4)+0; m = substr(d,6,2)+0; dd = substr(d,9,2)+0
  dim = (m==2) ? ((y%4==0 && (y%100!=0 || y%400==0)) ? 29 : 28) : ((m==4||m==6||m==9||m==11) ? 30 : 31)
  exit !(m>=1 && m<=12 && dd>=1 && dd<=dim) }'; }
chk() {
  local f="$1" fm all cl dated date blk n w nlines
  all="$(cat "$f")"
  fm="$(awk 'NR==1 && /^---$/ {on=1; next} on && /^---$/ {exit} on' "$f")"
  [ "$(head -1 "$f")" = "---" ] && ok "frontmatter opens on line 1" || bad "frontmatter opens on line 1"
  [ "$(printf '%s\n' "$fm" | grep -c '^version:')" = 1 ] && ok "exactly one version key" || bad "exactly one version key"
  re  "frontmatter version is 2.1" "$fm" '^version: 2\.1$'
  for w in status created type supersedes; do re "frontmatter keeps $w" "$fm" "^$w:"; done
  re  "frontmatter keeps type: prd" "$fm" '^type: prd$'
  re  "title says v2.1" "$all" '^# PRD v2\.1: The Orchestrator Persona'
  re  "amendment note links the epic" "$all" '^> Amended in place to v2\.1 per \[\[Autonomy_Upgrade_v2_1_Epic\]\]'
  # headings 1..15 once each, in order
  nlines=""
  for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    w="$(grep -cE "^## $n\. " "$f")"; [ "$w" = 1 ] && ok "heading ## $n. appears once" || bad "heading ## $n. appears once ($w)"
  done
  for n in 4.1 4.2 4.3 4.4 4.5 4.6; do
    w="$(grep -cE "^### $n " "$f")"; [ "$w" = 1 ] && ok "heading ### $n appears once" || bad "heading ### $n appears once ($w)"
  done
  re "kernel-cited headings keep their prefixes" "$all" '^## 5\. Escalation'
  re "## 6 keeps its title" "$all" '^## 6\. Stale-Lock Recovery'
  re "## 8 keeps its title" "$all" '^## 8\. Constitutional Amendments'
  # internal § references resolve (integer refs to ## N., 4.x refs to ### 4.x; kernel-side decimals skipped)
  local refs r
  refs="$(printf '%s\n' "$all" | grep -oE '(kernel )?§ [0-9]+(\.[0-9]+)?' | grep -v '^kernel ' | sed 's/^§ //' | sort -u)"
  for r in $refs; do
    case "$r" in
      *.*) case "$r" in 4.*) grep -qE "^### $r " "$f" && ok "ref § $r resolves" || bad "ref § $r resolves";; esac ;;
      *)   grep -qE "^## $r\. " "$f" && ok "ref § $r resolves" || bad "ref § $r resolves" ;;
    esac
  done
  # changelog
  cl="$(sec "$f" '^## Changelog')"; nonempty "Changelog" "$cl"
  [ "$(grep -nE '^## ' "$f" | tail -1 | grep -c 'Changelog')" = 1 ] && ok "Changelog is the last section" || bad "Changelog is the last section"
  dated="$(printf '%s\n' "$cl" | grep -E '^- v2\.1 \([0-9]{4}-[0-9]{2}-[0-9]{2}\)')"
  nonempty "dated v2.1 changelog line" "$dated"
  date="$(printf '%s\n' "$dated" | head -1 | sed -E 's/^- v2\.1 \(([0-9-]+)\).*/\1/')"
  if valid_date "$date"; then ok "v2.1 date $date is a real calendar date"; else bad "v2.1 date [$date] is a real calendar date"; fi
  if [ "$date" \> "2026-11-27" ] || [ "$date" = "2026-11-28" ]; then ok "v2.1 date is not before the design approval (2026-11-28)"; else bad "v2.1 date [$date] not before 2026-11-28"; fi
  [ "$date" \> "$(date -u +%Y-%m-%d)" ] && bad "v2.1 date [$date] is in the future" || ok "v2.1 date is not in the future"
  blk="$(printf '%s\n' "$cl" | awk '/^- v2\.1 \(/ {on=1; next} on && /^- / {exit} on')"
  n="$(printf '%s\n' "$blk" | grep -cE '^[[:space:]]+- ')" || true
  [ "${n:-0}" = 6 ] && ok "v2.1 block lists exactly six changes" || bad "v2.1 block lists exactly six changes (${n:-0})"
  rei "change: resolution ladder, caps, council (4.3)" "$blk" '^[[:space:]]+- .*resolution ladder.*cap.*council.*4\.3'
  rei "change: spec and close gates routed (4.4, 4.5)" "$blk" '^[[:space:]]+- .*spec gate.*close gate.*ladder.*4\.4.*4\.5'
  rei "change: queue human_only and retro_promote (5)" "$blk" '^[[:space:]]+- .*human_only.*retro_promote.*§ 5'
  rei "change: orphaned_lock, host routing unchanged (6)" "$blk" '^[[:space:]]+- .*orphaned_lock.*host holder routing unchanged.*§ 6'
  rei "change: Non-Goals lifted (11)" "$blk" '^[[:space:]]+- .*Non-Goals.*two non-goals lifted.*§ 11'
  rei "change: new sections 12-15" "$blk" '^[[:space:]]+- .*Lanes.*Housekeeping.*Responsibility Matrix.*Decision Memory.*§ 12-15'
  re  "v2 history line kept with its date" "$cl" '^- v2 \(2026-06-12\): initial rewrite superseding v1\.'
}
chk "$PRD"
# File name: unchanged, no renamed siblings, and the wiki-links in the kernel still resolve.
[ -f "$VAULT/00_Inbox/Orchestrator_PRD_v2.md" ] && ok "00_Inbox/Orchestrator_PRD_v2.md exists" || bad "00_Inbox/Orchestrator_PRD_v2.md exists"
extra="$(find "$VAULT/00_Inbox" -maxdepth 1 -iname 'Orchestrator_PRD_v2[._]1*' -o -maxdepth 1 -iname 'Orchestrator_PRD_v2.1*' | tr '\n' ' ')"
[ -z "$extra" ] && ok "no renamed v2.1 PRD file in 00_Inbox" || bad "renamed PRD file(s): $extra"
link_check() { # <vault-root>: every [[Orchestrator_PRD_v2...]] link in kernel docs targets the stem and the file exists
  local root="$1" files l stem hits
  files="$(grep -rlF '[[Orchestrator_PRD_v2' "$root/03_Brain" "$root/00_Templates" 2>/dev/null)"
  for need in System_Agents.md Tool_Registry.md Agent_Roles.md Context_Injection_Protocol.md; do
    printf '%s\n' "$files" | grep -q "/$need$" && ok "$need links [[Orchestrator_PRD_v2]]" || bad "$need links [[Orchestrator_PRD_v2]]"
  done
  hits="$(printf '%s\n' "$files" | while IFS= read -r x; do [ -n "$x" ] && grep -hoE '\[\[Orchestrator_PRD_v2[^]]*\]\]' "$x"; done | sort -u)"
  while IFS= read -r l; do
    [ -z "$l" ] && continue
    stem="$(printf '%s' "$l" | sed -E 's/^\[\[//; s/\]\]$//; s/[|#].*$//')"
    if [ "$stem" = "Orchestrator_PRD_v2" ] && [ -f "$root/00_Inbox/$stem.md" ]; then ok "link $l resolves to 00_Inbox/$stem.md"; else bad "link $l resolves to 00_Inbox/$stem.md"; fi
  done <<<"$hits"
}
link_check "$VAULT"
# RED controls.
red "version 2.1 -> 2"                 chk "$(mut r1 's/^version: 2\.1$/version: 2/')"
red "changelog date impossible"        chk "$(mut r2 's/^- v2\.1 \([0-9-]+\)/- v2.1 (2026-13-45)/')"
red "changelog date in the future"     chk "$(mut r3 's/^- v2\.1 \([0-9-]+\)/- v2.1 (2099-01-01)/')"
red "one listed change dropped"        chk "$(mut r4 '/^  - New sections Lanes/d')"
red "v2 history line dropped"          chk "$(mut r5 '/^- v2 \(2026-06-12\)/d')"
red "frontmatter supersedes dropped"   chk "$(mut r6 '/^supersedes:/d')"
red "dangling section reference"       chk "$(mut r7 's/(§ 15)/(§ 19)/')"
red "section 13 heading removed"       chk "$(mut r8 's/^## 13\. Housekeeping/### Housekeeping/')"
red "duplicate section 5"              chk "$(mut r9 's/^## 11\. Non-Goals/## 5. Non-Goals/')"
# link_check RED: fixture vault where the kernel links a renamed target
mkdir -p "$TMP/fx/03_Brain" "$TMP/fx/00_Templates" "$TMP/fx/00_Inbox"
for n in System_Agents Tool_Registry Agent_Roles Context_Injection_Protocol; do echo '[[Orchestrator_PRD_v2.1]]' > "$TMP/fx/03_Brain/$n.md"; done
cp "$PRD" "$TMP/fx/00_Inbox/Orchestrator_PRD_v2_1.md"
QUIET=1; CHK=0; link_check "$TMP/fx"; n=$CHK; QUIET=0
[ "$n" -gt 0 ] && ok "RED renamed-file link target is detected ($n)" || bad "RED renamed-file link target is not detected"
finish
