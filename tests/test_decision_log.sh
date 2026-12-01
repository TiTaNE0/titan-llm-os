#!/usr/bin/env bash
# test_decision_log.sh - gateway for Decision_Log_Atoms.
# Proves log_decision.sh (line format, every refusal, append-only seeding, global scope,
# telemetry, concurrent writers) and decision_lookup.sh (limit 5, newest first, no-match
# exit code, regex characters as plain text, read-only) plus the log template.
# Hermetic: mktemp vaults only (scripts are copied in, so persona_check and telemetry
# resolve inside the temp vault), never the live vault. No git, no network.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$TMP"' EXIT
MARK="dlt-$$-$RANDOM"
TEMPLATE="$REPO_ROOT/00_Templates/Decision_Log_Template.md"
ENTRY_RE='^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| project: '
FULL_RE='^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| project: [A-Za-z0-9._-]+ \| task: \[\[[^]]*\]\] \| kind: [a-z]+ \| tier: [a-z]+ \| topic: .* \| decision: .* \| basis: .* \| scope: (task|project|global)$'
FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }

LIVE_DIR="$REPO_ROOT/04_Logs/Decisions"
LIVE_EXISTED=0; [ -e "$LIVE_DIR" ] && LIVE_EXISTED=1

EXEC_JSON='{
  "persona": "Executioner",
  "session_id": "dlt",
  "started_at": "2026-06-14T00:00:00Z",
  "agent_surface": "test"
}'
ARCH_JSON='{
  "persona": "Architect",
  "session_id": "dlt",
  "started_at": "2026-06-14T00:00:00Z",
  "agent_surface": "test"
}'

mkvault() {
  mkdir -p "$1/.scripts" "$1/00_Templates"
  cp "$REPO_ROOT/.scripts/log_decision.sh" "$REPO_ROOT/.scripts/decision_lookup.sh" \
     "$REPO_ROOT/.scripts/persona_check.sh" "$REPO_ROOT/.scripts/emit_telemetry.sh" "$1/.scripts/"
  cp "$TEMPLATE" "$1/00_Templates/"
  printf '%s\n' "$EXEC_JSON" > "$1/.session_state.json"
}

# ld <vault> <args...>: run log_decision.sh in a temp vault.
ld() { local v="$1"; shift; "$v/.scripts/log_decision.sh" "$@"; }
# lk <vault> <args...>: run decision_lookup.sh in a temp vault.
lk() { local v="$1"; shift; "$v/.scripts/decision_lookup.sh" "$@"; }
# snap <dir>: file list plus checksums.
snap() { [ -d "$1" ] && find "$1" -type f | sort | while IFS= read -r f; do cksum "$f"; done; return 0; }
ents() { grep -cE "$ENTRY_RE" "$1" 2>/dev/null || true; }
# entry <ts> <project> <task> <topic>: fixture entry line in the documented format.
entry() { printf '%s\n' "- $1 | project: $2 | task: [[$3]] | kind: decision | tier: pm | topic: $4 | decision: d | basis: b | scope: project"; }
seed() { cat "$TEMPLATE" > "$1"; }

# ---------------------------------------------------------------- T0 template
echo "== T0 template"
[ -f "$TEMPLATE" ] && pass "template exists" || fail "template exists"
eq "template first line" "$(head -n 1 "$TEMPLATE" 2>/dev/null)" "# Decision Log"
eq "template has ## Entries heading" "$(grep -c '^## Entries' "$TEMPLATE" 2>/dev/null)" "1"
eq "template has no entry-shaped line" "$(ents "$TEMPLATE")" "0"

# ---------------------------------------------------------------- T1 line format
echo "== T1 line format"
V1="$TMP/v1"; mkvault "$V1"
D1="$V1/04_Logs/Decisions"
OUT="$(ld "$V1" --project Proj_A --task T_one --kind decision --tier pm --topic "$MARK flaky gateway" \
  --decision "retry with fixture reset" --basis "PRD 4.3" --scope project --source-persona Executioner)"; RC=$?
