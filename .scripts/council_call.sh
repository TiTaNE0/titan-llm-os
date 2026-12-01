#!/usr/bin/env bash
# council_call.sh
#
# The only path for a cross-engine council call from Claude Code to the agy CLI. One
# structured brief goes in, one schema-checked verdict comes out. Round 1 takes a six-field
# JSON brief and returns AGREE or COUNTER (with proposal and evidence). Round 2 resumes the
# round-1 conversation, sends only the caller's short reply (never the brief again) and
# returns ACCEPT or REJECT.
#
# Usage:
#   council_call.sh --task <name> --round 1 --brief-file <path> --guard-dir <git work tree>
#                   [--timeout <seconds>] [--source-persona <name>]
#   council_call.sh --task <name> --round 2 --conversation <id> --reply-file <path>
#                   --guard-dir <git work tree> [--timeout <seconds>] [--source-persona <name>]
#   council_call.sh -h|--help
#
# Brief file (round 1): JSON object with exactly goal, error_or_diff, prior_attempts,
# hypothesis, option_a, option_b. Reply file (round 2): exactly proposal, rationale. Each
# value is a non-blank string; the sum of the value lengths (characters) is at most 3200.
# A longer or incomplete file is refused (exit 3, no call). Nothing is ever truncated.
#
# The peer model id comes from the council.peer key of Orchestrator_Config.yaml (override
# the file with COUNCIL_CONFIG). Empty or absent means no council. The value "default" uses
# the agy default model.
#
# What protects the caller's files (honest statement): agy is NOT read-only under the
# operator's agy settings (non-workspace access allowed, broad permissions, no deny list); it
# can write. There is no --mode flag. Protection is two layers: (1) the prompt tells the peer
# to answer only in text, with no tools, no commands and no file writes; (2) a before/after
# snapshot of the throwaway workspace and of --guard-dir detects any change and voids the
# answer (exit 9). The guard DETECTS changes; it does not prevent them, and it cannot see
# writes outside those two directories. Other hygiene, also not prevention: --sandbox, a
# throwaway empty workspace outside any git repo, and a private TMPDIR for agy (mktemp -d,
# removed on exit) so its node compile cache never lands in the shared temp dir.
#
# Antigravity: no reliable signal says the orchestrator itself runs inside the Antigravity
# harness (same model family as the peer), so none is invented. An empty or absent
# council.peer is the refusal (exit 6, peer_not_configured); leave it empty in Antigravity
# projects.
#
# Anti-recursion: TITAN_COUNCIL_DEPTH=1 is exported to the peer; the atom refuses to run
# when it is already set (even empty). A per-task mkdir lock refuses a second concurrent
# council on the same task. The prompt tells the peer it may not call another CLI.
#
# The per-task cap (2 per task) is counted by the caller in [[Resolution_Ladder_Wiring]],
# not here. The atom keeps no count and never charges that cap.
#
# Contract: Tool_Registry.md § council_call (registration deferred to
#           [[Graduate_Autonomy_v2_1_Kernel]] — no Brain file is edited here).
# Persona Gate: none (operational guard).
# Telemetry: MANDATORY, one row per call after argument parsing
#            (macro council_call_r<round>_<agree|counter|accept|reject|refused|busy|unavailable|void>).
# Idempotent: No (each call spends peer quota).
#
# stdout: exit 0 prints COUNCIL_VERDICT=<v>, COUNCIL_CONVERSATION=<id> (round 1, COUNTER
# always, AGREE when present) and COUNCIL_JSON=<compact verdict>. Exits 3-5 print
# COUNCIL_REFUSED reason=<r>; exits 6-9 print PEER_UNAVAILABLE reason=<r>.
# stderr (diagnostic, not a caller contract): on exit 8, COUNCIL_KEYS=<agy top-level keys>
# when agy stdout parsed as JSON; on exits 7 and 8, the last 5 agy stderr lines prefixed
# AGY_STDERR_TAIL: ; on exit 9, up to 5 COUNCIL_CHANGED lines.
#
# Exit codes (distinct):
#   0  valid verdict for the round
#   2  usage or argument error (no call, no telemetry)
#   3  brief or reply refused (E3)
#   4  recursion refused, TITAN_COUNCIL_DEPTH is set (no telemetry, no write)
#   5  another council for the same task holds the lock (E2)
#   6  PEER_UNAVAILABLE, not runnable: jq/perl/git missing, agy missing, council.peer
#      absent/empty/invalid, config missing (E1)
#   7  PEER_UNAVAILABLE, timeout (agy exit 3, print_timeout, or watchdog kill) (E1)
#   8  PEER_UNAVAILABLE, bad peer response (E1)
#   9  PEER_UNAVAILABLE, guard tripped: workspace or guard dir changed, verdict void (E1)
# Caller rule: exit 6 or higher means continue without a council. agy's own exit 3 is
# always mapped to 7 and never passed through.
#
# Test hook, never set by callers:
#   COUNCIL_WATCHDOG_GRACE_S   seconds added to --timeout for the hard kill (1-120, default 30)
# Other env: COUNCIL_CONFIG, COUNCIL_STATE_DIR, TMPDIR, TELEMETRY_DIR.

