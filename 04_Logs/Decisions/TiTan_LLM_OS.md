# Decision Log

> Decision memory per Orchestrator PRD v2.1 § 15. One append-only file per project under
> `04_Logs/Decisions/`; global-scope entries live in `_global.md`. Do not hand-edit or
> reorder lines. Append via `.vault_link/.scripts/log_decision.sh`; read via
> `.vault_link/.scripts/decision_lookup.sh` before escalating.

## Entry schema

Each entry is one line under `## Entries`, written by `log_decision.sh`:

```
- <ISO8601Z> | project: <project> | task: [[<task>]] | kind: <kind> | tier: <tier> | topic: <topic> | decision: <decision> | basis: <basis> | scope: <scope>
```

- **timestamp** — ISO-8601 UTC, stamped by the atom, never caller-supplied.
- **project** — project the decision belongs to (safe file stem; names the file).
- **task** — wiki-link to the task the decision was made for.
- **kind** — `decision | runbook | deferred | arbiter`
- **tier** — `pm | council | arbiter | breaker`
- **topic** — the blocker signature; this is what lookup matches on.
- **decision** — the verdict, one line.
- **basis** — what the verdict rests on: a PRD section, passport rule or DoD item.
- **scope** — `task | project | global`; `global` entries go to `_global.md`.

## Entries
- 2026-12-01T17:28:42Z | project: TiTan_LLM_OS | task: [[Repin_Vault_Tests_After_Ladder_Wiring]] | kind: decision | tier: pm | topic: ladder:validator_fix:Repin_Vault_Tests_After_Ladder_Wiring | decision: PROCEED(pin dod2 to fixed pre-repin commit 08bbf31 not HEAD; make dod5 scope checks apply only while this task diff is uncommitted) | basis: controlling session took the validator recommendation as is: unambiguous in-scope durability defect, no PM Decider spawned | scope: task
- 2026-12-01T17:39:46Z | project: TiTan_LLM_OS | task: [[Repin_Vault_Tests_After_Ladder_Wiring]] | kind: decision | tier: pm | topic: ladder:validator_fix2:Repin_Vault_Tests_After_Ladder_Wiring | decision: PROCEED(dod5 resolves task file from 02_Tasks or 99_Archive and passes with a label when absent; dod2 site-only fallback allowed only after the task is committed) | basis: validator pass 2 recommendation taken as is; both are durability defects on the normal close path, no PM Decider spawned | scope: task