eq "T1 exit 0" "$RC" "0"
[ -f "$D1/Proj_A.md" ] && pass "T1 project file created" || fail "T1 project file created"
eq "T1 first line is template title" "$(head -n 1 "$D1/Proj_A.md")" "$(head -n 1 "$TEMPLATE")"
eq "T1 one entry line" "$(ents "$D1/Proj_A.md")" "1"
L1="$(grep -E "$ENTRY_RE" "$D1/Proj_A.md")"
echo "$L1" | grep -qE "^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z \| project: Proj_A \| task: \[\[T_one\]\] \| kind: decision \| tier: pm \| topic: $MARK flaky gateway \| decision: retry with fixture reset \| basis: PRD 4\.3 \| scope: project$" \
  && pass "T1 anchored line format" || fail "T1 anchored line format ($L1)"
eq "T1 suffix after timestamp" "${L1#- ????-??-??T??:??:??Z }" \
  "| project: Proj_A | task: [[T_one]] | kind: decision | tier: pm | topic: $MARK flaky gateway | decision: retry with fixture reset | basis: PRD 4.3 | scope: project"
eq "T1 stdout" "$OUT" "logged: 04_Logs/Decisions/Proj_A.md $L1"

# ---------------------------------------------------------------- T2 append-only
echo "== T2 append-only and seeding once"
cp "$D1/Proj_A.md" "$TMP/proj_a.before"
OLD_SIZE="$(wc -c < "$TMP/proj_a.before" | tr -d ' ')"
ld "$V1" --project Proj_A --task "[[T_two]]" --kind runbook --tier council --topic "$MARK second" \
  --decision "second decision" --basis "passport" --scope task --source-persona Executioner >/dev/null; RC=$?
eq "T2 exit 0" "$RC" "0"
head -c "$OLD_SIZE" "$D1/Proj_A.md" > "$TMP/proj_a.prefix"
cmp -s "$TMP/proj_a.before" "$TMP/proj_a.prefix" && pass "T2 old file is a byte prefix" || fail "T2 old file is a byte prefix"
eq "T2 title occurs once" "$(grep -c '^# Decision Log$' "$D1/Proj_A.md")" "1"
eq "T2 two entry lines" "$(ents "$D1/Proj_A.md")" "2"
L2="$(grep -F "$MARK second" "$D1/Proj_A.md")"
case "$L2" in *"task: [[T_two]]"*) pass "T2 task wiki-link" ;; *) fail "T2 task wiki-link ($L2)" ;; esac
case "$L2" in *"[[[["*) fail "T2 no doubled brackets ($L2)" ;; *) pass "T2 no doubled brackets" ;; esac

# ---------------------------------------------------------------- T3 global scope
echo "== T3 global scope"
ld "$V1" --project Proj_A --task T_three --kind deferred --tier arbiter --topic "$MARK third-global" \
  --decision "global decision" --basis "DoD 1" --scope global --source-persona Executioner >/dev/null; RC=$?
eq "T3 exit 0" "$RC" "0"
[ -f "$D1/_global.md" ] && pass "T3 _global.md created" || fail "T3 _global.md created"
eq "T3 global seeded from template" "$(head -n 1 "$D1/_global.md")" "$(head -n 1 "$TEMPLATE")"
eq "T3 global has one entry" "$(ents "$D1/_global.md")" "1"
LG="$(grep -E "$ENTRY_RE" "$D1/_global.md")"
case "$LG" in *"project: Proj_A"*"scope: global"*) pass "T3 global line fields" ;; *) fail "T3 global line fields ($LG)" ;; esac
eq "T3 Proj_A.md entry count unchanged" "$(ents "$D1/Proj_A.md")" "2"