set -uo pipefail

[ -n "${TITAN_COUNCIL_DEPTH+x}" ] && { echo "COUNCIL_REFUSED reason=recursion"; exit 4; }

BRIEF_FIELDS="goal error_or_diff prior_attempts hypothesis option_a option_b"
REPLY_FIELDS="proposal rationale"
MAX_BRIEF_CHARS=3200
R1_VERDICTS="AGREE COUNTER"
R2_VERDICTS="ACCEPT REJECT"
GUARD_ON=1

ANSWER_SENTENCE="Answer only in text: do not use any tool, do not run any command and do not write any file."
RO_SENTENCE="Stay read-only: do not create, edit or delete any file, and do not run any command that writes."
NOCLI_SENTENCE="You may not call another CLI, agent or model, and you may not run any script."
R1_SCHEMA='{"type":"object","properties":{"verdict":{"type":"string","enum":["AGREE","COUNTER"]},"proposal":{"type":"string","minLength":1},"evidence":{"type":"string","minLength":1}},"required":["verdict","proposal","evidence"],"additionalProperties":false}'
R2_SCHEMA='{"type":"object","properties":{"verdict":{"type":"string","enum":["ACCEPT","REJECT"]},"reason":{"type":"string","minLength":1}},"required":["verdict","reason"],"additionalProperties":false}'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VAULT_DIR="$(dirname "$SCRIPT_DIR")"

usage() {
  cat <<'EOF'
Usage:
  council_call.sh --task <name> --round 1 --brief-file <path> --guard-dir <git work tree>
                  [--timeout <seconds>] [--source-persona <name>]
  council_call.sh --task <name> --round 2 --conversation <id> --reply-file <path>
                  --guard-dir <git work tree> [--timeout <seconds>] [--source-persona <name>]
  council_call.sh -h|--help

Round 1 brief: JSON with goal, error_or_diff, prior_attempts, hypothesis, option_a, option_b.
Round 2 reply: JSON with proposal, rationale. Max 3200 characters in total, never truncated.
Peer model id: council.peer in Orchestrator_Config.yaml (COUNCIL_CONFIG overrides the path).

Exit codes:
  0  valid verdict (round 1 AGREE|COUNTER, round 2 ACCEPT|REJECT)
  2  usage or argument error
  3  brief/reply refused (missing field, invalid JSON, over 3200 characters)
  4  recursion refused (TITAN_COUNCIL_DEPTH is set)
  5  another council for the same task is running
  6  PEER_UNAVAILABLE: not runnable (tool, agy or peer config missing)
  7  PEER_UNAVAILABLE: timeout
  8  PEER_UNAVAILABLE: bad peer response
  9  PEER_UNAVAILABLE: guard tripped, verdict void
Exit 6 or higher: continue without a council.
EOF
}

die2() { echo "council_call: $1" >&2; exit 2; }

# ---- state used by cleanup/finish ------------------------------------------------------
TASK="" ROUND="" BRIEF_FILE="" REPLY_FILE="" CONV="" GUARD_DIR="" TIMEOUT=300
SOURCE_PERSONA="unknown"
HAVE_LOCK=0 WS_OWNED=0 CAP_DIR="" AGY_TMP="" LOCK_DIR="" REAP_DIR="" REAP_HELD=0 WS="" CALL_MS=0

