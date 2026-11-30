#!/usr/bin/env bash
# DoD 2: config template and smoke test; live config untouched.
# Git flow E (2026-11-30): the auto_integrate_projects opt-in is retired, so the template
# declares no such key, the smoke test no longer asserts it, and the kernel text gateway
# (tests/test_git_flow_kernel_text.sh) catches a re-added key.
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
T="$VAULT/00_Templates/Orchestrator_Config_Template.yaml"
eq "no opt-in key line" "$(grep -c 'auto_integrate_projects' "$T")" 0
eq "no INTEGRATE comment block" "$(grep -c '^# INTEGRATE' "$T")" 0
eq "stagepass not listed" "$(grep '^auto_integrate_projects:' "$T" | grep -c stagepass)" 0
eq "key is last line" "$(tail -1 "$T")" 'degraded_spec_gate: false'
# template still valid YAML if a parser is present
if python3 -c 'import yaml' 2>/dev/null; then
  eq "yaml has no opt-in key" "$(python3 -I -c 'import yaml,sys;print("auto_integrate_projects" in yaml.safe_load(open(sys.argv[1])))' "$T")" 'False'
fi
# smoke script no longer asserts the key, and passes against the template
SM="$(cat "$VAULT/tests/smoke_orchestrator_tick.sh")"
hasnt "smoke asserts no opt-in key" "$SM" 'auto_integrate_projects'
mkdir -p "$TMP/v/tests" "$TMP/v/00_Templates" "$TMP/v/.scripts"
cp "$VAULT/tests/smoke_orchestrator_tick.sh" "$TMP/v/tests/"; cp "$VAULT/.scripts/"* "$TMP/v/.scripts/" 2>/dev/null
cp "$T" "$TMP/v/00_Templates/Orchestrator_Config_Template.yaml"
if bash "$TMP/v/tests/smoke_orchestrator_tick.sh" >"$TMP/o" 2>&1; then pass "smoke passes on the template"; else fail "smoke passes on the template"; fi
# a re-added key is caught: the kernel text gateway fails on a tampered template copy
G="$TMP/g"; mkdir -p "$G/tests" "$G/03_Brain" "$G/00_Templates" "$G/01_Projects"
cp "$VAULT/tests/test_git_flow_kernel_text.sh" "$VAULT/tests/smoke_orchestrator_tick.sh" "$G/tests/"
cp "$VAULT/03_Brain/System_Agents.md" "$VAULT/03_Brain/Tool_Registry.md" "$G/03_Brain/"
cp "$VAULT/Welcome.md" "$G/"; cp "$VAULT/00_Templates/Needs_Attention_Template.md" "$G/00_Templates/"
cp "$VAULT/01_Projects/"*.md "$G/01_Projects/" 2>/dev/null
{ cat "$T"; printf '\nauto_integrate_projects: []\n'; } > "$G/00_Templates/Orchestrator_Config_Template.yaml"
bash "$G/tests/test_git_flow_kernel_text.sh" >"$TMP/g.out" 2>&1
eq "re-added key is caught by the kernel text gateway" "$(grep -c '^FAIL: config template has no auto_integrate_projects$' "$TMP/g.out")" 1
eq "it is the only failure on the copy" "$(grep -c '^FAIL:' "$TMP/g.out")" 1
# live config not modified by builder: not tracked, no key added
if [ -f "$VAULT/Orchestrator_Config.yaml" ]; then
  eq "live config has no auto_integrate_projects" "$(grep -c '^auto_integrate_projects' "$VAULT/Orchestrator_Config.yaml")" 0
  eq "live config not in git diff" "$(cd "$VAULT" && git status --porcelain -- Orchestrator_Config.yaml | wc -l | tr -d ' ')" 0
fi
finish