# ---------------------------------------------------------------- T4 telemetry
echo "== T4 telemetry"
TEL="$V1/04_Logs/Telemetry/$(date -u +%Y-%m).jsonl"
grep -F '"macro":"log_decision"' "$TEL" 2>/dev/null | grep -F '"status":"success"' \
  | grep -F '"persona":"Executioner"' | grep -qF '"task":"T_one"' \
  && pass "T4 success row" || fail "T4 success row"
ld "$V1" --project Proj_A --task T_one --tier pm --topic t --decision d --basis b --scope task \
  --source-persona Executioner >/dev/null 2>&1
grep -F '"macro":"log_decision"' "$TEL" 2>/dev/null | grep -F '"status":"error"' \
  | grep -qF '"error_class":"E3"' && pass "T4 E3 error row" || fail "T4 E3 error row"

# ---------------------------------------------------------------- T5 refusals
echo "== T5 refusals"
FLAGS=(--project --task --kind --tier --topic --decision --basis --scope --source-persona)
VALS=(Proj_A T_ref decision pm "$MARK ref" d b project Executioner)

# variant <omit_idx> <empty_idx>: run with one flag omitted or emptied; sets VRC.
variant() {
  local args=() i=0
  while [ "$i" -lt 9 ]; do
    if [ "$i" -eq "$1" ]; then :
    elif [ "$i" -eq "$2" ]; then args+=("${FLAGS[$i]}" "")
    else args+=("${FLAGS[$i]}" "${VALS[$i]}")
    fi
    i=$((i + 1))
  done
  ld "$V1" "${args[@]}" >/dev/null 2>&1; VRC=$?
}
# refuse <name> <want_rc> <args...>: expect rc and an unchanged Decisions tree.
refuse() {
  local name="$1" want="$2" before after rc; shift 2
  before="$(snap "$D1")"
  ld "$V1" "$@" >/dev/null 2>&1; rc=$?
  after="$(snap "$D1")"
  eq "$name exit" "$rc" "$want"
  eq "$name no write" "$after" "$before"
}

BEFORE5="$(snap "$D1")"
THREES=0
i=0
while [ "$i" -lt 9 ]; do
  variant "$i" -1
  eq "omit ${FLAGS[$i]} exit" "$VRC" "3"
  [ "$VRC" -eq 3 ] && THREES=$((THREES + 1))
  variant -1 "$i"
  eq "empty ${FLAGS[$i]} exit" "$VRC" "3"
  i=$((i + 1))
done
eq "RED control: all nine omit variants refused" "$THREES" "9"
eq "missing/empty variants wrote nothing" "$(snap "$D1")" "$BEFORE5"

BASE=(--project Proj_A --task T_ref --kind decision --tier pm --topic "$MARK ref" --decision d --basis b --scope project --source-persona Executioner)
refuse "bad kind" 3 --project Proj_A --task T_ref --kind bogus --tier pm --topic "$MARK ref" --decision d --basis b --scope project --source-persona Executioner
refuse "bad tier" 3 --project Proj_A --task T_ref --kind decision --tier bogus --topic "$MARK ref" --decision d --basis b --scope project --source-persona Executioner
refuse "bad scope" 3 --project Proj_A --task T_ref --kind decision --tier pm --topic "$MARK ref" --decision d --basis b --scope bogus --source-persona Executioner
refuse "newline in topic" 3 --project Proj_A --task T_ref --kind decision --tier pm --topic $'multi\nline' --decision d --basis b --scope project --source-persona Executioner
refuse "CR in basis" 3 --project Proj_A --task T_ref --kind decision --tier pm --topic "$MARK ref" --decision d --basis $'cr\rbasis' --scope project --source-persona Executioner
for P in ../escape a/b _global .hidden; do
  refuse "project '$P'" 3 --project "$P" --task T_ref --kind decision --tier pm --topic "$MARK ref" --decision d --basis b --scope project --source-persona Executioner