cleanup() {
  [ -n "$CAP_DIR" ] && rm -rf "$CAP_DIR"
  CAP_DIR=""
  [ -n "$AGY_TMP" ] && rm -rf "$AGY_TMP"
  AGY_TMP=""
  [ "$WS_OWNED" -eq 1 ] && rm -rf "$WS"
  WS_OWNED=0
  [ "$HAVE_LOCK" -eq 1 ] && rm -rf "$LOCK_DIR"
  HAVE_LOCK=0
  [ "$REAP_HELD" -eq 1 ] && rmdir "$REAP_DIR" 2>/dev/null
  REAP_HELD=0
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# finish <code> <token> <status> <ms> <eclass>: one exit path after argument parsing.
finish() {
  local code="$1" token="$2" status="$3" ms="$4" eclass="$5"
  cleanup
  "$SCRIPT_DIR/emit_telemetry.sh" "council_call_r${ROUND}_${token}" "$status" "$ms" "$eclass" \
    "$SOURCE_PERSONA" "$TASK" 2>/dev/null || true
  exit "$code"
}

refuse() { # <code> <reason> <token> <eclass>
  echo "COUNCIL_REFUSED reason=$2"
  finish "$1" "$3" error 0 "$4"
}

unavail() { # <code> <reason> <token>
  echo "PEER_UNAVAILABLE reason=$2"
  finish "$1" "$3" error "$CALL_MS" E1
}

# ---- 2. syntax parse --------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --task|--round|--brief-file|--reply-file|--conversation|--guard-dir|--timeout|--source-persona)
      [ $# -ge 2 ] || die2 "flag $1 needs a value"
      case "$1" in
        --task) TASK="$2" ;;
        --round) ROUND="$2" ;;
        --brief-file) BRIEF_FILE="$2" ;;
        --reply-file) REPLY_FILE="$2" ;;
        --conversation) CONV="$2" ;;
        --guard-dir) GUARD_DIR="$2" ;;
        --timeout) TIMEOUT="$2" ;;
        --source-persona) SOURCE_PERSONA="$2" ;;
      esac
      shift 2 ;;
    *) die2 "unknown argument: $1" ;;
  esac
done

[ -n "$TASK" ] || die2 "--task is required"
case "$ROUND" in 1|2) ;; *) die2 "--round must be 1 or 2" ;; esac
[ -n "$GUARD_DIR" ] || die2 "--guard-dir is required"
case "$TIMEOUT" in ''|*[!0-9]*) die2 "--timeout must be an integer 1-1800" ;; esac
[ "$TIMEOUT" -ge 1 ] && [ "$TIMEOUT" -le 1800 ] || die2 "--timeout must be an integer 1-1800"
GRACE="${COUNCIL_WATCHDOG_GRACE_S:-30}"
case "$GRACE" in ''|*[!0-9]*) die2 "COUNCIL_WATCHDOG_GRACE_S must be an integer 1-120" ;; esac
[ "$GRACE" -ge 1 ] && [ "$GRACE" -le 120 ] || die2 "COUNCIL_WATCHDOG_GRACE_S must be an integer 1-120"
[ -n "$SOURCE_PERSONA" ] || die2 "--source-persona must not be empty"
if [ -n "$CONV" ]; then
  case "$CONV" in *[!A-Za-z0-9._:-]*) die2 "--conversation has invalid characters" ;; esac
fi
if [ "$ROUND" = 1 ]; then
  [ -z "$CONV" ] && [ -z "$REPLY_FILE" ] || die2 "round 1 forbids --conversation and --reply-file"
  [ -n "$BRIEF_FILE" ] || die2 "round 1 needs --brief-file"
  PAYLOAD_FILE="$BRIEF_FILE"; PAYLOAD_FIELDS="$BRIEF_FIELDS"
else
  [ -z "$BRIEF_FILE" ] || die2 "round 2 forbids --brief-file (the brief is never resent)"
  [ -n "$CONV" ] && [ -n "$REPLY_FILE" ] || die2 "round 2 needs --conversation and --reply-file"
  PAYLOAD_FILE="$REPLY_FILE"; PAYLOAD_FIELDS="$REPLY_FIELDS"
