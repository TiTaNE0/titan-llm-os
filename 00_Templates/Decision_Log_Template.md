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