done
[ -z "$(find "$TMP" -name 'escape.md' 2>/dev/null)" ] && pass "no escape.md anywhere" || fail "no escape.md anywhere"
refuse "unknown flag" 3 "${BASE[@]}" --bogus x
refuse "source-persona Architect" 4 --project Proj_A --task T_ref --kind decision --tier pm --topic "$MARK ref" --decision d --basis b --scope project --source-persona Architect
printf '%s\n' "$ARCH_JSON" > "$V1/.session_state.json"
refuse "live persona Architect" 4 "${BASE[@]}"
printf '%s\n' "$EXEC_JSON" > "$V1/.session_state.json"
ld "$V1" "${BASE[@]}" --project Proj_Restore >/dev/null 2>&1; RC=$?
eq "restored Executioner session accepted" "$RC" "0"

# ---------------------------------------------------------------- T6 lookup limit/order
echo "== T6 lookup limit and order"
V2="$TMP/v2"; mkvault "$V2"
D2="$V2/04_Logs/Decisions"; mkdir -p "$D2"
TS="2026-01-01T00:00:"
seed "$D2/Proj_X.md"
{
  entry "${TS}01Z" Proj_X T_x "flaky a"
  entry "${TS}03Z" Proj_X T_x "flaky b"
  entry "${TS}05Z" Proj_X T_x "flaky c"
  entry "${TS}07Z" Proj_X T_x "flaky d"
  entry "${TS}10Z" Proj_X T_x "unrelated"
  entry "${TS}08Z" Proj_X T_x "tie-first"
  entry "${TS}08Z" Proj_X T_x "tie-second"
  echo "> note about flaky"
} >> "$D2/Proj_X.md"
seed "$D2/_global.md"
{
  entry "${TS}02Z" Proj_G T_g "flaky e"
  entry "${TS}04Z" Proj_G T_g "flaky f"
  entry "${TS}06Z" Proj_G T_g "flaky g"
} >> "$D2/_global.md"
seed "$D2/Proj_Y.md"
entry "${TS}09Z" Proj_Y T_y "flaky newer" >> "$D2/Proj_Y.md"

eq "RED control: 7 flaky entries (more than the limit)" \
  "$(cat "$D2/Proj_X.md" "$D2/_global.md" | grep -E "$ENTRY_RE" | grep -c flaky)" "7"
CONCAT_TS="$(cat "$D2/Proj_X.md" "$D2/_global.md" | grep -E "$ENTRY_RE" | grep flaky | cut -c3-22 | head -n 5 | tr '\n' ' ')"
WANT_TS="${TS}07Z ${TS}06Z ${TS}05Z ${TS}04Z ${TS}03Z "
[ "$CONCAT_TS" != "$WANT_TS" ] && pass "RED control: file order differs from expected order" || fail "RED control: file order differs from expected order"

OUT="$(lk "$V2" --project Proj_X --query flaky)"; RC=$?
eq "T6 exit 0" "$RC" "0"
eq "T6 five lines" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "5"
eq "T6 newest-first timestamps" "$(printf '%s\n' "$OUT" | cut -c3-22 | tr '\n' ' ')" "$WANT_TS"
case "$OUT" in *Proj_Y*) fail "T6 no Proj_Y line" ;; *) pass "T6 no Proj_Y line" ;; esac
case "$OUT" in *"> note"*) fail "T6 no note line" ;; *) pass "T6 no note line" ;; esac
OUT_UP="$(lk "$V2" --project Proj_X --query FLAKY)"
eq "T6 case-insensitive" "$OUT_UP" "$OUT"
OUT_TIE="$(lk "$V2" --project Proj_X --query "tie-")"
eq "T6 tie lines" "$(printf '%s\n' "$OUT_TIE" | wc -l | tr -d ' ')" "2"
case "$(printf '%s\n' "$OUT_TIE" | head -n 1)" in *tie-second*) pass "T6 later line first on equal timestamp" ;; *) fail "T6 later line first on equal timestamp" ;; esac

