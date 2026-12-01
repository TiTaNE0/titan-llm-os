#!/usr/bin/env bash
# DoD 4: write_task_section.sh accepts --section postmortem; Task_Template.md carries its anchor; a task file
# created before the change (no anchor) is handled in one defined way: the template block is inserted right
# before the COMPLETION SUMMARY header (EOF if absent) on first write. Temp vaults only.
. "$(dirname "$0")/_lib.sh"
TPL="$VAULT/00_Templates/Task_Template.md"
ANCH='<!-- write_task_section section=postmortem -->'
HDR='## 🧯 Postmortem'

# ---- template ----
eq "template holds the postmortem anchor exactly once" "$(grep -cF "$ANCH" "$TPL")" 1
l_vo="$(grep -nF '<!-- write_task_section section=verification_output -->' "$TPL" | cut -d: -f1)"
l_h="$(grep -nxF "$HDR" "$TPL" | cut -d: -f1)"
l_a="$(grep -nF "$ANCH" "$TPL" | cut -d: -f1)"
l_c="$(grep -n '^## .*COMPLETION SUMMARY' "$TPL" | cut -d: -f1)"
[ "$l_vo" -lt "$l_h" ] && [ "$l_h" -lt "$l_a" ] && [ "$l_a" -lt "$l_c" ] && ok "order: verification_output anchor < header < postmortem anchor < COMPLETION SUMMARY ($l_vo<$l_h<$l_a<$l_c)" || bad "template order wrong ($l_vo,$l_h,$l_a,$l_c)"
eq "template still has the four original anchors once each" "$(grep -cE '<!-- write_task_section section=(research_notes|spec|validator_report|verification_output) -->' "$TPL")" 4

# ---- lib_section knows the header ----
isT() { ( . "$VAULT/.scripts/lib_section.sh"; printf '%s\n' "$1" | awk "$SECTION_AWK"'{ print sec_is_template($0) }' ); }
for loc in C en_US.UTF-8 ""; do
  eq "sec_is_template('$HDR') = 1 under LC_ALL='$loc'" "$(LC_ALL="$loc" isT "$HDR")" 1
  eq "sec_is_template('## Postmortem: X') = 0 under LC_ALL='$loc'" "$(LC_ALL="$loc" isT '## Postmortem: X')" 0
done

# ranks: Postmortem 9, PM Decision 10, COMPLETION SUMMARY 11, Related Context 12; Spec stays 6 (commit_task.sh compares > 6)
rk() { ( . "$1/.scripts/lib_section.sh"; printf '%s\n' "$2" | awk "$SECTION_AWK"'{ print sec_tpl_idx($0) }' ); }
eq "rank Postmortem = 9" "$(rk "$VAULT" "$HDR")" 9
eq "rank COMPLETION SUMMARY = 11" "$(rk "$VAULT" '## 🏁 COMPLETION SUMMARY (Post-Mortem)')" 11
eq "rank Related Context = 12" "$(rk "$VAULT" '## 🔗 Related Context')" 12
eq "rank Spec still 6" "$(rk "$VAULT" '## 📐 Spec')" 6
eq "rank Verification Output still 8" "$(rk "$VAULT" '## 📊 Verification Output')" 8
mkdir -p "$TMP/redlib/.scripts"; red_script lib_section "$TMP/redlib/.scripts/lib_section.sh" || finish
eq "RED: pre-change lib gives the new header rank 0" "$(rk "$TMP/redlib" "$HDR")" 0