fi

# Task-name normalisation: strip one [[ ]] wrapper, then replace unsafe characters.
SAFE_TASK="$TASK"
case "$SAFE_TASK" in '[['*']]') SAFE_TASK="${SAFE_TASK#\[\[}"; SAFE_TASK="${SAFE_TASK%\]\]}" ;; esac
SAFE_TASK="${SAFE_TASK//[^A-Za-z0-9._-]/_}"
[ -n "$SAFE_TASK" ] || die2 "--task is empty after normalisation"

TMPBASE="${TMPDIR:-/tmp}"; TMPBASE="${TMPBASE%/}"
STATE_DIR="${COUNCIL_STATE_DIR:-$VAULT_DIR/04_Logs/Orchestrator}"
CONFIG="${COUNCIL_CONFIG:-$VAULT_DIR/Orchestrator_Config.yaml}"
LOCK_DIR="$STATE_DIR/.council_lock.$SAFE_TASK"
REAP_DIR="$STATE_DIR/.council_reap.$SAFE_TASK"
WS_PATH="$TMPBASE/titan_council_ws.$SAFE_TASK"

# ---- 3. prerequisites -------------------------------------------------------------------
for tool in jq perl git; do
  command -v "$tool" >/dev/null 2>&1 || unavail 6 prereq_missing unavailable
done

# ---- 4. guard dir -----------------------------------------------------------------------
[ -d "$GUARD_DIR" ] || die2 "--guard-dir is not a directory"
GUARD_TOP="$(git -C "$GUARD_DIR" rev-parse --show-toplevel 2>/dev/null)" \
  || die2 "--guard-dir is not inside a git work tree"
[ -n "$GUARD_TOP" ] || die2 "--guard-dir is not inside a git work tree"

# ---- 5. validate payload ----------------------------------------------------------------
# Prints "ok:<char sum>" or a refusal reason.
check_payload() { # <file> <fields>
  [ -r "$1" ] || { echo unreadable; return; }
  local out
  out="$(jq -rs --arg keys "$2" '
    ($keys | split(" ")) as $k
    | if length != 1 or (.[0] | type) != "object" then "invalid_json"
      else .[0] as $o
        | ([$k[] | select(. as $f | $o | has($f) | not)] | first) as $miss
        | ([$o | keys_unsorted[] | select(. as $x | $k | index($x) | not)] | first) as $unk
        | ([$k[] | select(. as $f | ($o[$f] | type) != "string")] | first) as $ns
        | ([$k[] | select(. as $f | ($o[$f] | type) == "string" and ($o[$f] | test("^\\s*$")))] | first) as $empty
        | if $miss != null then "missing_field:" + $miss
          elif $unk != null then "unknown_field:" + $unk
          elif $ns != null then "not_string:" + $ns
          elif $empty != null then "empty_field:" + $empty
          else "ok:" + ([$k[] | $o[.] | length] | add | tostring) end
      end' "$1" 2>/dev/null)" || out=""
  [ -n "$out" ] || out="invalid_json"
  echo "$out"
}

RES="$(check_payload "$PAYLOAD_FILE" "$PAYLOAD_FIELDS")"
case "$RES" in
  ok:*) [ "${RES#ok:}" -le "$MAX_BRIEF_CHARS" ] || refuse 3 "too_long:${RES#ok:}" refused E3 ;;
  *) refuse 3 "$RES" refused E3 ;;
esac