# ---------------------------------------------------------------- T7 no match
echo "== T7 no match"
OUT="$(lk "$V2" --project Proj_X --query nonexistent-zzz)"; RC=$?
eq "T7 no match exit" "$RC" "1"; eq "T7 no match stdout empty" "$OUT" ""
OUT="$(lk "$V2" --project Proj_Empty --query nonexistent-zzz)"; RC=$?
eq "T7 no project file exit" "$RC" "1"; eq "T7 no project file stdout empty" "$OUT" ""
V5="$TMP/v5"; mkvault "$V5"
OUT="$(lk "$V5" --project Proj_X --query flaky)"; RC=$?
eq "T7 no Decisions dir exit" "$RC" "1"; eq "T7 no Decisions dir stdout empty" "$OUT" ""

# ---------------------------------------------------------------- T8 regex as plain text
echo "== T8 regex characters as plain text"
seed "$D2/Proj_R.md"
{
  entry "${TS}20Z" Proj_R T_r 'a.b*c[1]'
  entry "${TS}21Z" Proj_R T_r 'axbbbc1'
  entry "${TS}22Z" Proj_R T_r 'C:\temp\x'
  entry "${TS}23Z" Proj_R T_r '(unbalanced'
} >> "$D2/Proj_R.md"
OUT="$(lk "$V2" --project Proj_R --query 'a.b*c[1]')"; RC=$?
eq "T8 literal query exit" "$RC" "0"
eq "T8 literal query one line" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "1"
case "$OUT" in *'topic: a.b*c[1]'*) pass "T8 literal line returned" ;; *) fail "T8 literal line returned" ;; esac
case "$OUT" in *axbbbc1*) fail "T8 decoy not returned" ;; *) pass "T8 decoy not returned" ;; esac
OUT="$(lk "$V2" --project Proj_R --query 'C:\temp')"; RC=$?
eq "T8 backslash query exit" "$RC" "0"
case "$OUT" in *'C:\temp\x'*) pass "T8 backslash line returned" ;; *) fail "T8 backslash line returned" ;; esac
OUT="$(lk "$V2" --project Proj_R --query '(unbalanced')"; RC=$?
eq "T8 unbalanced paren exit" "$RC" "0"
eq "T8 unbalanced paren one line" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "1"
grep -rF -e '[zz' "$D2" >/dev/null 2>&1 && fail "T8 fixture lacks '[zz'" || pass "T8 fixture lacks '[zz'"
grep -rF -e '(zzz' "$D2" >/dev/null 2>&1 && fail "T8 fixture lacks '(zzz'" || pass "T8 fixture lacks '(zzz'"
OUT="$(lk "$V2" --project Proj_R --query '[zz')"; RC=$?
eq "T8 invalid regex '[zz' exit" "$RC" "1"; eq "T8 '[zz' stdout empty" "$OUT" ""
OUT="$(lk "$V2" --project Proj_R --query '(zzz')"; RC=$?
eq "T8 invalid regex '(zzz' exit" "$RC" "1"; eq "T8 '(zzz' stdout empty" "$OUT" ""
grep -E 'a.b*c[1]' "$D2/Proj_R.md" | grep -q axbbbc1 \
  && pass "RED control: a regex implementation would match the decoy" || fail "RED control: a regex implementation would match the decoy"

# ---------------------------------------------------------------- T9 lookup read-only
echo "== T9 lookup is read-only"
BEFORE_CK="$(snap "$V2")"
lk "$V2" --project Proj_X --query flaky >/dev/null
lk "$V2" --project Proj_R --query 'a.b*c[1]' >/dev/null
lk "$V2" --project Proj_Nope --query flaky >/dev/null
lk "$V2" --project Proj_X --query nonexistent-zzz >/dev/null
lk "$V2" --project Proj_X >/dev/null 2>&1
eq "T9 files and checksums unchanged" "$(snap "$V2")" "$BEFORE_CK"
[ ! -e "$V2/04_Logs/Telemetry" ] && pass "T9 no telemetry written" || fail "T9 no telemetry written"
[ ! -e "$D2/Proj_Nope.md" ] && pass "T9 no file created for unknown project" || fail "T9 no file created for unknown project"

