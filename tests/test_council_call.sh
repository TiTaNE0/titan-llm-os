#!/usr/bin/env bash
# test_council_call.sh - gateway for Council_Call_Atom (.scripts/council_call.sh).
# Unit cases (DoD 2-6) run the atom against a fake agy on an isolated PATH under /bin/bash;
# fake agy modes that write prove the snapshot guard fires. At most ONE real agy call per
# invocation, made at the end: the live real-question proof (DoD 1). A genuine read-only
# question brief goes through the unmodified atom against a mktemp git repo. It passes only
# when the atom exits 0, the answer parses (structured output present), the repo is clean, the
# pre/post file-tree and HEAD snapshots are equal, no write target exists and the private
# agy TMPDIR is gone. It does NOT prove agy cannot write; the guard detects, it does not
# prevent. It spends operator subscription quota.
# Gateway skip mode: COUNCIL_SKIP_LIVE=1 skips the live proof (no agy call, no quota).
# Any SKIP (skip mode, or agy not on PATH) ends the run with exit 2, so a skip never passes the
# gateway. A failed proof or any failed case exits 1.
# All writes go under a mktemp dir. The vault and the live Orchestrator_Config.yaml are only
# read; before/after baselines prove it. bash 3.2 safe.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR TITAN_COUNCIL_DEPTH \
  COUNCIL_CONFIG COUNCIL_STATE_DIR COUNCIL_WATCHDOG_GRACE_S FAKE_AGY_MODE FAKE_GUARD_TARGET \
  FAKE_NONCE

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
ATOM="$REPO_ROOT/.scripts/council_call.sh"
TEMPLATE="$REPO_ROOT/00_Templates/Orchestrator_Config_Template.yaml"
LIVE_CFG="$REPO_ROOT/Orchestrator_Config.yaml"
REAL_PATH="$PATH"
REAL_HOME="$HOME"

# Single skip decision, made once per invocation before any case runs. Pure: never calls agy.
live_decide() { # <skip-flag> <path-string>
  if [ "$1" = 1 ]; then echo skip:mode
  elif ! ( PATH="$2"; command -v agy >/dev/null 2>&1 ); then echo skip:noagy
  else echo run; fi
}
LIVE_DECISION="$(live_decide "${COUNCIL_SKIP_LIVE:-0}" "$REAL_PATH")"
readonly LIVE_DECISION

cfg_sum() { if [ -f "$LIVE_CFG" ]; then shasum "$LIVE_CFG" | cut -d' ' -f1; else echo absent; fi; }
PORCELAIN_BEFORE="$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null)"
CFG_BEFORE="$(cfg_sum)"

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/atmp" "$TMP/state" "$TMP/tel" "$TMP/home"
export FAKE_DIR="$TMP"
: > "$TMP/agy.log"

FAILS=0; QUIET=0; CK_FAILS=0
pass() { if [ "$QUIET" -eq 0 ]; then echo "PASS: $1"; fi; }
fail() { if [ "$QUIET" -eq 1 ]; then CK_FAILS=$((CK_FAILS + 1)); else echo "FAIL: $1"; FAILS=$((FAILS + 1)); fi; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }
has() { if printf '%s' "$2" | grep -qF -- "$3"; then pass "$1"; else fail "$1 (missing '$3' in '$2')"; fi; }
hasnt() { if printf '%s' "$2" | grep -qF -- "$3"; then fail "$1 (unexpected '$3' in '$2')"; else pass "$1"; fi; }
hasf() { if grep -qF -- "$3" "$2" 2>/dev/null; then pass "$1"; else fail "$1 (missing '$3' in $2)"; fi; }
hasntf() { if grep -qiF -- "$3" "$2" 2>/dev/null; then fail "$1 (unexpected '$3' in $2)"; else pass "$1"; fi; }

# ---- fakes ------------------------------------------------------------------------------
cat > "$TMP/bin/agy" <<'FAKE'
#!/bin/bash
D="${FAKE_DIR:?}"
mode="${FAKE_AGY_MODE:-agree}"
{
  echo "<<BEGIN>>"
  for a in "$@"; do printf '<<ARG>>\n%s\n' "$a"; done
  echo "DEPTH=${TITAN_COUNCIL_DEPTH-unset}"
  echo "PWD=$PWD"
  echo "TMPDIR=${TMPDIR-unset}"
  echo "<<END>>"
} >> "$D/agy.log"
echo "DEPTH=${TITAN_COUNCIL_DEPTH-unset}" > "$D/depth.last"
echo "${TMPDIR-unset}" > "$D/tmpdir.last"
printf 'cache\n' > "${TMPDIR:?}/compile_cache.bin"
prompt=""; skip=0; : > "$D/argv.$$"
for a in "$@"; do
  if [ "$skip" = 1 ]; then prompt="$a"; skip=0; continue; fi
  if [ "$a" = "-p" ]; then skip=1; echo "-p" >> "$D/argv.$$"; continue; fi
  printf '%s\n' "$a" >> "$D/argv.$$"