# ---- 6. peer config and agy -------------------------------------------------------------
read_peer() { # prints the raw council.peer value, empty when absent
  [ -f "$CONFIG" ] || return 0
  awk '
    /^council:/ { inb = 1; next }
    inb && /^[^[:space:]#]/ { inb = 0 }
    inb && /^[[:space:]]+peer:/ { sub(/^[[:space:]]+peer:[[:space:]]*/, ""); print; exit }
  ' "$CONFIG"
}

PEER="$(read_peer)"
case "$PEER" in
  \"*) PEER="${PEER#\"}"; PEER="${PEER%%\"*}" ;;
  \'*) PEER="${PEER#\'}"; PEER="${PEER%%\'*}" ;;
  *) PEER="${PEER%%#*}"; PEER="${PEER%"${PEER##*[![:space:]]}"}" ;;
esac
[ -n "$PEER" ] || unavail 6 peer_not_configured unavailable
case "$PEER" in
  -*|*[[:cntrl:]]*) unavail 6 peer_invalid unavailable ;;
esac
AGY_BIN="$(command -v agy 2>/dev/null)" || AGY_BIN=""
[ -n "$AGY_BIN" ] || unavail 6 agy_missing unavailable

# ---- 7. lock ----------------------------------------------------------------------------
mkdir -p "$STATE_DIR" 2>/dev/null
if mkdir "$LOCK_DIR" 2>/dev/null; then
  HAVE_LOCK=1
else
  HOLDER="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
  case "$HOLDER" in
    ''|*[!0-9]*) ;;
    *)
      # The reap runs under a mkdir mutex and re-reads the pid inside it, so a caller holding a stale view
      # never deletes a lock a faster caller has just taken. The winner writes its pid before the mutex opens.
      if ! kill -0 "$HOLDER" 2>/dev/null && mkdir "$REAP_DIR" 2>/dev/null; then
        REAP_HELD=1
        if [ "$(cat "$LOCK_DIR/pid" 2>/dev/null)" = "$HOLDER" ]; then
          rm -rf "$LOCK_DIR"
          mkdir "$LOCK_DIR" 2>/dev/null && { HAVE_LOCK=1; echo "$$" > "$LOCK_DIR/pid"; }
        fi
        rmdir "$REAP_DIR" 2>/dev/null
        REAP_HELD=0
      fi ;;
  esac
  [ "$HAVE_LOCK" -eq 1 ] || refuse 5 busy busy E2
fi
echo "$$" > "$LOCK_DIR/pid"

# ---- 8. workspace, private agy TMPDIR and capture (lock holder only) --------------------
mkdir -p "$TMPBASE" 2>/dev/null
WS="$WS_PATH"
rm -rf "$WS"
mkdir -m 700 "$WS" 2>/dev/null || unavail 8 agy_error unavailable
WS_OWNED=1
if git -C "$WS" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  unavail 8 workspace_in_repo unavailable
fi
AGY_TMP="$(mktemp -d "$TMPBASE/titan_council_agytmp.XXXXXX" 2>/dev/null)" || { AGY_TMP=""; unavail 8 agy_error unavailable; }
CAP_DIR="$(mktemp -d "$TMPBASE/titan_council_cap.XXXXXX" 2>/dev/null)" || { CAP_DIR=""; unavail 8 agy_error unavailable; }

# ---- 9. snapshots -----------------------------------------------------------------------
snapshot_guard() { # <dir> <outfile>
  local d="$1" head
  head="$(GIT_OPTIONAL_LOCKS=0 git -C "$d" rev-parse --verify -q HEAD 2>/dev/null)" || head="unborn"
  {
    echo "HEAD $head"
    GIT_OPTIONAL_LOCKS=0 git -C "$d" status --porcelain=v1 --untracked-files=all 2>/dev/null
    if [ "$head" = "unborn" ]; then
      echo "cached $(GIT_OPTIONAL_LOCKS=0 git -C "$d" diff --cached --binary --no-ext-diff 2>/dev/null | shasum -a 256)"
      echo "work $(GIT_OPTIONAL_LOCKS=0 git -C "$d" diff --binary --no-ext-diff 2>/dev/null | shasum -a 256)"
    else
      echo "diff $(GIT_OPTIONAL_LOCKS=0 git -C "$d" diff HEAD --binary --no-ext-diff 2>/dev/null | shasum -a 256)"
    fi
    (cd "$d" && GIT_OPTIONAL_LOCKS=0 git ls-files --others --exclude-standard -z 2>/dev/null \
      | xargs -0 stat -f '%z %m %N' 2>/dev/null)
  } > "$2"
}

snapshot_ws() { # <dir> <outfile>
  find "$1" -mindepth 1 -exec stat -f '%z %m %N' {} + 2>/dev/null | LC_ALL=C sort > "$2"
}