# ---- a freshly created task ----
V="$TMP/v"; mkvault "$V"
(cd "$V" && .scripts/create_task.sh --title NewT --project P --priority low --epic none --source-persona Executioner >/dev/null 2>"$TMP/e") || bad "create_task failed: $(cat "$TMP/e")"
NT="$V/02_Tasks/P/NewT.md"
(cd "$V" && .scripts/grep_section.sh "$NT" Postmortem empty) && ok "grep_section: Postmortem present and empty on a new task" || bad "grep_section Postmortem empty failed"
eq "new task carries the anchor once" "$(grep -cF "$ANCH" "$NT")" 1
wts() { (cd "$V" && "$V/.scripts/write_task_section.sh" --task-path "$1" --section "$2" --source-persona Executioner --content-file "$3" "${@:4}" >/dev/null 2>"$TMP/wts.err"); }
printf 'Failure: gate red\nPatch: 04_Logs/Postmortems/x.patch\n' > "$TMP/c1"; printf 'REPLACED\n' > "$TMP/c2"
cp "$NT" "$TMP/new.before"
rc=0; wts "$NT" postmortem "$TMP/c1" || rc=$?
eq "postmortem write on a new task exits 0" "$rc" 0
has "content landed" "$(cat "$NT")" "Failure: gate red"
# only the postmortem section changed: strip the body between anchor and COMPLETION header in the new file
strip() { awk -v a="$ANCH" 'f&&/^## .*COMPLETION SUMMARY/{f=0} !f{print} index($0,a){f=1}' "$1"; }
eq "everything outside the postmortem section is unchanged" "$(strip "$NT")" "$(strip "$TMP/new.before")"
l_a="$(grep -nF "$ANCH" "$NT" | cut -d: -f1)"
eq "content sits under the postmortem anchor" "$(sed -n "$((l_a+2))p" "$NT")" "Failure: gate red"
cp "$NT" "$TMP/pm.populated"
rc=0; wts "$NT" postmortem "$TMP/c2" || rc=$?
eq "second write without --overwrite exits 3" "$rc" 3
cmp -s "$NT" "$TMP/pm.populated" && ok "second write leaves the file byte-identical" || bad "second write changed the file"
rc=0; wts "$NT" postmortem "$TMP/c2" --overwrite || rc=$?
eq "--overwrite exits 0" "$rc" 0
has "overwrite replaced the content" "$(cat "$NT")" "REPLACED"
hasnt "old content gone" "$(cat "$NT")" "Failure: gate red"
wts "$NT" postmortem "$TMP/c1" --overwrite
# verification_output with a populated postmortem keeps the postmortem content
printf 'gateway output\n' > "$TMP/cv"
cp "$NT" "$TMP/pm.only"
rc=0; wts "$NT" verification_output "$TMP/cv" || rc=$?
eq "verification_output write with a populated postmortem exits 0" "$rc" 0
has "postmortem content preserved" "$(cat "$NT")" "Failure: gate red"
has "verification output written" "$(cat "$NT")" "gateway output"
# every other section still writes and leaves the postmortem alone
for sec in research_notes spec validator_report; do printf 'body of %s\n' "$sec" > "$TMP/cs"; rc=0; wts "$NT" "$sec" "$TMP/cs" || rc=$?; eq "$sec write still exits 0" "$rc" 0; done
has "postmortem still intact after all section writes" "$(cat "$NT")" "Failure: gate red"
# RED: pinned-ref lib_section does not know the header, so the same verification_output write cannot succeed intact
RV="$TMP/rv"; mkvault "$RV"; red_script lib_section "$RV/.scripts/lib_section.sh" || finish
cp "$TMP/pm.only" "$RV/02_Tasks/P/NewT.md"
rc=0; (cd "$RV" && .scripts/write_task_section.sh --task-path "$RV/02_Tasks/P/NewT.md" --section verification_output --source-persona Executioner --content-file "$TMP/cv" >/dev/null 2>"$TMP/red.err") || rc=$?
if [ "$rc" -eq 0 ] && grep -q "Failure: gate red" "$RV/02_Tasks/P/NewT.md"; then bad "RED: pre-change lib_section.sh still handles the postmortem section (case does not discriminate)"; else ok "RED: with the pre-change lib_section.sh the case is refused (rc $rc) or loses the postmortem"; fi

# ---- legacy files (pre-change shape) ----
mk_task() { # <path> [no-completion|fence]
  { cat <<'T_EOF'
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
    if [ "${2:-}" = fence ]; then printf '%s\n' '```' '## 🏁 COMPLETION SUMMARY (Post-Mortem)' '```' ''; fi
    if [ "${2:-}" != no-completion ]; then cat <<'T_EOF'
## 🏁 COMPLETION SUMMARY (Post-Mortem)
> gate
- **Technical Meat:** (Filled by agent)

## 🔗 Related Context
- **Skills:** none
T_EOF
    else printf -- '- trailing prose\n'; fi; } > "$1"
}
tplblock() { awk -v h="$HDR" '$0==h{f=1} f{print} index($0,"<!-- write_task_section section=postmortem -->"){exit}' "$TPL"; }
tplblock > "$TMP/tpl.block"
eq "template block is the 5 lines header+3 quotes+anchor" "$(wc -l < "$TMP/tpl.block" | tr -d ' ')" 5
LT="$V/02_Tasks/P/Legacy.md"
printf 'POSTMORTEM-CONTENT\n' > "$TMP/pc"

mk_task "$LT"; cp "$LT" "$TMP/leg.orig"
rc=0; wts "$LT" postmortem "$TMP/pc" || rc=$?
eq "legacy: postmortem write exits 0" "$rc" 0
eq "legacy: header inserted exactly once" "$(grep -cxF "$HDR" "$LT")" 1
eq "legacy: anchor inserted exactly once" "$(grep -cF "$ANCH" "$LT")" 1
lh="$(grep -nxF "$HDR" "$LT" | cut -d: -f1)"; lc="$(grep -n '^## .*COMPLETION SUMMARY' "$LT" | cut -d: -f1)"
sed -n "${lh},$((lh+4))p" "$LT" > "$TMP/ins.block"
cmp -s "$TMP/ins.block" "$TMP/tpl.block" && ok "legacy: inserted 5 lines equal the template block" || bad "legacy: block differs from template"
[ "$lh" -lt "$lc" ] && [ "$(awk -v a="$lh" -v c="$lc" 'NR>a+4&&NR<c&&NF' "$LT" | wc -l | tr -d ' ')" = 1 ] && ok "legacy: only the written content sits between the block and COMPLETION SUMMARY" || bad "legacy: unexpected lines between block and COMPLETION"
eq "legacy: the written content is under the anchor" "$(sed -n "$((lh+6))p" "$LT")" "POSTMORTEM-CONTENT"
# deleting the block and the content gives the original bytes
{ head -n "$((lh-1))" "$LT"; tail -n "+$lc" "$LT"; } > "$TMP/leg.restored"
cmp -s "$TMP/leg.restored" "$TMP/leg.orig" && ok "legacy: removing the inserted block and content yields the original bytes" || bad "legacy: file differs from original beyond the block"
(cd "$V" && .scripts/grep_section.sh "$LT" Postmortem populated) && ok "legacy: grep_section sees a populated Postmortem" || bad "legacy: grep_section"
# second write on the now-anchored legacy file follows the normal rule
rc=0; wts "$LT" postmortem "$TMP/pc" || rc=$?; eq "legacy: second write without --overwrite exits 3" "$rc" 3