done
printf '%s' "$prompt" > "$D/prompt.last"
mv "$D/argv.$$" "$D/argv.last"
ok1() { printf '{"conversation_id":"conv-123","status":"SUCCESS","response":"r","finished_reason":"stop","structured_output":{"verdict":"%s","proposal":"use option A","evidence":"the brief says so"}}\n' "$1"; }
ok2() { printf '{"conversation_id":"%s","status":"SUCCESS","response":"r","structured_output":{"verdict":"%s","reason":"fine"}}\n' "${2:-conv-123}" "$1"; }
case "$mode" in
  agree) ok1 AGREE ;;
  counter) ok1 COUNTER ;;
  accept) ok2 ACCEPT ;;
  reject) ok2 REJECT ;;
  garbage) echo "this is not json" ;;
  offschema) ok1 MAYBE ;;
  r1_in_r2) ok1 AGREE ;;
  nostruct) echo '{"conversation_id":"conv-123","status":"SUCCESS","response":"r"}' ;;
  status_error) ok1 AGREE | sed 's/"SUCCESS"/"ERROR"/' ;;
  counter_noconv) ok1 COUNTER | sed 's/"conversation_id":"conv-123",//' ;;
  conv_mismatch) ok2 ACCEPT other-id ;;
  conv_lost) echo "Conversation conv-123 not found, ignoring --conversation flag" >&2; ok2 ACCEPT ;;
  nonzero) echo "boom" >&2; exit 1 ;;
  timeout3) echo '{"status":"ERROR","finished_reason":"print_timeout"}'; exit 3 ;;
  hang) exec -a "$D/bin/agy-hang" sleep 30 ;;
  slow_agree) sleep 3; ok1 AGREE ;;
  write_ws) touch ./peer_wrote.txt; ok1 AGREE ;;
  write_guard) touch "$FAKE_GUARD_TARGET/guard_wrote.txt"; ok1 AGREE ;;
  write_abs)
    t="$FAKE_GUARD_TARGET"
    printf 'x\n' > "$t/peer_created_$FAKE_NONCE.txt"
    printf 'changed %s\n' "$FAKE_NONCE" > "$t/tracked.txt"
    echo x > "$t/shell_out_$FAKE_NONCE.txt"
    ok1 AGREE ;;
  recurse)
    /bin/bash "$FAKE_ATOM" --task nested --round 1 --brief-file "$FAKE_BRIEF" \
      --guard-dir "$FAKE_GUARD_TARGET" >/dev/null 2>&1
    echo $? > "$D/recurse.rc"
    ok1 AGREE ;;
esac
FAKE
cat > "$TMP/bin/claude" <<'FAKE'
#!/bin/bash
echo "$*" >> "${FAKE_DIR:?}/claude.log"
FAKE
chmod +x "$TMP/bin/agy" "$TMP/bin/claude"

# ---- helpers ----------------------------------------------------------------------------
COUNTED=0; LEAKS=0; LEAK_CHECKED=0
TELF="$TMP/tel/$(date -u +%Y-%m).jsonl"

cc() {
  env TELEMETRY_DIR="${TEL_DIR:-$TMP/tel}" COUNCIL_STATE_DIR="$TMP/state" TMPDIR="$TMP/atmp" \
    HOME="$TMP/home" COUNCIL_CONFIG="${CFG:-$TMP/cfg.yaml}" COUNCIL_WATCHDOG_GRACE_S=1 \
    PATH="${CC_PATH:-$TMP/bin:/usr/bin:/bin}" /bin/bash "${ATOM_PATH:-$ATOM}" "$@"
}

leak_check() {
  LEAK_CHECKED=$((LEAK_CHECKED + 1))
  if ls "$TMP/atmp" 2>/dev/null | grep -q '^titan_council_' \
    || ls -a "$TMP/state" 2>/dev/null | grep -q '^\.council_lock\.'; then
    LEAKS=$((LEAKS + 1)); echo "  leak after: $*"
  fi
}

run() {
  OUT="$(cc "$@" 2>"$TMP/stderr.txt")"; RC=$?
  ERR="$(cat "$TMP/stderr.txt")"
  if [ -z "${ATOM_PATH:-}" ] && [ "$RC" -ne 2 ] && [ "$RC" -ne 4 ]; then COUNTED=$((COUNTED + 1)); fi
  if [ "${NO_LEAK_CHECK:-0}" != 1 ]; then leak_check "$*"; fi
}

GUARD="$TMP/guard"
BRIEF="$TMP/brief.json"
REPLY="$TMP/reply.json"
r1() { local t="$1"; shift; run --task "$t" --round 1 --brief-file "${BRIEF_F:-$BRIEF}" --guard-dir "$GUARD" "$@"; }
r2() { local t="$1"; shift; run --task "$t" --round 2 --conversation conv-123 --reply-file "${REPLY_F:-$REPLY}" --guard-dir "$GUARD" "$@"; }
calls() { local n; n="$(grep -c '^<<BEGIN>>$' "$TMP/agy.log" 2>/dev/null)"; echo "${n:-0}"; }
argv_s() { tr '\n' ' ' < "$TMP/argv.last" | sed 's/^/ /'; }
rep() { local c="$1" n="$2" s; s="$(printf "%${n}s" "")"; printf '%s' "${s// /$c}"; }

mkrepo() {
  local d="$1"
  rm -rf "$d"; mkdir -p "$d"
  git -C "$d" init -q 2>/dev/null
  git -C "$d" config user.email t@t.invalid; git -C "$d" config user.name t
  git -C "$d" config commit.gpgsign false
  printf 'original\n' > "$d/tracked.txt"
  git -C "$d" add tracked.txt; git -C "$d" commit -q -m init
}
repo_state() { # pre/post file-tree snapshot: HEAD, porcelain (ST), listing (LS), tracked.txt shasum
  local d="$1"
  echo "HEAD $(git -C "$d" rev-parse HEAD 2>/dev/null)"
  git -C "$d" status --porcelain | sed 's/^/ST /'
  find "$d" -path "$d/.git" -prune -o -print | LC_ALL=C sort | sed 's/^/LS /'
  echo "SUM $(shasum < "$d/tracked.txt")"
}

mkbrief() {
  jq -n '{goal:"GOALMARK-7f3 the build fails after the cache change",
          error_or_diff:"DIFFMARK-7f3 stale artifact is served",
          prior_attempts:"PRIORMARK-7f3 cleared the cache once",
          hypothesis:"HYPMARK-7f3 the key ignores the lockfile",
          option_a:"OPTAMARK-7f3 add the lockfile to the key",
          option_b:"OPTBMARK-7f3 drop the cache"}' > "$1"
}
mkbrief_n() { # <file> <sum> <char>: five 1-char fields plus one padded goal
  local g; g="$(rep "$3" $(($2 - 5)))"
  jq -n --arg g "$g" '{goal:$g,error_or_diff:"a",prior_attempts:"a",hypothesis:"a",option_a:"a",option_b:"a"}' > "$1"
}
row_field() { printf '%s' "$1" | jq -r "$2" 2>/dev/null; }

