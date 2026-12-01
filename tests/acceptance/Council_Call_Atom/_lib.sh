#!/usr/bin/env bash
# Shared helpers for Council_Call_Atom acceptance tests. The atom runs under /bin/bash (3.2) against a
# scripted fake agy on an isolated PATH; every write goes under a mktemp dir. No real agy call is ever
# made here (the gateway tests/test_council_call.sh owns the single live proof).
set -uo pipefail
export LC_ALL=C TZ=UTC ACC_SKIP_GATEWAY=1
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=acc GIT_AUTHOR_EMAIL=acc@example.invalid GIT_COMMITTER_NAME=acc GIT_COMMITTER_EMAIL=acc@example.invalid
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE TITAN_COUNCIL_DEPTH TELEMETRY_DIR COUNCIL_CONFIG COUNCIL_STATE_DIR \
  COUNCIL_WATCHDOG_GRACE_S COUNCIL_SKIP_LIVE FAKE_STDOUT FAKE_SIDE FAKE_ERR FAKE_RC
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
ATOM="$VAULT/.scripts/council_call.sh"
GATEWAY="$VAULT/tests/test_council_call.sh"
TEMPLATE="$VAULT/00_Templates/Orchestrator_Config_Template.yaml"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'jobs -p | xargs kill 2>/dev/null; chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
FAILED=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1" >&2; FAILED=1; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
has()   { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1 (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1 (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }

[ -f "$ATOM" ] || { echo "FAIL: $ATOM missing" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq missing" >&2; exit 1; }

mkdir -p "$TMP/bin" "$TMP/atmp" "$TMP/state" "$TMP/tel" "$TMP/home"
export FAKE_DIR="$TMP"
: > "$TMP/agy.log"

# Scripted fake agy. Records argv/env/cwd listing; runs $FAKE_SIDE (shell snippet); prints $FAKE_STDOUT
# (default: a valid round-1 AGREE) and exits $FAKE_RC (default 0).
cat > "$TMP/bin/agy" <<'FAKE'
#!/bin/bash
D="${FAKE_DIR:?}"
{
  echo "<<BEGIN>>"
  for a in "$@"; do printf '<<ARG>>\n%s\n' "$a"; done
  echo "DEPTH=${TITAN_COUNCIL_DEPTH-unset}"
  echo "PWD=$PWD"
  echo "TMPDIR=${TMPDIR-unset}"
  echo "LS=$(ls -A | tr '\n' ' ')"
  echo "<<END>>"
} >> "$D/agy.log"
prompt=""; skip=0; : > "$D/argv.last"
for a in "$@"; do
  if [ "$skip" = 1 ]; then prompt="$a"; skip=0; continue; fi
  if [ "$a" = "-p" ]; then skip=1; echo "-p" >> "$D/argv.last"; continue; fi
  printf '%s\n' "$a" >> "$D/argv.last"
done
printf '%s' "$prompt" > "$D/prompt.last"
printf '%s\n' "$PWD" > "$D/pwd.last"
[ -n "${FAKE_SIDE:-}" ] && eval "$FAKE_SIDE"
[ -n "${FAKE_ERR:-}" ] && printf '%s\n' "$FAKE_ERR" >&2
if [ -n "${FAKE_STDOUT+x}" ]; then printf '%s\n' "$FAKE_STDOUT"
else printf '%s\n' '{"conversation_id":"conv-123","status":"SUCCESS","structured_output":{"verdict":"AGREE","proposal":"use option A","evidence":"the brief says so"}}'; fi
exit "${FAKE_RC:-0}"
FAKE
chmod +x "$TMP/bin/agy"

R1_OK() { printf '{"conversation_id":"conv-123","status":"SUCCESS","structured_output":{"verdict":"%s","proposal":"p","evidence":"e"}}' "$1"; }
R2_OK() { printf '{"conversation_id":"conv-123","status":"SUCCESS","structured_output":{"verdict":"%s","reason":"r"}}' "$1"; }

# cc <atom args...>: isolated atom run. CFG, CC_PATH, TMPDIR_OVERRIDE tune the environment.
cc() {
  env TELEMETRY_DIR="$TMP/tel" COUNCIL_STATE_DIR="$TMP/state" TMPDIR="${TMPDIR_OVERRIDE:-$TMP/atmp}" \
    HOME="$TMP/home" COUNCIL_CONFIG="${CFG:-$TMP/cfg.yaml}" COUNCIL_WATCHDOG_GRACE_S="${GRACE:-1}" \
    PATH="${CC_PATH:-$TMP/bin:/usr/bin:/bin}" /bin/bash "$ATOM" "$@"
}
# run <atom args...>: sets OUT ERR RC
run() { OUT="$(cc "$@" 2>"$TMP/stderr.txt")"; RC=$?; ERR="$(cat "$TMP/stderr.txt")"; }

GUARD="$TMP/guard"; BRIEF="$TMP/brief.json"; REPLY="$TMP/reply.json"
r1() { local t="$1"; shift; run --task "$t" --round 1 --brief-file "${BRIEF_F:-$BRIEF}" --guard-dir "${GUARD_D:-$GUARD}" "$@"; }
r2() { local t="$1"; shift; run --task "$t" --round 2 --conversation conv-123 --reply-file "${REPLY_F:-$REPLY}" --guard-dir "${GUARD_D:-$GUARD}" "$@"; }
calls() { local n; n="$(grep -c '^<<BEGIN>>$' "$TMP/agy.log" 2>/dev/null)"; echo "${n:-0}"; }
argv_s() { tr '\n' ' ' < "$TMP/argv.last" | sed 's/^/ /'; }
rep() { local c="$1" n="$2" s; s="$(printf "%${n}s" "")"; printf '%s' "${s// /$c}"; }
leftovers() { { ls -A "$TMP/atmp" 2>/dev/null | grep '^titan_council_'; ls -A "$TMP/state" 2>/dev/null | grep '^\.council_lock\.'; } | tr '\n' ' '; }
telrows() { cat "$TMP/tel"/*.jsonl 2>/dev/null | wc -l | tr -d ' '; }
last_row() { tail -n 1 "$TMP/tel"/*.jsonl 2>/dev/null; }

mkrepo() {
  local d="$1"; rm -rf "$d"; mkdir -p "$d"; git -C "$d" init -q -b main 2>/dev/null
  printf 'original\n' > "$d/tracked.txt"; git -C "$d" add tracked.txt; git -C "$d" commit -q -m init
}
mkbrief() {
  jq -n '{goal:"GOALMARK-9c1 the build fails after the cache change",
          error_or_diff:"DIFFMARK-9c1 stale artifact is served",
          prior_attempts:"PRIORMARK-9c1 cleared the cache once",
          hypothesis:"HYPMARK-9c1 the key ignores the lockfile",
          option_a:"OPTAMARK-9c1 add the lockfile to the key",
          option_b:"OPTBMARK-9c1 drop the cache"}' > "$1"
}
mkrepo "$GUARD"; mkbrief "$BRIEF"
jq -n '{proposal:"PROPMARK-9c1 use option A",rationale:"RATMARK-9c1 it fixes the key"}' > "$REPLY"
printf 'council:\n  peer: "peer-model-x"\n' > "$TMP/cfg.yaml"
