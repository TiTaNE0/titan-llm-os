#!/usr/bin/env bash
# DoD 5: 00_Templates/Decision_Log_Template.md exists; no file under 03_Brain is touched; the live
# 04_Logs/Decisions is never created by the build or by these tests. Read-only git queries only.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
[ -f "$TEMPLATE" ] && ok "template exists" || bad "template missing"
T="$(cat "$TEMPLATE")"
eq "title is the first line" "$(head -n1 "$TEMPLATE")" "# Decision Log"
eq "no YAML frontmatter" "$(head -n1 "$TEMPLATE" | grep -c '^---$')" 0
eq "single ## Entries heading" "$(grep -c '^## Entries$' "$TEMPLATE")" 1
eq "## Entries is the last non-blank line" "$(grep -v '^[[:space:]]*$' "$TEMPLATE" | tail -n1)" "## Entries"
eq "template contains no entry-shaped line" "$(ents "$TEMPLATE")" 0
has "documents the entry schema" "$T" "## Entry schema"
for f in timestamp project task kind tier topic decision basis scope; do has "schema bullet for $f" "$T" "**$f**"; done
has "kind enum documented" "$T" "decision | runbook | deferred | arbiter"
has "tier enum documented" "$T" "pm | council | arbiter | breaker"
has "scope enum documented" "$T" "task | project | global"
has "schema line shows field order" "$T" "| project: <project> | task: [[<task>]] | kind: <kind> | tier: <tier> | topic: <topic> | decision: <decision> | basis: <basis> | scope: <scope>"
if git -C "$VAULT" rev-parse --git-dir >/dev/null 2>&1; then
  eq "git diff HEAD for 03_Brain is empty" "$(git -C "$VAULT" diff HEAD --stat -- 03_Brain)" ""
  eq "no untracked or staged change under 03_Brain" "$(git -C "$VAULT" status --porcelain -- 03_Brain)" ""
else bad "not a git repo; cannot check 03_Brain"; fi
eq "03_Brain registry does not yet mention the atoms (registration belongs to the graduate task)" \
  "$(grep -rlE 'log_decision|decision_lookup' "$VAULT/03_Brain" 2>/dev/null | wc -l | tr -d ' ')" 0
eq "live 04_Logs/Decisions state unchanged by this run" "$([ -e "$LIVE_DECISIONS" ] && echo yes || echo no)" "$([ "$LIVE_EXISTED_AT_START" = 1 ] && echo yes || echo no)"
[ ! -e "$LIVE_DECISIONS" ] && ok "live 04_Logs/Decisions does not exist" || bad "live 04_Logs/Decisions exists"
finish
