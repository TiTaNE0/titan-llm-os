#!/usr/bin/env bash
# DoD 4: tests/test_decision_log.sh covers line format, each refusal, limit and order, no-match exit code,
# regex-as-plain-text, on mktemp only. Run in a sandbox copy of the repo layout (so it never touches the live
# tree) against the real scripts (must be green) and against mutated scripts (must be red).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
GW="$VAULT/tests/test_decision_log.sh"
[ -f "$GW" ] && ok "gateway exists" || { bad "gateway missing"; finish; }
[ -x "$GW" ] && ok "gateway is executable" || bad "gateway is not executable"
bash -n "$GW" && ok "gateway parses (bash -n)" || bad "gateway syntax"
for s in log_decision decision_lookup; do bash -n "$VAULT/.scripts/$s.sh" && ok "$s.sh parses (bash -n)" || bad "$s.sh syntax"; done
for s in log_decision decision_lookup; do [ -x "$VAULT/.scripts/$s.sh" ] && ok "$s.sh executable" || bad "$s.sh not executable"; done

mksand() {
  mkdir -p "$1/tests" "$1/.scripts" "$1/00_Templates"
  cp "$GW" "$1/tests/"; cp "$VAULT"/.scripts/{log_decision,decision_lookup,persona_check,emit_telemetry}.sh "$1/.scripts/"
  cp "$TEMPLATE" "$1/00_Templates/"
}
run() { (cd "$1" && /bin/bash tests/test_decision_log.sh 2>&1); }
mksand "$TMP/sb0"; OUT="$(run "$TMP/sb0")"; RC=$?
eq "gateway green on the real scripts" "$RC" 0; has "gateway prints ALL GREEN" "$OUT" "ALL GREEN"
[ ! -e "$TMP/sb0/04_Logs/Decisions" ] && ok "gateway created no Decisions dir in its repo root" || bad "gateway wrote into its repo root"

mutate() { # <name> <script> <sed-expr>: the gateway must go red
  mksand "$TMP/$1"
  sed -E -e "$3" "$TMP/$1/.scripts/$2" > "$TMP/$1.mut" && cat "$TMP/$1.mut" > "$TMP/$1/.scripts/$2"
  if cmp -s "$TMP/$1/.scripts/$2" "$VAULT/.scripts/$2"; then bad "RED $1: mutation did not apply"; return; fi
  local o rc; o="$(run "$TMP/$1")"; rc=$?
  if [ "$rc" -ne 0 ]; then ok "RED $1: gateway fails (exit $rc)"; else bad "RED $1: gateway still green"; fi
}
mutate m_limit decision_lookup.sh 's/head -n 5/head -n 6/'
mutate m_order decision_lookup.sh 's/-k1,1r -k2,2nr/-k1,1 -k2,2n/'
mutate m_regex decision_lookup.sh 's/index\(tolower\(\$0\), q\) > 0/$0 ~ q/'
mutate m_nomatch decision_lookup.sh 's/if \[\[ -z "\$OUT" \]\]; then exit 1; fi/if [[ -z "$OUT" ]]; then exit 0; fi/'
mutate m_missing log_decision.sh 's/if \[\[ -z "\$\{pair#\*:\}" \]\]; then/if false; then/'
mutate m_enum log_decision.sh 's/if ! in_set "\$KIND" \$ALLOWED_KINDS; then/if false; then/'
mutate m_newline log_decision.sh 's/if \[\[ "\$val" == .*; then/if false; then/'
mutate m_global log_decision.sh 's/FILE="\$DIR\/_global.md"/FILE="$DIR\/$PROJECT.md"/'
mutate m_persona log_decision.sh 's/if \[\[ "\$SOURCE_PERSONA" != "Executioner" \]\]; then/if false; then/'
mutate m_format log_decision.sh 's/\| scope: \$SCOPE"/| scope=$SCOPE"/'
mutate m_template log_decision.sh 's/cat "\$TEMPLATE" > "\$TMPF"/printf "x\\n" > "$TMPF"/'
finish