# ---------------------------------------------------------------- T10 lookup argument errors
echo "== T10 lookup argument errors"
lk "$V2" --project Proj_X >/dev/null 2>&1; eq "T10 missing --query" "$?" "3"
lk "$V2" --project Proj_X --query "" >/dev/null 2>&1; eq "T10 empty --query" "$?" "3"
lk "$V2" --query flaky >/dev/null 2>&1; eq "T10 missing --project" "$?" "3"
lk "$V2" --project ../x --query flaky >/dev/null 2>&1; eq "T10 --project ../x" "$?" "3"

# ---------------------------------------------------------------- T11 concurrency
echo "== T11 per-project files under concurrency"
V3="$TMP/v3"; mkvault "$V3"
D3="$V3/04_Logs/Decisions"
n=0
launch() { # project scope
  n=$((n + 1))
  ( ld "$V3" --project "$1" --task "T_c$n" --kind decision --tier pm --topic "$MARK conc $n" \
      --decision d --basis b --scope "$2" --source-persona Executioner >/dev/null 2>&1; echo $? > "$TMP/rc.$n" ) &
}
for k in 1 2 3 4 5 6; do launch Proj_A project; launch Proj_B project; done
for k in 1 2; do launch Proj_A global; launch Proj_B global; done
wait
BAD=0; for f in "$TMP"/rc.*; do [ "$(cat "$f")" = "0" ] || BAD=$((BAD + 1)); done
eq "T11 all 16 writers exit 0" "$(ls "$TMP"/rc.* | wc -l | tr -d ' ') bad=$BAD" "16 bad=0"
eq "T11 Proj_A.md entries" "$(ents "$D3/Proj_A.md")" "6"
eq "T11 Proj_B.md entries" "$(ents "$D3/Proj_B.md")" "6"
eq "T11 _global.md entries" "$(ents "$D3/_global.md")" "4"
eq "T11 Proj_A lines all project A" "$(grep -E "$ENTRY_RE" "$D3/Proj_A.md" | grep -c 'project: Proj_A ')" "6"
eq "T11 Proj_B lines all project B" "$(grep -E "$ENTRY_RE" "$D3/Proj_B.md" | grep -c 'project: Proj_B ')" "6"
for f in Proj_A.md Proj_B.md _global.md; do
  eq "T11 $f title once" "$(grep -c '^# Decision Log$' "$D3/$f")" "1"
  TORN=0
  while IFS= read -r line; do
    if echo "$line" | grep -qE "$FULL_RE"; then :
    elif grep -qxF -- "$line" "$TEMPLATE"; then :
    else TORN=$((TORN + 1)); fi
  done < "$D3/$f"
  eq "T11 $f no torn lines" "$TORN" "0"
done
eq "T11 only the three expected files" "$(ls -A "$D3" | tr '\n' ' ')" "Proj_A.md Proj_B.md _global.md "

# ---------------------------------------------------------------- T12 round trip
echo "== T12 round trip"
OUT="$(lk "$V1" --project Proj_A --query "$MARK")"; RC=$?
eq "T12 exit 0" "$RC" "0"
eq "T12 three lines" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "3"
case "$(printf '%s\n' "$OUT" | sed -n 1p)" in *third-global*) pass "T12 newest (global) first" ;; *) fail "T12 newest (global) first" ;; esac
case "$(printf '%s\n' "$OUT" | sed -n 2p)" in *"$MARK second"*) pass "T12 second in the middle" ;; *) fail "T12 second in the middle" ;; esac
case "$(printf '%s\n' "$OUT" | sed -n 3p)" in *"flaky gateway"*) pass "T12 oldest last" ;; *) fail "T12 oldest last" ;; esac