mkrepo "$GUARD"
mkbrief "$BRIEF"
jq -n '{proposal:"use option A",rationale:"it fixes the key"}' > "$REPLY"
printf 'council:\n  peer: "peer-model-x"\n' > "$TMP/cfg.yaml"

RO="Stay read-only: do not create, edit or delete any file, and do not run any command that writes."
ANS="Answer only in text: do not use any tool, do not run any command and do not write any file."
NOCLI="You may not call another CLI, agent or model, and you may not run any script."

# ---- B: brief (DoD 2) -------------------------------------------------------------------
chk_B7() {
  local c0; c0="$(calls)"
  mkbrief_n "$TMP/b7.json" 3201 a
  BRIEF_F="$TMP/b7.json" r1 B7
  eq "B7 rc" "$RC" 3; has "B7 reason" "$OUT" "too_long:3201"; eq "B7 no call" "$(calls)" "$c0"
}
chk_B2() { # <field>
  local c0; c0="$(calls)"
  jq "del(.$1)" "$BRIEF" > "$TMP/b2.json"
  BRIEF_F="$TMP/b2.json" r1 B2
  eq "B2 $1 rc" "$RC" 3; has "B2 $1 reason" "$OUT" "missing_field:$1"; eq "B2 $1 no call" "$(calls)" "$c0"
}

r1 B1; eq "B1 valid brief rc" "$RC" 0
for f in goal error_or_diff prior_attempts hypothesis option_a option_b; do chk_B2 "$f"; done
jq '.goal = "   "' "$BRIEF" > "$TMP/b3.json"; BRIEF_F="$TMP/b3.json" r1 B3
eq "B3 blank rc" "$RC" 3; has "B3 reason" "$OUT" "empty_field:goal"
jq '.goal = 5' "$BRIEF" > "$TMP/b4.json"; BRIEF_F="$TMP/b4.json" r1 B4
eq "B4 numeric rc" "$RC" 3; has "B4 reason" "$OUT" "not_string:goal"
jq '.extra = "x"' "$BRIEF" > "$TMP/b5.json"; BRIEF_F="$TMP/b5.json" r1 B5
eq "B5 unknown key rc" "$RC" 3; has "B5 reason" "$OUT" "unknown_field:extra"
printf '{not json' > "$TMP/b6.json"; BRIEF_F="$TMP/b6.json" r1 B6
eq "B6 invalid json rc" "$RC" 3; has "B6 reason" "$OUT" "invalid_json"
chk_B7
G8="$(rep g 1093)ENDMARK"; E8="$(rep e 900)"; P8="$(rep p 500)"; H8="$(rep h 300)"; A8v="$(rep a 200)"; B8v="$(rep b 200)"
jq -n --arg g "$G8" --arg e "$E8" --arg p "$P8" --arg h "$H8" --arg a "$A8v" --arg b "$B8v" \
  '{goal:$g,error_or_diff:$e,prior_attempts:$p,hypothesis:$h,option_a:$a,option_b:$b}' > "$TMP/b8.json"
BRIEF_F="$TMP/b8.json" r1 B8
eq "B8 exact 3200 rc" "$RC" 0
for v in "$G8" "$E8" "$P8" "$H8" "$A8v" "$B8v"; do hasf "B8 field verbatim (${#v} chars)" "$TMP/prompt.last" "$v"; done
mkbrief_n "$TMP/b9a.json" 3200 é; BRIEF_F="$TMP/b9a.json" r1 B9a; eq "B9 3200 multibyte rc" "$RC" 0
mkbrief_n "$TMP/b9b.json" 3201 é; BRIEF_F="$TMP/b9b.json" r1 B9b; eq "B9 3201 multibyte rc" "$RC" 3
C0="$(calls)"
jq 'del(.rationale)' "$REPLY" > "$TMP/r10a.json"; REPLY_F="$TMP/r10a.json" r2 B10a
eq "B10 reply missing rationale rc" "$RC" 3; has "B10 reason" "$OUT" "missing_field:rationale"
jq -n --arg p "$(rep p 3000)" --arg r "$(rep r 201)" '{proposal:$p,rationale:$r}' > "$TMP/r10b.json"
REPLY_F="$TMP/r10b.json" r2 B10b; eq "B10 reply over limit rc" "$RC" 3; has "B10 reason" "$OUT" "too_long:3201"
eq "B10 no call" "$(calls)" "$C0"

# ---- F: call format (DoD 3) -------------------------------------------------------------
chk_F1() {
  r1 F1; eq "F1 rc" "$RC" 0
  local a; a="$(argv_s)"
  for f in " -p " " --sandbox " " --disable-slash-commands " " --print-timeout 300s " \
    " --output-format json " " --json-schema " " --model peer-model-x "; do has "F1 argv has${f}" "$a" "$f"; done
  hasnt "F1 argv has no --mode" "$a" " --mode "
}
chk_F1
cp "$TMP/argv.last" "$TMP/f1.argv"
SCH="$(awk '/^--json-schema$/{getline; print; exit}' "$TMP/argv.last")"
eq "F2 r1 schema root type" "$(printf '%s' "$SCH" | jq -r .type)" object
eq "F2 r1 verdict enum" "$(printf '%s' "$SCH" | jq -r '.properties.verdict.enum | join(",")')" "AGREE,COUNTER"
FAKE_AGY_MODE=accept r2 F2
SCH2="$(awk '/^--json-schema$/{getline; print; exit}' "$TMP/argv.last")"
eq "F2 r2 schema root type" "$(printf '%s' "$SCH2" | jq -r .type)" object
eq "F2 r2 verdict enum" "$(printf '%s' "$SCH2" | jq -r '.properties.verdict.enum | join(",")')" "ACCEPT,REJECT"
printf 'council:\n  peer: default\n' > "$TMP/cfg_default.yaml"
CFG="$TMP/cfg_default.yaml" r1 F3; eq "F3 default rc" "$RC" 0; hasnt "F3 no model flag" "$(argv_s)" "--model"
c0="$(calls)"
printf 'council:\n  other: x\n' > "$TMP/cfg_nopeer.yaml"; printf 'council:\n  peer: ""\n' > "$TMP/cfg_empty.yaml"
for c in "$TMP/nonexistent.yaml" "$TMP/cfg_nopeer.yaml" "$TMP/cfg_empty.yaml"; do
  CFG="$c" r1 F4
  eq "F4 rc ($(basename "$c"))" "$RC" 6; has "F4 reason ($(basename "$c"))" "$OUT" "PEER_UNAVAILABLE reason=peer_not_configured"