# no COMPLETION SUMMARY header: appended at EOF
mk_task "$LT" no-completion; cp "$LT" "$TMP/leg.orig"
rc=0; wts "$LT" postmortem "$TMP/pc" || rc=$?
eq "no-completion: exits 0" "$rc" 0
n="$(wc -l < "$TMP/leg.orig" | tr -d ' ')"
head -n "$n" "$LT" | cmp -s - "$TMP/leg.orig" && ok "no-completion: original content is an unchanged prefix" || bad "no-completion: prefix changed"
lh="$(grep -nxF "$HDR" "$LT" | cut -d: -f1)"
[ "$lh" -gt "$n" ] && ok "no-completion: block appended after the original content" || bad "no-completion: block not at EOF"
sed -n "${lh},$((lh+4))p" "$LT" | cmp -s - "$TMP/tpl.block" && ok "no-completion: appended block equals template block" || bad "no-completion: block differs"
eq "no-completion: content written last" "$(grep -v '^$' "$LT" | tail -1)" "POSTMORTEM-CONTENT"

# a COMPLETION SUMMARY line inside a code fence before the real header
mk_task "$LT" fence; cp "$LT" "$TMP/leg.orig"
rc=0; wts "$LT" postmortem "$TMP/pc" || rc=$?
eq "fence: exits 0" "$rc" 0
lh="$(grep -nxF "$HDR" "$LT" | cut -d: -f1)"
real="$(grep -n '^## .*COMPLETION SUMMARY' "$LT" | tail -1 | cut -d: -f1)"; fenced="$(grep -n '^## .*COMPLETION SUMMARY' "$LT" | head -1 | cut -d: -f1)"
[ "$lh" -gt "$((fenced+1))" ] && [ "$lh" -lt "$real" ] && ok "fence: block inserted before the REAL header, after the fenced one" || bad "fence: block placed at $lh (fenced $fenced, real $real)"

# a hand-written Postmortem header without anchor is refused
mk_task "$LT"; { sed '/^## .*COMPLETION SUMMARY/,$d' "$LT"; printf '## 🧯 Postmortem\nhand written\n\n'; sed -n '/^## .*COMPLETION SUMMARY/,$p' "$LT"; } > "$TMP/hand"; cp "$TMP/hand" "$LT"
cp "$LT" "$TMP/hand.before"
rc=0; wts "$LT" postmortem "$TMP/pc" || rc=$?
eq "hand-written header without anchor: exit 3" "$rc" 3
cmp -s "$LT" "$TMP/hand.before" && ok "hand-written header: file byte-identical" || bad "hand-written header: file changed"
ls "$V/02_Tasks/P/" | grep -q 'Legacy.md\.' && bad "temp files left beside the task" || ok "no temp files left beside the task"

# other sections never get an anchor inserted
mk_task "$LT"; sed -i.bak '/section=verification_output/d' "$LT"; rm -f "$LT.bak"; cp "$LT" "$TMP/noanc.before"
rc=0; wts "$LT" verification_output "$TMP/pc" || rc=$?
eq "missing verification_output anchor: exit 3" "$rc" 3
cmp -s "$LT" "$TMP/noanc.before" && ok "missing anchor: file byte-identical" || bad "missing anchor: file changed"
mk_task "$LT"; cp "$LT" "$TMP/pm.before"
rc=0; wts "$LT" post_mortem "$TMP/pc" || rc=$?
eq "--section post_mortem: exit 3" "$rc" 3
cmp -s "$LT" "$TMP/pm.before" && ok "post_mortem: file byte-identical" || bad "post_mortem: file changed"
# persona gate still applies
mk_task "$LT"; cp "$LT" "$TMP/pg.before"
rc=0; (cd "$V" && .scripts/write_task_section.sh --task-path "$LT" --section postmortem --source-persona Architect --content-file "$TMP/pc" >/dev/null 2>&1) || rc=$?
eq "wrong persona on postmortem write: exit 4" "$rc" 4
cmp -s "$LT" "$TMP/pg.before" && ok "wrong persona: file untouched (no legacy insertion)" || bad "wrong persona changed the file"
finish