# ---------------------------------------------------------------- T14 line-length cap
echo "== T14 entry line length cap"
# The cap exists because bash printf splits writes above 1024 bytes and concurrent appenders
# could then tear an entry; the atom must refuse oversize lines (E3) before touching disk.
CAP="$(sed -n 's/^MAX_LINE_BYTES=\([0-9][0-9]*\)$/\1/p' "$REPO_ROOT/.scripts/log_decision.sh")"
case "$CAP" in ''|*[!0-9]*) fail "T14 MAX_LINE_BYTES constant found"; CAP=1000 ;; *) pass "T14 MAX_LINE_BYTES constant found ($CAP)" ;; esac
[ "$CAP" -ge 512 ] && [ "$CAP" -le 1023 ] && pass "T14 cap within [512,1023]" || fail "T14 cap within [512,1023] (got $CAP)"
"$REPO_ROOT/.scripts/log_decision.sh" --help 2>&1 | grep -qF "$CAP bytes" \
  && pass "T14 usage names the cap" || fail "T14 usage names the cap"

V4="$TMP/v4"; mkvault "$V4"
D4="$V4/04_Logs/Decisions"
padn() { printf '%*s' "$1" '' | tr ' ' a; }
# Line length with an empty-ish topic fixes the overhead (timestamp width is constant).
PROBE="$(ld "$V4" --project Proj_L --task T_len --kind decision --tier pm --topic x --decision d --basis b --scope project --source-persona Executioner)"
PROBE_LINE="${PROBE#logged: 04_Logs/Decisions/Proj_L.md }"
PROBE_LEN="$(printf '%s' "$PROBE_LINE" | wc -c | tr -d ' ')"
rm -rf "$D4"

# Oversize: cap+1 bytes, via each free-text field, and a multibyte field whose character
# count is under the cap but byte count is over it.
OVER=$((CAP + 1 - PROBE_LEN + 1))
LONG="$(padn "$OVER")"
snap_before="$(snap "$D1")"
TEL1="$V1/04_Logs/Telemetry/$(date -u +%Y-%m).jsonl"
E3_BEFORE="$(grep -cF '"error_class":"E3"' "$TEL1" 2>/dev/null || true)"
refuse "oversize topic (cap+1)" 3 --project Proj_A --task T_len --kind decision --tier pm --topic "$LONG" --decision d --basis b --scope project --source-persona Executioner
refuse "oversize decision (cap+1)" 3 --project Proj_A --task T_len --kind decision --tier pm --topic x --decision "$LONG" --basis b --scope project --source-persona Executioner
refuse "oversize basis (cap+1)" 3 --project Proj_A --task T_len --kind decision --tier pm --topic x --decision d --basis "$LONG" --scope project --source-persona Executioner
refuse "oversize global entry (cap+1 after shorter scope word)" 3 --project Proj_A --task T_len --kind decision --tier pm --topic "${LONG}a" --decision d --basis b --scope global --source-persona Executioner
refuse "far oversize (20000 bytes)" 3 --project Proj_A --task T_len --kind decision --tier pm --topic "$(padn 20000)" --decision d --basis b --scope project --source-persona Executioner
MB_CHARS=$((CAP / 2 + 100))
MB="$(padn "$MB_CHARS" | sed 's/a/é/g')"
refuse "oversize multibyte topic (bytes over cap, chars under)" 3 --project Proj_A --task T_len --kind decision --tier pm --topic "$MB" --decision d --basis b --scope project --source-persona Executioner
eq "T14 oversize refusals left Decisions tree unchanged" "$(snap "$D1")" "$snap_before"
E3_AFTER="$(grep -cF '"error_class":"E3"' "$TEL1" 2>/dev/null || true)"
eq "T14 each oversize refusal emitted an E3 telemetry row" "$((E3_AFTER - E3_BEFORE))" "6"
# Refusal in a vault with no Decisions dir must not create it.
refuse_fresh_rc=0
ld "$V4" --project Proj_L --task T_len --kind decision --tier pm --topic "$LONG" --decision d --basis b --scope project --source-persona Executioner >/dev/null 2>&1 || refuse_fresh_rc=$?
eq "T14 oversize in fresh vault exits 3" "$refuse_fresh_rc" "3"
[ ! -e "$D4" ] && pass "T14 oversize in fresh vault creates no Decisions dir" || fail "T14 oversize in fresh vault creates no Decisions dir"