if [ "$GUARD_ON" -eq 1 ]; then
  snapshot_guard "$GUARD_TOP" "$CAP_DIR/guard.before"
  snapshot_ws "$WS" "$CAP_DIR/ws.before"
fi

# ---- 10. build prompt, run agy ----------------------------------------------------------
field() { # <file> <key>: value verbatim, trailing newlines kept
  local v
  v="$(jq -j --arg k "$2" '.[$k]' "$1"; printf x)"
  printf '%s' "${v%x}"
}

render_prompt() {
  if [ "$ROUND" = 1 ]; then
    printf '%s\n' "You are an independent peer reviewer from a different engine, giving one opinion on a blocked engineering task. Answer only from the brief below." \
      "$ANSWER_SENTENCE" "$RO_SENTENCE" "$NOCLI_SENTENCE" ""
    printf 'GOAL: %s\n\n' "$(field "$BRIEF_FILE" goal)"
    printf 'ERROR OR DIFF: %s\n\n' "$(field "$BRIEF_FILE" error_or_diff)"
    printf 'PRIOR ATTEMPTS: %s\n\n' "$(field "$BRIEF_FILE" prior_attempts)"
    printf 'HYPOTHESIS: %s\n\n' "$(field "$BRIEF_FILE" hypothesis)"
    printf 'OPTION A: %s\n\n' "$(field "$BRIEF_FILE" option_a)"
    printf 'OPTION B: %s\n\n' "$(field "$BRIEF_FILE" option_b)"
    printf '%s\n' "Return AGREE if one of the two options is right as written and name it in proposal, or COUNTER with a different concrete proposal. Put the facts from the brief that support it in evidence."
  else
    printf '%s\n' "The other engineer read your answer. Its final proposal and rationale follow. Return ACCEPT or REJECT with a reason." \
      "$ANSWER_SENTENCE" "$RO_SENTENCE" "$NOCLI_SENTENCE" ""
    printf 'PROPOSAL: %s\n\n' "$(field "$REPLY_FILE" proposal)"
    printf 'RATIONALE: %s\n' "$(field "$REPLY_FILE" rationale)"
  fi
}

PROMPT="$(render_prompt; printf x)"
PROMPT="${PROMPT%x}"

if [ "$ROUND" = 1 ]; then SCHEMA="$R1_SCHEMA"; else SCHEMA="$R2_SCHEMA"; fi
AGY_ARGS=(-p "$PROMPT" --sandbox --disable-slash-commands --print-timeout "${TIMEOUT}s" --output-format json --json-schema "$SCHEMA")
[ "$PEER" = "default" ] || AGY_ARGS=("${AGY_ARGS[@]}" --model "$PEER")
[ "$ROUND" = 2 ] && AGY_ARGS=("${AGY_ARGS[@]}" --conversation "$CONV")

export TITAN_COUNCIL_DEPTH=1
OUT_FILE="$CAP_DIR/agy.out"
ERR_FILE="$CAP_DIR/agy.err"
CALL_START=$(($(date +%s) * 1000))
(cd "$WS" && TMPDIR="$AGY_TMP" exec perl -e 'alarm shift; exec @ARGV' "$((TIMEOUT + GRACE))" "$AGY_BIN" "${AGY_ARGS[@]}" \
  </dev/null >"$OUT_FILE" 2>"$ERR_FILE")
AGY_RC=$?
CALL_MS=$(($(date +%s) * 1000 - CALL_START))

# The only place that knows where agy puts the verdict and the conversation id.
peer_field() { # <verdict|conversation>
  case "$1" in
    verdict) jq -c '.structured_output // empty | if type == "string" then (fromjson? // .) else . end' "$OUT_FILE" 2>/dev/null ;;
    conversation) jq -r '.conversation_id // empty' "$OUT_FILE" 2>/dev/null ;;
  esac
}

OUT_OK=0
jq -e 'type == "object"' "$OUT_FILE" >/dev/null 2>&1 && OUT_OK=1