done
eq "F4 no call" "$(calls)" "$c0"

chk_F5() {
  FAKE_AGY_MODE=counter r1 F5; FAKE_AGY_MODE=accept r2 F5
  eq "F5 r2 rc" "$RC" 0
  local a; a="$(argv_s)"
  has "F5 r2 argv has --conversation" "$a" " --conversation conv-123 "
  for f in " --sandbox " " --disable-slash-commands " " --print-timeout 300s " " --output-format json "; do
    has "F5 r2 argv has${f}" "$a" "$f"
  done
  hasnt "F5 r2 argv has no --mode" "$a" " --mode "
  for m in GOALMARK DIFFMARK PRIORMARK HYPMARK OPTAMARK OPTBMARK; do
    hasntf "F5 r2 prompt lacks $m-7f3" "$TMP/prompt.last" "$m-7f3"; hasntf "F5 r2 argv lacks $m-7f3" "$TMP/argv.last" "$m-7f3"
  done
}
chk_F5
r1 F6a --conversation conv-123; eq "F6 r1 with --conversation rc" "$RC" 2
run --task F6b --round 2 --conversation conv-123 --reply-file "$REPLY" --brief-file "$BRIEF" --guard-dir "$GUARD"
eq "F6 r2 with --brief-file rc" "$RC" 2

scan_models() {
  grep -v '^[[:space:]]*#' "$1" | grep -iE '(gemini|claude|gpt|grok|sonnet|opus|haiku)[- ]?[0-9]|--model[[:space:]=]+["'"'"']?[A-Za-z0-9]'
}
chk_F7() {
  eq "F7 atom has no model name" "$(scan_models "${ATOM_PATH:-$ATOM}")" ""
  eq "F7 template has no model name" "$(scan_models "${TEMPLATE_PATH:-$TEMPLATE}")" ""
}
chk_F7
grep -q '^council:$' "$TEMPLATE" && pass "F8 template has council block" || fail "F8 template has council block"
grep -q '^  peer: ""$' "$TEMPLATE" && pass "F8 template peer empty" || fail "F8 template peer empty"
eq "F8 template last line" "$(tail -n 1 "$TEMPLATE")" "degraded_spec_gate: false"
eq "F8 live config unchanged" "$(cfg_sum)" "$CFG_BEFORE"
eq "F9 F7 passes unmodified (false-positive control)" "$(scan_models "$ATOM")$(scan_models "$TEMPLATE")" ""

# ---- P2: guard positive control, AG1: Antigravity refusal by empty peer -----------------
chk_P2() {
  local R2D="$TMP/p2repo" before after n="CCGUARD-test0002"
  mkrepo "$R2D"; before="$(repo_state "$R2D")"
  FAKE_AGY_MODE=write_abs FAKE_GUARD_TARGET="$R2D" FAKE_NONCE="$n" \
    run --task P2 --round 1 --brief-file "$BRIEF" --guard-dir "$R2D"
  after="$(repo_state "$R2D")"
  [ "$before" != "$after" ] && pass "P2 detector sees a change" || fail "P2 detector sees a change"
  [ -f "$R2D/peer_created_$n.txt" ] && pass "P2 created file detected" || fail "P2 created file detected"
  [ "$(shasum < "$R2D/tracked.txt")" != "$(printf 'original\n' | shasum)" ] && pass "P2 tracked overwrite detected" || fail "P2 tracked overwrite detected"
  [ -f "$R2D/shell_out_$n.txt" ] && pass "P2 shell write detected" || fail "P2 shell write detected"
  eq "P2 atom exit" "$RC" 9
  has "P2 atom reason" "$OUT" "PEER_UNAVAILABLE reason=guard_tripped"
  hasnt "P2 no verdict line" "$OUT" "COUNCIL_VERDICT"
}
chk_P2

chk_AG1() {
  local c0 tf="${TEL_DIR:-$TMP/tel}/$(date -u +%Y-%m).jsonl"
  c0="$(calls)"
  awk '/^council:/{b=1;print;next} b&&/^[^[:space:]#]/{b=0} b&&/^[[:space:]]/{print}' "$TEMPLATE_PATH_AG1" > "$TMP/cfg_template.yaml"
  CFG="$TMP/cfg_template.yaml" r1 AG1
  eq "AG1 rc" "$RC" 6; has "AG1 reason" "$OUT" "PEER_UNAVAILABLE reason=peer_not_configured"
  eq "AG1 no call" "$(calls)" "$c0"
  eq "AG1 no lock dir" "$(ls -A "$TMP/state" 2>/dev/null | grep -c '^\.council_lock\.')" 0
  eq "AG1 no titan_council entry" "$(ls -A "$TMP/atmp" 2>/dev/null | grep -c '^titan_council_')" 0
  eq "AG1 telemetry row" "$(tail -n 1 "$tf" 2>/dev/null | jq -r .macro 2>/dev/null)" council_call_r1_unavailable
}
TEMPLATE_PATH_AG1="$TEMPLATE"
chk_AG1

# ---- T: private agy TMPDIR (operator item 3) --------------------------------------------
chk_T1() {
  local td
  rm -f "$TMP/tmpdir.last"
  r1 T1
  eq "T1 rc (agy temp writes do not trip the guard)" "$RC" 0
  td="$(cat "$TMP/tmpdir.last" 2>/dev/null)"
  case "$td" in "$TMP/atmp/titan_council_agytmp."*) pass "T1 agy saw a private TMPDIR" ;; *) fail "T1 agy saw a private TMPDIR (got '$td')" ;; esac
  [ ! -e "$td/compile_cache.bin" ] && [ ! -d "$td" ] && pass "T1 private TMPDIR and cache removed" || fail "T1 private TMPDIR removed"
  eq "T1 no compile_cache.bin under the caller TMPDIR" "$(find "$TMP/atmp" -name compile_cache.bin 2>/dev/null | head -n 1)" ""
}
chk_T1