# At the cap: accepted and stored whole.
AT="$(padn $((CAP - PROBE_LEN + 1)))"
OUT="$(ld "$V4" --project Proj_L --task T_len --kind decision --tier pm --topic "$AT" --decision d --basis b --scope project --source-persona Executioner)"; RC=$?
eq "T14 entry of exactly cap bytes exits 0" "$RC" "0"
AT_LEN="$(grep -E "$ENTRY_RE" "$D4/Proj_L.md" | head -n 1 | tr -d '\n' | wc -c | tr -d ' ')"
eq "T14 stored line is exactly cap bytes" "$AT_LEN" "$CAP"
eq "T14 at-cap line stored once" "$(ents "$D4/Proj_L.md")" "1"
# One byte under the cap is also accepted.
ld "$V4" --project Proj_L --task T_len --kind decision --tier pm --topic "$(padn $((CAP - PROBE_LEN)))" --decision d --basis b --scope project --source-persona Executioner >/dev/null 2>&1
eq "T14 entry of cap-1 bytes exits 0" "$?" "0"
# RED control: the oversize fixture really exceeds the cap on its own, so a script with no
# cap would have accepted it (exit 0) and the refusals above would not have been exit 3.
OVER_LINE_LEN=$((PROBE_LEN - 1 + ${#LONG}))
[ "$OVER_LINE_LEN" -eq $((CAP + 1)) ] && pass "RED control: oversize fixture is cap+1 bytes" || fail "RED control: oversize fixture is cap+1 bytes (got $OVER_LINE_LEN)"
# RED control: with the cap disabled the same oversize entry is accepted, so the exit-3
# refusals above are caused by the cap and nothing else.
V5="$TMP/v5"; mkvault "$V5"
sed 's/^MAX_LINE_BYTES=.*/MAX_LINE_BYTES=999999/' "$REPO_ROOT/.scripts/log_decision.sh" > "$V5/.scripts/log_decision.sh"
ld "$V5" --project Proj_A --task T_len --kind decision --tier pm --topic "$LONG" --decision d --basis b --scope project --source-persona Executioner >/dev/null 2>&1
eq "RED control: cap-disabled mutant accepts the oversize entry" "$?" "0"
cmp -s "$REPO_ROOT/.scripts/log_decision.sh" "$V5/.scripts/log_decision.sh" \
  && fail "RED control: mutant differs from the real script" || pass "RED control: mutant differs from the real script"

# Concurrent long (at-cap) writers on one file: no torn lines.
n=0
for k in 1 2 3 4 5 6; do
  n=$((n + 1))
  ( for j in 1 2 3 4 5; do
      ld "$V4" --project Proj_L --task T_len --kind decision --tier pm --topic "$AT" --decision d --basis b --scope global --source-persona Executioner >/dev/null 2>&1
    done ) &
done
wait
eq "T14 concurrent at-cap writers: 30 whole lines in _global.md" "$(grep -cE "$FULL_RE" "$D4/_global.md")" "30"
eq "T14 concurrent at-cap writers: no stray non-template lines" \
  "$(grep -vE "$FULL_RE" "$D4/_global.md" | grep -vcxFf "$TEMPLATE" || true)" "0"

# ---------------------------------------------------------------- T13 live vault untouched
echo "== T13 live vault untouched"
if [ "$LIVE_EXISTED" = 1 ]; then
  grep -rqF -e "$MARK" "$LIVE_DIR" 2>/dev/null && fail "T13 live Decisions has no test marker" || pass "T13 live Decisions has no test marker"
else
  [ ! -e "$LIVE_DIR" ] && pass "T13 live Decisions dir still absent" || fail "T13 live Decisions dir still absent"
fi

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL GREEN"; exit 0; fi
echo "$FAILS check(s) failed"; exit 1