# ---- 11. after-snapshot (before result mapping: a changed tree voids any verdict) ----------
if [ "$GUARD_ON" -eq 1 ]; then
  snapshot_guard "$GUARD_TOP" "$CAP_DIR/guard.after"
  snapshot_ws "$WS" "$CAP_DIR/ws.after"
  GUARD_CHANGED=0
  cmp -s "$CAP_DIR/guard.before" "$CAP_DIR/guard.after" || GUARD_CHANGED=1
  cmp -s "$CAP_DIR/ws.before" "$CAP_DIR/ws.after" || GUARD_CHANGED=1
  if [ "$GUARD_CHANGED" -eq 1 ]; then
    {
      diff "$CAP_DIR/guard.before" "$CAP_DIR/guard.after"
      diff "$CAP_DIR/ws.before" "$CAP_DIR/ws.after"
    } 2>/dev/null | grep '^[<>]' | head -5 | sed 's/^/COUNCIL_CHANGED /' >&2
    unavail 9 guard_tripped void
  fi
fi

# ---- 12. map the result -----------------------------------------------------------------
fail_peer() { # <code> <reason>: diagnostics on stderr, then PEER_UNAVAILABLE
  if [ "$OUT_OK" -eq 1 ] && [ "$1" -eq 8 ]; then
    echo "COUNCIL_KEYS=$(jq -r 'keys_unsorted | join(",")' "$OUT_FILE" 2>/dev/null)" >&2
  fi
  if [ "$1" -eq 7 ] || [ "$1" -eq 8 ]; then
    tail -n 5 "$ERR_FILE" 2>/dev/null | sed 's/^/AGY_STDERR_TAIL: /' >&2
  fi
  unavail "$1" "$2" unavailable
}

[ "$AGY_RC" -eq 142 ] && fail_peer 7 watchdog
[ "$AGY_RC" -eq 3 ] && fail_peer 7 timeout
if [ "$OUT_OK" -eq 1 ] && [ "$(jq -r '.finished_reason // empty' "$OUT_FILE" 2>/dev/null)" = "print_timeout" ]; then
  fail_peer 7 timeout
fi
[ "$AGY_RC" -eq 0 ] || fail_peer 8 agy_error
[ "$OUT_OK" -eq 1 ] || fail_peer 8 bad_output
[ "$(jq -r 'if has("status") and .status != "SUCCESS" then "bad" elif .is_error == true then "bad" else "ok" end' "$OUT_FILE" 2>/dev/null)" = "ok" ] \
  || fail_peer 8 agy_error

VERDICT_JSON="$(peer_field verdict)"
[ -n "$VERDICT_JSON" ] || fail_peer 8 no_structured_output

if [ "$ROUND" = 1 ]; then
  ALLOWED="$R1_VERDICTS"; NEEDED='["proposal","evidence"]'
else
  ALLOWED="$R2_VERDICTS"; NEEDED='["reason"]'
fi
VERDICT="$(printf '%s' "$VERDICT_JSON" | jq -r --argjson need "$NEEDED" '
  if type == "object" and ([$need[] as $f | (.[$f] | type == "string" and test("\\S"))] | all)
  then (.verdict // "" | if type == "string" then . else "" end) else "" end' 2>/dev/null)"
case " $ALLOWED " in *" $VERDICT "*) ;; *) fail_peer 8 invalid_verdict ;; esac

CONV_OUT="$(peer_field conversation)"
if [ "$ROUND" = 1 ]; then
  [ "$VERDICT" != "COUNTER" ] || [ -n "$CONV_OUT" ] || fail_peer 8 no_conversation_id
else
  [ "$CONV_OUT" = "$CONV" ] || fail_peer 8 conversation_lost
  grep -qF 'not found, ignoring --conversation' "$ERR_FILE" 2>/dev/null && fail_peer 8 conversation_lost
fi

# ---- 13. print --------------------------------------------------------------------------
echo "COUNCIL_VERDICT=$VERDICT"
if [ "$ROUND" = 1 ] && [ -n "$CONV_OUT" ]; then echo "COUNCIL_CONVERSATION=$CONV_OUT"; fi
echo "COUNCIL_JSON=$VERDICT_JSON"
TOKEN="$(printf '%s' "$VERDICT" | tr 'A-Z' 'a-z')"
finish 0 "$TOKEN" success "$CALL_MS" null