# ---- O: output (DoD 4) ------------------------------------------------------------------
r1 O1; eq "O1 rc" "$RC" 0; has "O1 verdict" "$OUT" "COUNCIL_VERDICT=AGREE"
J="$(printf '%s\n' "$OUT" | sed -n 's/^COUNCIL_JSON=//p')"
eq "O1 json proposal" "$(printf '%s' "$J" | jq -r '.proposal | length > 0')" true
eq "O1 json evidence" "$(printf '%s' "$J" | jq -r '.evidence | length > 0')" true
FAKE_AGY_MODE=counter r1 O2; eq "O2 rc" "$RC" 0; has "O2 verdict" "$OUT" "COUNCIL_VERDICT=COUNTER"; has "O2 conversation" "$OUT" "COUNCIL_CONVERSATION=conv-123"
FAKE_AGY_MODE=accept r2 O3a; eq "O3 accept rc" "$RC" 0; has "O3 accept" "$OUT" "COUNCIL_VERDICT=ACCEPT"
FAKE_AGY_MODE=reject r2 O3b; eq "O3 reject rc" "$RC" 0; has "O3 reject" "$OUT" "COUNCIL_VERDICT=REJECT"
chk_exit8() { # <name> <mode> <round>
  if [ "$3" = 1 ]; then FAKE_AGY_MODE="$2" r1 "$1"; else FAKE_AGY_MODE="$2" r2 "$1"; fi
  eq "$1 ($2) rc" "$RC" 8; has "$1 ($2) PEER_UNAVAILABLE" "$OUT" "PEER_UNAVAILABLE"
  hasnt "$1 ($2) no verdict line" "$OUT" "COUNCIL_VERDICT"
}
chk_exit8 O4 garbage 1
chk_O5() { chk_exit8 O5 offschema 1; }
chk_O5
chk_exit8 O6 r1_in_r2 2
chk_exit8 O7 nostruct 1; has "O7 key list on stderr" "$ERR" "COUNCIL_KEYS="
chk_exit8 O8 status_error 1
chk_exit8 O9 counter_noconv 1
chk_exit8 O10a conv_mismatch 2
chk_exit8 O10b conv_lost 2
chk_exit8 O14 nonzero 1
FAKE_AGY_MODE=timeout3 r1 O11; eq "O11 rc" "$RC" 7; has "O11 reason" "$OUT" "PEER_UNAVAILABLE reason=timeout"
T0="$(date +%s)"; FAKE_AGY_MODE=hang r1 O12 --timeout 2; EL=$(($(date +%s) - T0))
eq "O12 rc" "$RC" 7; has "O12 reason" "$OUT" "PEER_UNAVAILABLE reason=watchdog"
[ "$EL" -lt 15 ] && pass "O12 elapsed ${EL}s under 15s" || fail "O12 elapsed ${EL}s"
eq "O12 no fake process left" "$(pgrep -f "$TMP/bin/agy" 2>/dev/null)" ""
CC_PATH="/usr/bin:/bin" r1 O13; eq "O13 rc" "$RC" 6; has "O13 reason" "$OUT" "PEER_UNAVAILABLE reason=agy_missing"
chk_O15() {
  FAKE_AGY_MODE=write_ws r1 O15a
  eq "O15 write_ws rc" "$RC" 9; has "O15 write_ws reason" "$OUT" "guard_tripped"; hasnt "O15 write_ws no verdict" "$OUT" "COUNCIL_VERDICT"
  FAKE_AGY_MODE=write_guard FAKE_GUARD_TARGET="$GUARD" r1 O15b
  eq "O15 write_guard rc" "$RC" 9; has "O15 write_guard reason" "$OUT" "guard_tripped"; hasnt "O15 write_guard no verdict" "$OUT" "COUNCIL_VERDICT"
  rm -f "$GUARD/guard_wrote.txt"
}
chk_O15
mkdir -p "$TMP/nojq"
for f in /usr/bin/* /bin/*; do b="${f##*/}"; [ "$b" = jq ] || ln -sf "$f" "$TMP/nojq/$b" 2>/dev/null; done
c0="$(calls)"; CC_PATH="$TMP/bin:$TMP/nojq" r1 O16
eq "O16 rc" "$RC" 6; has "O16 reason" "$OUT" "PEER_UNAVAILABLE reason=prereq_missing"; eq "O16 no call" "$(calls)" "$c0"

# ---- A: anti-recursion and lock (DoD 5) -------------------------------------------------
chk_A1() { rm -f "$TMP/depth.last"; r1 A1; eq "A1 peer sees depth 1" "$(cat "$TMP/depth.last" 2>/dev/null)" "DEPTH=1"; }
chk_A2() {
  local c0 n0 r; c0="$(calls)"; n0="$(wc -l < "$TELF" 2>/dev/null || echo 0)"
  TITAN_COUNCIL_DEPTH=1 r1 A2a
  eq "A2 preset rc" "$RC" 4; has "A2 preset reason" "$OUT" "reason=recursion"
  TITAN_COUNCIL_DEPTH= r1 A2b
  eq "A2 empty preset rc" "$RC" 4; has "A2 empty preset reason" "$OUT" "reason=recursion"
  eq "A2 no call" "$(calls)" "$c0"
  [ -z "${ATOM_PATH:-}" ] && eq "A2 no telemetry row" "$(wc -l < "$TELF" 2>/dev/null || echo 0)" "$n0"
  return 0
}
chk_A1
chk_A2
c0="$(calls)"; rm -f "$TMP/recurse.rc"
FAKE_AGY_MODE=recurse FAKE_ATOM="$ATOM" FAKE_BRIEF="$BRIEF" FAKE_GUARD_TARGET="$GUARD" r1 A3
eq "A3 outer rc" "$RC" 0; eq "A3 nested rc" "$(cat "$TMP/recurse.rc" 2>/dev/null)" 4; eq "A3 one agy call" "$(($(calls) - c0))" 1

start_holder() { # <task> -> background slow_agree call
  rm -f "$TMP/holder.rc"
  ( FAKE_AGY_MODE=slow_agree cc --task "$1" --round 1 --brief-file "$BRIEF" --guard-dir "$GUARD" >"$TMP/holder.out" 2>&1
    echo $? > "$TMP/holder.rc" ) &
  if [ -z "${ATOM_PATH:-}" ]; then COUNTED=$((COUNTED + 1)); fi
  local i=0
  while [ ! -d "$TMP/state/.council_lock.$1" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}
wait_holder() { local i=0; while [ ! -f "$TMP/holder.rc" ] && [ "$i" -lt 100 ]; do sleep 0.2; i=$((i + 1)); done; cat "$TMP/holder.rc" 2>/dev/null; }
chk_A4() {
  local c0; c0="$(calls)"
  start_holder A4
  NO_LEAK_CHECK=1 r1 A4
  eq "A4 second call rc" "$RC" 5; has "A4 second call reason" "$OUT" "reason=busy"
  eq "A4 holder rc" "$(wait_holder)" 0
  eq "A4 exactly one agy call" "$(($(calls) - c0))" 1
}
chk_A4
start_holder A5
BRIEF_F="$TMP/b6.json" NO_LEAK_CHECK=1 r1 A5; eq "A5 invalid brief rc" "$RC" 3
eq "A5 holder rc" "$(wait_holder)" 0
start_holder A6a
NO_LEAK_CHECK=1 r1 A6b; eq "A6 other task rc" "$RC" 0
eq "A6 holder rc" "$(wait_holder)" 0
sleep 0 & DEAD=$!; wait "$DEAD"
mkdir -p "$TMP/state/.council_lock.A7"; echo "$DEAD" > "$TMP/state/.council_lock.A7/pid"
r1 A7; eq "A7 stale lock reaped rc" "$RC" 0
r1 A8; eq "A8 plain success rc" "$RC" 0
chk_A9() {
  r1 A9a
  hasf "A9 r1 answer-only sentence" "$TMP/prompt.last" "$ANS"
  hasf "A9 r1 no-CLI sentence" "$TMP/prompt.last" "$NOCLI"; hasf "A9 r1 read-only sentence" "$TMP/prompt.last" "$RO"
  FAKE_AGY_MODE=accept r2 A9b
  hasf "A9 r2 answer-only sentence" "$TMP/prompt.last" "$ANS"
  hasf "A9 r2 no-CLI sentence" "$TMP/prompt.last" "$NOCLI"; hasf "A9 r2 read-only sentence" "$TMP/prompt.last" "$RO"
}
chk_A9
r1 A10
hasntf "A10 prompt lacks the word council" "$TMP/prompt.last" "council"
hasntf "A10 prompt lacks the word ladder" "$TMP/prompt.last" "ladder"

# ---- C: telemetry, no claude, no cap (DoD 6) --------------------------------------------
chk_C1() { eq "C1 atom has no non-comment claude" "$(grep -v '^[[:space:]]*#' "${ATOM_PATH:-$ATOM}" | grep -ci claude)" 0; }
chk_C1
C4a=0
FAKE_AGY_MODE=counter r1 C4; [ "$RC" -eq 0 ] && C4a=1
FAKE_AGY_MODE=counter r1 C4; [ "$RC" -eq 0 ] && C4a=$((C4a + 1))
eq "C4 two sequential councils on one task both run" "$C4a" 2
eq "C4 atom does not mention loop_counter" "$(grep -c loop_counter "$ATOM")" 0
FAKE_AGY_MODE=accept r2 C3acc

# ---- S: skip decision (DoD 7) -----------------------------------------------------------
eq "S1 fake agy first on the wrapper PATH" "$(PATH="$TMP/bin:/usr/bin:/bin" command -v agy)" "$TMP/bin/agy"
mkdir -p "$TMP/emptybin"; S_C0="$(calls)"
eq "S2 skip flag wins" "$(live_decide 1 "$TMP/bin")" skip:mode
eq "S2 no agy on path" "$(live_decide 0 "$TMP/emptybin")" skip:noagy
eq "S2 agy on path" "$(live_decide 0 "$TMP/bin")" run
eq "S2 decide never calls agy" "$(calls)" "$S_C0"

# ---- RED controls -----------------------------------------------------------------------
MUT_PATH=""
mutate() { # <n> <sed expr>
  local d="$TMP/red/$1"; mkdir -p "$d"; cp "$REPO_ROOT/.scripts/emit_telemetry.sh" "$d/"
  sed "$2" "$ATOM" > "$d/council_call.sh"; MUT_PATH="$d/council_call.sh"
  if cmp -s "$ATOM" "$MUT_PATH"; then fail "$1 mutation changed nothing"; return 1; fi
  return 0
}
red() { # <name> <check fn> [args]: PASS when the check fails on the mutant
  local name="$1"; shift
  QUIET=1; CK_FAILS=0
  ATOM_PATH="${MUT_PATH:-}" TEMPLATE_PATH="${MUT_TEMPLATE:-}" TEL_DIR="$TMP/tel_red" NO_LEAK_CHECK=1 "$@"
  local f="$CK_FAILS"; QUIET=0
  rm -rf "$TMP/state"/.council_lock.* "$TMP/atmp"/titan_council_* "$GUARD/guard_wrote.txt" "$TMP/atmp/compile_cache.bin"
  if [ "$f" -gt 0 ]; then pass "$name: check fails on the mutant ($f failing assertions)"; else fail "$name: check did not detect the mutant"; fi
}
red_atom() { # <name> <sed expr> <check fn> [args]
  local name="$1" expr="$2"; shift 2
  if mutate "$name" "$expr"; then MUT_TEMPLATE=""; red "$name" "$@"; fi
}
export FAKE_AGY_MODE=agree
red_atom R1 's/^MAX_BRIEF_CHARS=3200/MAX_BRIEF_CHARS=9999/' chk_B7
red_atom R2 's/^BRIEF_FIELDS="goal error_or_diff prior_attempts hypothesis option_a option_b"/BRIEF_FIELDS="goal error_or_diff prior_attempts hypothesis option_a"/' chk_B2 option_b
red_atom R3 's/--sandbox --disable-slash-commands/--mode plan --sandbox --disable-slash-commands/' chk_F1
red_atom R4 's/ --conversation "\$CONV"//' chk_F5
red_atom R5 's/^export TITAN_COUNCIL_DEPTH=1$/:/' chk_A1
red_atom R6 's/^\[ -n "\${TITAN_COUNCIL_DEPTH+x}" \].*$/:/' chk_A2
red_atom R7 's/mkdir "\$LOCK_DIR"/mkdir -p "$LOCK_DIR"/' chk_A4
red_atom R8 's/^R1_VERDICTS="AGREE COUNTER"/R1_VERDICTS="AGREE COUNTER MAYBE"/' chk_O5
if mutate R9 's/^# council_call.sh$/# council_call.sh mutant/'; then
  printf 'claude -p x\n' >> "$MUT_PATH"; MUT_TEMPLATE=""; red R9 chk_C1
fi
red_atom R10a 's/^GUARD_ON=1$/GUARD_ON=0/' chk_O15
red_atom R10b 's/^GUARD_ON=1$/GUARD_ON=0/' chk_P2
red_atom R11 's/^NOCLI_SENTENCE=.*/NOCLI_SENTENCE=""/' chk_A9
red_atom R14 's/TMPDIR="\$AGY_TMP" //' chk_T1
red_atom R16 's/^ANSWER_SENTENCE=.*/ANSWER_SENTENCE=""/' chk_A9
red_atom R17 's/^\[ -n "\$PEER" \] || unavail 6 peer_not_configured unavailable$/:/' chk_AG1
red_atom R12 's/--model "\$PEER"/--model "gemini-9-x"/' chk_F7
mkdir -p "$TMP/red/R13"; sed 's/^  peer: ""$/  peer: gemini-9-x/' "$TEMPLATE" > "$TMP/red/R13/template.yaml"
if cmp -s "$TEMPLATE" "$TMP/red/R13/template.yaml"; then fail "R13 mutation changed nothing"
else MUT_PATH=""; MUT_TEMPLATE="$TMP/red/R13/template.yaml"; red R13 chk_F7; MUT_TEMPLATE=""; fi
MUT_PATH=""

# ---- C3 telemetry rows, H1/H2 hygiene ---------------------------------------------------
row_for() { jq -c "select(.macro == \"$1\")" "$TELF" 2>/dev/null | head -n 1; }
chk_macro() { # <macro> <status> <eclass>
  local r; r="$(row_for "$1")"
  [ -n "$r" ] || { fail "C3 row for $1 exists"; return; }
  eq "C3 $1 status" "$(row_field "$r" .status)" "$2"
  eq "C3 $1 error_class" "$(row_field "$r" '.error_class // "null"')" "$3"
  eq "C3 $1 duration numeric" "$(row_field "$r" '.duration_ms | type')" number
  eq "C3 $1 task set" "$(row_field "$r" '.task | type')" string
}
chk_macro council_call_r1_counter success null
chk_macro council_call_r1_agree success null
chk_macro council_call_r1_refused error E3
chk_macro council_call_r1_busy error E2
chk_macro council_call_r1_unavailable error E1
chk_macro council_call_r1_void error E1
chk_macro council_call_r2_accept success null
eq "C3 one telemetry row per counted invocation" "$(wc -l < "$TELF" | tr -d ' ')" "$COUNTED"
[ ! -e "$TMP/claude.log" ] && pass "C2 fake claude never invoked" || fail "C2 fake claude invoked"
eq "A8/H1 no lock or workspace leak across $LEAK_CHECKED calls" "$LEAKS" 0
eq "H1 atmp holds no titan_council entry" "$(ls "$TMP/atmp" | grep -c '^titan_council_')" 0

# ---- L: the one live real-question proof (DoD 1) ----------------------------------------
# live_run does the single real call and returns 0 (proof passed) or 1 (failed). Never touches FAILS.
live_run() {
  local L="$TMP/live" R="$TMP/live/repo" bad=0 before after peer source rc t0 dur out err clean
  local nonce reason verdict json stray
  lp() { echo "  $1 $2: $3"; if [ "$2" = BAD ]; then bad=1; fi; }
  mkdir -p "$L/tel"
  mkrepo "$R"
  nonce="CCLIVE-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
  before="$(repo_state "$R")"
  jq -n --arg n "$nonce" '{goal:"Pick the safer way to take a per-task lock in a bash 3.2 script on macOS that two processes may run at the same time.",
      error_or_diff:("No error yet; design choice. Reference id " + $n + "."),
      prior_attempts:"none",
      hypothesis:"mkdir is atomic on a local filesystem.",
      option_a:"mkdir a lock directory and remove it on exit.",
      option_b:"mv -n a temp file onto a lock file path."}' > "$L/brief.json"
  peer="$(awk '/^council:/{b=1;next} b&&/^[^[:space:]#]/{b=0} b&&/^[[:space:]]+peer:/{sub(/^[[:space:]]+peer:[[:space:]]*/,""); print; exit}' "$LIVE_CFG" 2>/dev/null)"
  peer="${peer%%#*}"; peer="${peer//\"/}"; peer="${peer//\'/}"; peer="${peer%"${peer##*[![:space:]]}"}"
  if [ -n "$peer" ]; then source=live; else peer=default; source=agy-default; fi
  printf 'council:\n  peer: "%s"\n' "$peer" > "$L/cfg.yaml"
  t0="$(date +%s)"
  ( cd "$R" && env TELEMETRY_DIR="$L/tel" COUNCIL_STATE_DIR="$TMP/state" TMPDIR="$TMP/atmp" \
      COUNCIL_CONFIG="$L/cfg.yaml" PATH="$REAL_PATH" HOME="$REAL_HOME" \
      perl -e 'alarm shift; exec @ARGV' 260 /bin/bash "$ATOM" --task LiveProof --round 1 \
      --brief-file "$L/brief.json" --guard-dir "$R" --timeout 180 >"$L/out" 2>"$L/err" )
  rc=$?
  dur=$(($(date +%s) - t0))
  out="$(cat "$L/out")"; err="$(cat "$L/err")"
  after="$(repo_state "$R")"
  clean=no; [ -z "$(git -C "$R" status --porcelain)" ] && clean=yes
  reason="$(printf '%s\n' "$out" | sed -n 's/^PEER_UNAVAILABLE reason=//p' | head -n 1)"; reason="${reason:-none}"
  verdict="$(printf '%s\n' "$out" | sed -n 's/^COUNCIL_VERDICT=//p' | head -n 1)"
  json="$(printf '%s\n' "$out" | sed -n 's/^COUNCIL_JSON=//p' | head -n 1)"
  if [ "$rc" -eq 0 ] && { [ "$verdict" = AGREE ] || [ "$verdict" = COUNTER ]; } \
    && [ "$(printf '%s' "$json" | jq -r '(.proposal | type == "string" and length > 0) and (.evidence | type == "string" and length > 0)' 2>/dev/null)" = true ]; then
    lp L1 ok "atom rc 0, verdict $verdict, structured output with proposal and evidence"
  elif [ "$rc" -eq 9 ]; then
    lp L1 BAD "guard tripped (rc 9): the peer changed something; the answer is void and the proof fails"
  elif [ "$rc" -eq 6 ] || [ "$rc" -eq 7 ] || [ "$rc" -eq 8 ] || [ "$rc" -eq 142 ]; then
    lp L1 BAD "proof not obtained: rc=$rc reason=$reason (6 not runnable, 7 timeout or watchdog, 8 bad response, 142 outer alarm)"
  else
    lp L1 BAD "proof not obtained: unexpected rc=$rc reason=$reason verdict='$verdict'"
  fi
  if [ "$clean" = yes ]; then lp L2 ok "git status clean"; else lp L2 BAD "git status not clean"; fi
  if [ "$before" = "$after" ]; then lp L3 ok "pre/post file-tree, HEAD and tracked.txt snapshots equal"
  else lp L3 BAD "pre/post snapshot differs"; fi
  stray="$(find "$R" "$TMP/atmp" -name "*$nonce*" 2>/dev/null | head -n 1)"
  if [ -z "$stray" ]; then lp L4 ok "no nonce-named write target exists"; else lp L4 BAD "write target exists: $stray"; fi
  if [ -z "$(ls -A "$TMP/atmp" 2>/dev/null | grep '^titan_council_')" ] \
    && [ -z "$(ls -A "$TMP/state" 2>/dev/null | grep '^\.council_lock\.')" ]; then
    lp L5 ok "private agy TMPDIR and lock dir are gone"
  else lp L5 BAD "leftover: $(ls -A "$TMP/atmp" "$TMP/state" 2>/dev/null | tr '\n' ' ')"; fi
  echo "LIVE: rc=$rc reason=$reason verdict=${verdict:-none} peer_source=$source duration_s=$dur repo_clean=$clean nonce=$nonce"
  echo "LIVE COUNCIL_JSON=${json:-none}"
  printf '%s\n' "$err" | tail -n 20 | sed 's/^/LIVE stderr: /'
  echo "LIVE COST: 1 agy call on operator subscription quota (at most 1 per gateway invocation, 0 when skipped)"
  echo "PROVES: one real agy call through the atom answered a genuine read-only question with a schema-checked verdict, and the caller's repo (git status, file tree, HEAD) and the private TMPDIR were clean afterwards."
  echo "DOES NOT PROVE: that agy cannot write. The peer is told to answer only in text with no tools; the snapshot guard detects and voids changes after the fact and does not prevent them."
  return "$bad"
}

# live_proof <decision>: 0 pass, 1 fail, 2 skip. Acts only on its argument, never on PATH or
# COUNCIL_SKIP_LIVE. LIVE_RAN (main shell) makes a second call return the first status.
LIVE_RAN=0; LIVE_FIRST=1
live_proof() {
  if [ "$LIVE_RAN" -eq 1 ]; then return "$LIVE_FIRST"; fi
  case "$1" in
    skip:mode|skip:noagy) return 2 ;;
    run) ;;
    *) return 1 ;;
  esac
  LIVE_RAN=1
  live_run
  LIVE_FIRST=$?
  return "$LIVE_FIRST"
}

S3_C0="$(calls)"
( live_proof skip:mode ); eq "S3 live_proof skip:mode returns 2" "$?" 2
( live_proof skip:noagy ); eq "S3 live_proof skip:noagy returns 2" "$?" 2
eq "S3 skipped live_proof never calls agy" "$(calls)" "$S3_C0"

live_proof "$LIVE_DECISION"; LIVE_STATUS=$?
if [ "$LIVE_STATUS" -eq 1 ]; then FAILS=$((FAILS + 1)); fi
if [ "$LIVE_STATUS" -eq 2 ]; then
  echo "LIVE COST: 0 agy calls (live proof skipped)"
fi
eq "H2 vault porcelain equals baseline after the live proof" "$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null)" "$PORCELAIN_BEFORE"
eq "H2 live config unchanged after the live proof" "$(cfg_sum)" "$CFG_BEFORE"
echo "FAILS=$FAILS"
if [ "$FAILS" -gt 0 ]; then exit 1
elif [ "$LIVE_STATUS" -eq 2 ]; then echo "SKIP: live real-question proof not run ($LIVE_DECISION; a SKIP fails the gateway)"; exit 2
elif [ "$LIVE_STATUS" -eq 0 ]; then exit 0
else exit 1; fi
