# Tool Registry

> **Principle:** Macros are orchestration, tools are atoms. Tools live here with explicit input/output/error contracts. Macros invoke tools, never inline shell logic.

This is the canonical list of atomic operations available to any macro. Adding a tool requires Architect approval.

---

## Tool Manifest

### `create_task`
- **Inputs:** `title: str`, `project: str`, `priority: enum[low,medium,high]`, `source_persona: str`, `objective: str` *(optional — populates `§ Declarative Objective`; placeholder kept if omitted; added 2026-06-17 via [[Task_Contract_Population_And_Guard]])*, `epic: str` *(required: an open epic task title of the project, `[[title]]`, or `none`; written as the `epic:` frontmatter line)*
- **Outputs:** Path to created file in `02_Tasks/<project>/`
- **Pre-conditions:** Project passport exists at `01_Projects/<project>.md`; no existing task with same title in `02_Tasks/` OR `99_Archive/Tasks/` (wiki-links resolve by basename — uniqueness is global)
- **Errors:** E1 if project passport missing, or the template has no `epic: {{epic}}` line; E3 if title collides (live or archived) or args invalid, or `--epic` is missing, empty, contains `/`, or is not `none` or an open `type: epic` task in `02_Tasks/<project>/`; E4 if persona ≠ Executioner
- **Idempotent:** ❌ (write-once)
- **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`)
- **Script:** `.vault_link/.scripts/create_task.sh`
- *(Implemented 2026-06-14 by [[Orchestrator_A1_Create_Task_Atom]] — the Phase 0 contract was registered but never built. Priority enum corrected `med` → `medium` to match `Task_Template`, the `/new_task` macro, and all existing tasks; ratified via /graduate 2026-06-15 Phase B.)* *(Mandatory `epic` argument built by [[Git flow A - mandatory epic field on every task]]; amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `update_kanban`
- **Inputs:** `--board <path>` `--task-link <[[Name]]>` `--from <column>` `--to <column>` `--source-persona <name>`
- **Outputs:** Updated board file (`*_Board.md`); the line containing `--task-link` is removed from the `--from` section and inserted at the top of the `--to` section. Atomic via mktemp + mv. On **stderr** (only if non-zero): single-line E-class message. A missing `--to` column is created (before the first `***` / `%% kanban:settings` line, else at EOF), so a move to `Deferred` works on any board. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Insertion mode (`--from none`):** for a task with no source section yet (new-task creation, e.g. `/new_task`), pass `--from none`. The atom synthesizes the line `- [ ] <task-link>` and inserts it at the top of `--to`, removing nothing. Idempotent (no-op if already in `--to`).
- **Pre-conditions:**
    - `--board` file exists
    - Task link literally appears in the `--from` section — **except `--from none`** (insertion mode), where no source section is required
    - **`source_persona` arg equals live session persona** (persona-origin guard, Composition Rule 5)
    - **Live session persona is allowed by this atom's Persona Gate** (see below)
- **Errors:**
    - E1 if `--board` file missing
    - E3 if task not found in `--from` section (precondition fail OR YAML/Kanban drift)
    - **E4 if `source_persona` arg != live persona, OR live persona not allowed by Persona Gate**
- **Idempotent:** ✅ (re-running with same args is no-op if task is already in `--to` and not in `--from`)
- **Persona Gate:** **Executioner** — enforced via `persona_check.sh`. *Phase 2 scope: only `/execute_task` calls this atom (Executioner-only invocations). Synthesizer access for Delegated-column transitions is deferred to Phase 3 alongside `/delegate` and `/recall` implementation; `persona_check.sh` will need any-of-list support at that time.*
- **Telemetry:** MANDATORY per Composition Rule 3; calls `emit_telemetry.sh` per Rule 1 carve-out
- **Called by:** `/execute_task` Step 7 (Todo → In Progress); future `/close_task` (In Progress → Done) and `/delegate`/`/recall` (Phase 3)
- **Dependencies:** None (uses `awk`, `sed`, `mktemp`)
- **Script:** `.vault_link/.scripts/update_kanban.sh`
- *(CLI signature firmed 2026-05-28 by [[TiTan_Kit_Integration_Phase2]] — original Phase 0 entry was contract-only with no implementation; added explicit CLI flags, persona-origin guard semantics, atomic-write requirement, telemetry mandate, script path, and Phase-2-scoping note for Synthesizer support.)*
- *(`--from none` insertion mode added 2026-06-07 via `/graduate` (ratified with doc+script together) — closes the gap where `/new_task` step 5 documented `from_column=none` but the atom could only move existing lines, forcing manual board edits.)*

---

### `append_log`
- **Inputs:** `date: ISO`, `entry: str`
- **Outputs:** Line appended to `04_Logs/<date>.md`
- **Pre-conditions:** None (file auto-created)
- **Errors:** E2 if filesystem write fails
- **Idempotent:** ❌ (always appends)
- **Persona Gate:** Any

---

### `archive_file`
- **Inputs:** `source: str`, `dest: str`
- **Outputs:** File moved (preserves git history via `git mv` if applicable)
- **Pre-conditions:** `source` exists; `dest` parent directory exists
- **Errors:** E1 if source missing; E2 if dest exists
- **Idempotent:** ❌
- **Persona Gate:** Executioner

---

### `populate_summary`
- **Inputs:** `task_path: str`, `summary: dict[technical_meat, deviations, debt, proof]`
- **Outputs:** Task file with `## 🏁 COMPLETION SUMMARY` filled in
- **Pre-conditions:** Task file has the section header
- **Errors:** E3 if section missing or already populated
- **Idempotent:** ❌
- **Persona Gate:** Executioner

---

### `scan_inbox`
- **Inputs:** None
- **Outputs:** List of files in `00_Inbox/` with detected project link or `null`
- **Errors:** None (read-only)
- **Idempotent:** ✅
- **Persona Gate:** Researcher, Executioner

---

### `route_inbox_file`
- **Inputs:** `source: str`, `project: str | null`, `target_section: str`
- **Outputs:** File content extracted and routed; raw deleted from `00_Inbox/`
- **Errors:** E1 if source missing; E4 if project link points to nonexistent project
- **Idempotent:** ❌
- **Persona Gate:** Researcher

---

### `extract_facts`
- **Inputs:** `log_paths: list[str]`
- **Outputs:** List of candidate fact records (per `Memory_Schema.md`)
- **Errors:** None (analysis-only, never writes)
- **Idempotent:** ✅
- **Persona Gate:** Synthesizer

---

### `write_fact`
- **Inputs:** `fact: FactRecord` (per `Memory_Schema.md`)
- **Outputs:** Append to `03_Brain/Weekly_Synthesis/facts.jsonl`
- **Errors:** E3 if fact id collision
- **Idempotent:** ✅ (with same id, updates existing)
- **Persona Gate:** Synthesizer

---

### `emit_telemetry`
- **Inputs:** `record: TelemetryRecord` (see Section "Telemetry Schema")
- **Outputs:** JSONL line appended to `04_Logs/Telemetry/<YYYY-MM>.jsonl`
- **Errors:** None (best-effort; never blocks macro execution)
- **Arg validation:** flag-style args (`--*`), arg count outside 2–6, or non-numeric `duration_ms` → no JSONL write; rejection logged to `.write_failures.log`; exit stays 0 per the never-blocks contract. *(Added 2026-07-07 via /graduate, [[Brain_Audit_Drift_Repair]] — closes the corrupt-record hole at 2026-06.jsonl:556.)*
- **Idempotent:** ❌
- **Persona Gate:** Any

---

## Subagent Engine Atoms

> **Added by [[TiTan_Kit_Integration_Phase1]] (Phase 1, 2026-05-28).**
> These atoms exist solely to compose the `claude-agent-kit` 7-agent chain into the
> `/execute_task` macro. They are NOT general-purpose — they are Executioner-only and
> assume the project has a `.vault_link/` at the repo root.

> **Augmented by [[TiTan_Kit_Integration_Phase2]] (Phase 2, 2026-05-28):** the four helper atoms below (`session_state_write`, `persona_check`, `grep_section`, `in_progress_lock`) were specced in Phase 2 but inadvertently omitted from the Phase 1 Tool_Registry batch. Added retroactively when the omission surfaced during Phase 2's draft-2 build. Each entry reflects the script's actual behavior (e.g., `persona_check` outputs to stderr, not stdout — corrected per Phase 2 § Deviations during execution).

---

### `session_state_write`
- **Inputs:** `--persona <name>` `--session-id <id>` `--started-at <ISO ts>` `--surface <name>` (optional; default `claude-code`)
- **Outputs:** Writes `.vault_link/.session_state.json` atomically (mktemp + mv). On **stderr** (only if exit 2): single-line E2 message naming the failure (missing arg, mktemp failure, mv failure).
- **Pre-conditions:** Vault dir is writable; script auto-resolves vault location via `pwd -P` from its own directory.
- **Errors:** E2 only (filesystem write failure OR missing required arg).
- **Idempotent:** ❌ (each call overwrites — new session, new state)
- **Persona Gate:** Any (handshake context — no live persona to check yet; this script is what BINDS the persona for subsequent atoms)
- **Telemetry:** MANDATORY per Composition Rule 3 (write tool); calls `emit_telemetry.sh` per Rule 1 carve-out; best-effort, never blocks
- **Called by:** [[Context_Injection_Protocol]] § 1.5 Post-Boot Ritual; re-executed at every refresh trigger per § 4
- **Dependencies:** None (no `jq`; uses heredoc + `mktemp` + `mv`)
- **Script:** `.vault_link/.scripts/session_state_write.sh`

---

### `persona_check`
- **Inputs:** `$1` = expected persona name (e.g., `Executioner`)
- **Outputs:** Exit 0 if `.vault_link/.session_state.json` exists AND its `persona` field == `$1`. Else exit 4. On **stderr** (only if exit 4): single-line E4 message naming the mismatch (or the root cause: missing state file, missing `jq`, malformed JSON, missing/empty persona field, persona mismatch).
- **Pre-conditions:** None (script handles all failure modes by collapsing to E4)
- **Errors:** E4 only (file missing, malformed, persona missing, persona mismatch, missing `jq` — all collapse to E4 per spec)
- **Idempotent:** ✅ (read-only)
- **Persona Gate:** Any (this script IS the persona gate; using it does not require being a particular persona)
- **Telemetry:** None (read-only per Composition Rule 4)
- **Called by:** `/execute_task` slash command pre-flight; `write_task_section.sh` as a precondition before any mutation
- **Dependencies:** `jq` (with friendly missing-tool E4 check if not installed)
- **Script:** `.vault_link/.scripts/persona_check.sh`

---

### `grep_section`
- **Inputs:** `$1` = file path; `$2` = section name (e.g., `"Research Notes"`); `$3` = mode `present | empty | populated` (optional; default `present`)
- **Outputs:** Exit 0 on match, exit 1 on no-match, exit 3 on header-not-found. On **stderr** (only if exit 3): single-line E3 message.
- **Pre-conditions:** `$1` exists as a regular file; `$3` (if provided) is one of the three modes
- **Errors:** E3 (header not found, file missing, invalid mode arg)
- **Idempotent:** ✅ (read-only)
- **Persona Gate:** Any
- **Telemetry:** None (read-only per Composition Rule 4)
- **Called by:** `/execute_task` slash command (steps 6 and 12); promoted as canonical emoji-tolerant section matcher in `Task_Template.md` Verification Gateway prose (per Phase 1 OQ#5 amendment)
- **Dependencies:** None (uses `awk`)
- **Mode semantics:** `present` = header exists, body irrelevant. `empty` = header exists AND body is only blockquote, blank, **or HTML-comment** lines (`<!-- ... -->`; anchor markers are infrastructure, not content). `populated` = header exists AND body has non-blockquote, non-HTML-comment content. *(Amended 2026-05-28 from "blockquote/blank lines only" — anchor comments like `<!-- write_task_section section=X -->` would otherwise mark fresh-templated sections as populated and break the `/execute_task` step 6 cache check; user-authorized one-line correction during Phase 2 build, no Architect round-trip; deviation logged in [[TiTan_Kit_Integration_Phase2]] § Deviations during execution.)*
- **Header match:** via `lib_section.sh` `sec_heading_name` (the template rule) — one leading emoji token is optional, so `## 🔬 Research Notes` and `## Research Notes` both match, but agent sub-headings such as `## Spec: Validator Report` are never taken as the `Validator Report` header. *(Amended via /graduate 2026-11-09 by [[Kernel_Graduate_Chain_Consolidation]], from [[Spec_Gate_And_Test_Isolation_Hardening]]; previously the regex `^##\s+(\S+\s+)?<section name>\s*$`.)*
- **Script:** `.vault_link/.scripts/grep_section.sh`

---

### `in_progress_lock`
- **Inputs:** `$1` = project name (e.g., `TiTan_LLM_OS`); `$2` = current task basename (without `.md`; excluded from scan to allow resume)
- **Outputs:** Exit 0 if no OTHER **non-epic** task in `.vault_link/02_Tasks/<project>/*.md` has YAML `status: in_progress`. Tasks with `type: epic` are skipped (exempt — see [[System_Agents]] § /execute_task step 5). Else exit 3 + prints offending task basename on stdout.
- **Pre-conditions:** `.vault_link/02_Tasks/<project>/` directory exists (empty dir is fine — yields exit 0)
- **Errors:** E3 only (another in-progress task found)
- **Idempotent:** ✅ (read-only)
- **Persona Gate:** Any (caller will already have passed `persona_check Executioner` if invoked from `/execute_task`)
- **Telemetry:** None (read-only per Composition Rule 4)
- **Called by:** `/execute_task` slash command step 5
- **Dependencies:** None (uses `grep`/`awk` on YAML)
- **Script:** `.vault_link/.scripts/in_progress_lock.sh`

---

### `task_contract_check`
- **Inputs:** `--task-path <abs>`
- **Outputs:** Refuses to execute a task whose header contract is still template placeholders. Checks `§ Declarative Objective`, `§ Definition of Done`, `§ Verification Gateway` for the exact `Task_Template` placeholder LINES (whole-line match — prose that merely mentions the strings is not a false positive). It also refuses a frontmatter `epic` field that is missing, empty, still `{{epic}}`, or neither `none` nor an open epic task of the same project folder (§ 1.3 Git flow rule 2); one `CONTRACT FAIL` line per failure, all failures printed.
- **Errors:** exit 0 authored ("CONTRACT: OK"); exit 3 a placeholder remains or the epic field is invalid (names the section or field on stderr); E2 bad args / file missing.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none (read-only per Composition Rule 4).
- **Called by:** `/execute_task` Step 5.5 (pre-research guard); the Orchestrator tick routes a failure to `queue_attention`.
- **Script:** `.vault_link/.scripts/task_contract_check.sh`
- *(Added 2026-06-17 by [[Task_Contract_Population_And_Guard]]; registered via /graduate. Companion change: `create_task` gained optional `--objective` to populate `§ Declarative Objective` at creation.)* *(Epic-field check built by [[Git flow A - mandatory epic field on every task]]; amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `author_contract`
- **Inputs:** `--task-path <abs>` `--section <objective|dod|gateway>` `--content-file <abs>` `--source-persona <name>` `[--overwrite]`
- **Outputs:** Authors a task's HEADER contract section (Declarative Objective / Definition of Done / Verification Gateway), located by header text, through a guarded script — so an existing task's contract can be filled without an inline `.md` Edit (which the harness blocks). Atomic; refuses an already-authored section unless `--overwrite`.
- **Errors:** E1 task/content missing or mv fail; E3 missing/invalid args, header not found, or already-authored without `--overwrite`; E4 persona.
- **Idempotent:** ❌ (write). **Persona Gate:** Executioner. **Telemetry:** MANDATORY.
- **Called by:** `/new_task` at creation — its contract step authors `§ Definition of Done` + `§ Verification Gateway` (objective seeded by `create_task --objective`); and human/agent to fill or repair a contract on an existing task ahead of the `task_contract_check` guard (`/execute_task` Step 5.5).
- **Script:** `.vault_link/.scripts/author_contract.sh`
- *(Added 2026-06-17 — completes the population half of [[Task_Contract_Population_And_Guard]], whose guard shipped ahead of a full authoring path; registered via /graduate.)*

---

### `invoke_researcher`
- **Inputs:** `task_path: str`, `refresh: bool = false`
- **Outputs:** Research report (markdown). Subagent reads vault read-only paths plus repo source.
- **Pre-conditions:** `task_path` exists; project root has `.vault_link/`
- **Errors:** E1 if `task_path` missing or no vault; E4 if persona != Executioner; E2 if subagent invocation fails (retry once, then halt with exact error)
- **Idempotent:** ✅ when `refresh=false` AND task .md `## Research Notes` already populated (returns cached content from the task file itself, no subagent spawn); ❌ otherwise
- **Persona Gate:** Executioner

---

### `invoke_spec_writer`
- **Inputs:** `task_path: str`
- **Outputs:** Spec content (markdown)
- **Pre-conditions:** `task_path` exists; `## Research Notes` already populated in the task file
- **Errors:** E1 if pre-conditions fail (must run `invoke_researcher` first); E4 if not Executioner; E2 if subagent fails
- **Idempotent:** ❌ (re-runs always; LLM output varies)
- **Persona Gate:** Executioner

---

### `invoke_builders`
- **Inputs:** `task_path: str`, `spec: str`
- **Outputs:** Combined builder report `{backend: ..., frontend: ..., api_contract: ...}`. Side effect: modifies repo source code.
- **Pre-conditions:** `task_path` exists with `## Spec` populated; source-code gate UNLOCKED
- **Errors:** E1 if pre-conditions fail; E4 if not Executioner OR source-code gate locked; E2 if either subagent fails OR violates its lane (UI subagent writing backend files, etc.)
- **Idempotent:** ❌ (rewrites code; leaves git diff)
- **Persona Gate:** Executioner

---

### `invoke_test_verifier`
- **Inputs:** `task_path: str`, `story: str`
- **Outputs:** `{coverage_map: ..., run_result: PASS|FAIL, bugs: [...]}`. Side effect: writes test files.
- **Pre-conditions:** `task_path` exists; `## Spec` populated; `invoke_builders` has completed
- **Errors:** E1 if pre-conditions fail; E4 if not Executioner; E5 if test fails AND no bugs reported (suggests test-infra issue, not code defect)
- **Idempotent:** ❌
- **Persona Gate:** Executioner

---

### `invoke_validator`
- **Inputs:** `task_path: str`
- **Outputs:** `{verdict: SHIP|FIX|BLOCK, critical: [...], important: [...], minor: [...], good: [...]}`
- **Pre-conditions:** `task_path` exists; `## Spec` populated; builders ran; test-verifier ran with PASS
- **Errors:** E1 if pre-conditions fail; E4 if not Executioner; E2 if subagent fails
- **Idempotent:** ✅ (read-only; safe to re-run, though report content varies)
- **Persona Gate:** Executioner

---

### `write_task_section`
- **Inputs:** `task_path: str`, `section: enum[research_notes, spec, validator_report, verification_output, postmortem, pm_decision]`, `content: str`, `source_persona: str`, `overwrite: bool = false` A task file created before the `postmortem` or `pm_decision` section existed gets that section's template block inserted on its first write. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Outputs:** Updated task .md with the named section populated
- **Pre-conditions:**
    - `task_path` exists
    - **`source_persona` argument equals the live session persona** (verified by atom against session state, NOT trusted from caller input — see Composition Rule 5)
    - Live session persona == `Executioner`
    - Section is currently empty, OR `overwrite=true` (allowed only during test-verifier bug-loop iterations on the `verification_output` section)
- **Errors:**
    - E1 if `task_path` missing
    - **E4 if `source_persona` arg ≠ live session persona** (persona-origin guard — the core safety property; a kit subagent cannot satisfy this even if it acquired the atom)
    - **E4 if live session persona ≠ Executioner**
    - E3 if section already populated and `overwrite=false`
- **Idempotent:** ❌ (always writes; `overwrite=true` replaces existing content)
- **Persona Gate:** Executioner (enforced via persona-origin guard at runtime, not by declaration alone)
- **Telemetry:** MANDATORY; `args_hash = sha1(task_path + section + sha1(content) + source_persona + overwrite)` — section identifier is hashed with the rest to avoid leaking content position
- **Content input:** `--content-file <path>`, or `--content-file -` to read the content from stdin (a single-quoted heredoc). Subagents (planner, researcher, spec-writer, validator, pm-reviewer) persist their own section this way; the PreToolUse hook `bash_write_task_section_only.sh` limits them to this one command, a `--task-path` under `.vault_link/02_Tasks/<Project>/<Name>.md`, and the section their role owns (planner/spec-writer: `spec`; researcher: `research_notes`; validator: `validator_report`; pm-reviewer in decide mode: `pm_decision`). *(Added via /graduate 2026-11-09 by [[Kernel_Graduate_Chain_Consolidation]], from [[Thin_Orchestrator_Subagent_Self_Write]] and [[Write_Task_Section_Hook_Argument_Scope]].)* *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `set_task_status`
- **Inputs:** `--task-path <abs>` `--from-status <enum>` `--to-status <enum>` `--source-persona <name>`
  - `<enum>` ∈ `{ todo, in_progress, done, blocked, delegated, deferred }` (atom validates against allowed set); `deferred` is reachable only as `in_progress` → `deferred` and left only as `deferred` → `todo`, E3 for any other pair touching it. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Outputs:** Updated task .md with YAML `status:` field changed. **Atomic via mktemp + awk-to-temp + mv (NOT in-place sed)** — temp file is generated by awk transformation, then renamed over the original. On **stderr** (only if non-zero): single-line E-class message.
- **Pre-conditions:**
    - `task_path` exists
    - YAML `status:` field (in the first frontmatter block between `---` markers) currently equals `from_status`
    - **`source_persona` arg equals live session persona** (persona-origin guard, Composition Rule 5)
    - **Live session persona == `Executioner`** (verified via `persona_check.sh`)
- **Errors:**
    - E1 if `task_path` missing
    - E3 if current YAML status != `from_status` (precondition fail — caller's view of state is stale, OR YAML/Kanban drift suspected)
    - E3 if `from_status` or `to_status` is not in the allowed enum
    - **E4 if `source_persona` arg != live session persona** (persona-origin guard)
    - **E4 if live session persona != Executioner**
- **Idempotent:** ✅ in the sense that re-running with the same `from_status` after a successful flip yields E3 (status no longer matches `from`) — same observable end-state as no-op, just loud. Caller should not blindly retry.
- **Persona Gate:** **Executioner** (enforced via `persona_check.sh` exit code, NOT by declaration alone — same pattern as `write_task_section`).
- **Telemetry:** MANDATORY per Composition Rule 3; calls `emit_telemetry.sh` per Rule 1 carve-out; `args_hash = sha1(task_path + from_status + to_status + source_persona)`.
- **Called by:** `/execute_task` Step 7 (`todo` → `in_progress` after Kanban move). Future macros: `/close_task` (`in_progress` → `done`), `/recall` (revert), `/delegate` (→ `delegated`).
- **Dependencies:** None (uses `awk`, `mktemp`, `mv`).
- **Body-safety property:** YAML-only mutation. The atom transforms ONLY the YAML frontmatter block (between the first two `---` markers); task body markdown is never touched — important because body prose may legitimately contain phrases like `` `status: in_progress` `` (e.g., spec text referencing other tasks), and the atom must not false-positive on those.
- **Script:** `.vault_link/.scripts/set_task_status.sh`
- *(Added 2026-05-28 by [[TiTan_Kit_Integration_Phase2]] to close the YAML-status-mutation gap discovered while drafting the `/execute_task` slash command. Without this atom, Step 7 of the slash command would require an inline bash mutation outside `write_task_section.sh`'s scope, which would create a precedent for Hard Rule bending. User-decided 2026-05-28 to build the atom rather than document the bend.)*

---

### `session_state_cleanup`
- **Inputs:** `[--session-id <id>]` `[--max-age-hours <N>]` `[--dry-run]`
- **Outputs:** Removes stale `.session_state.<id>.json` files. Sweep mode (no `--session-id`) deletes keyed files older than `--max-age-hours` (default 24); `--session-id` removes one file regardless of age. NEVER touches the legacy singleton `.session_state.json`. On **stdout**: per-file `removed`/`would remove` lines + a summary.
- **Pre-conditions:** None (script resolves vault via `pwd -P`)
- **Errors:** E2 (invalid args); E3 (`--session-id` given but no matching file)
- **Idempotent:** ✅ (a second sweep removes nothing new)
- **Persona Gate:** Any (housekeeping; only ever touches the `.session_state.<id>.json` pattern)
- **Telemetry:** MANDATORY (self-emits via `emit_telemetry.sh`)
- **Script:** `.vault_link/.scripts/session_state_cleanup.sh`
- *(Added 2026-06-14 by [[Orchestrator_A2_Session_State_Isolation]]; registered via /graduate 2026-06-15 Phase B.)*

---

### `queue_attention`
- **Inputs:** `--task <[[Name]]|Name>` `--state <enum>` `--source <enum>` `--run-id <id>` `--reason <text>` `--source-persona <name>` `[--queue-file <path>]` `[--trigger <H1|H2|H3|H4>]`
  - `state` ∈ `{ spec_gate, close_gate, retries_exhausted, no_progress, orphaned_lock, panel_escalate, retro_promote, drift_conflict, publish_gate, human_only }` *(`retro_promote` listed and `drift_conflict` / `publish_gate` added via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)* *(`human_only` added via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
  - `source` ∈ `{ orchestrator, pm_reviewer, failure_panel }`
  - `trigger` ∈ `{ H1, H2, H3, H4 }` (H1 spend, H2 irreversible external action, H3 business pivot, H4 owner hands or credentials; [[System_Agents]] § 1.6): required with `human_only`, refused (E3) with any other state.
- **Outputs:** Appends ONE entry line under `## Open` in `Needs_Attention.md` (vault root; seeded from `00_Templates/Needs_Attention_Template.md` if absent). Atomic (mktemp + mv). Line format: `- [ ] [[<task>]] | state: <s> | source: <src> | run_id: <id> | queued: <ISO> | reason: <text>`; a `human_only` entry carries `| trigger: <H1-H4>` right after the state field (aligns with [[Orchestrator_PRD_v2]] § 5).
- **Pre-conditions:** Queue parent dir exists; `source_persona` arg == live persona (Executioner)
- **Errors:** E1 (queue parent missing / write fail); E3 (missing/invalid args); E4 (persona)
- **Idempotent:** ✅ (no-op when an UNCHECKED entry with the same task+state+run_id exists; a resolved/checked entry permits re-escalation)
- **Persona Gate:** Executioner (the loop dispatches as Executioner; `source` is a data field, not the executor)
- **Telemetry:** MANDATORY (self-emits via `emit_telemetry.sh`)
- **Script:** `.vault_link/.scripts/queue_attention.sh`
- *(Added 2026-06-14 by [[Orchestrator_A3_Needs_Attention_Queue]]; registered via /graduate 2026-06-15 Phase B.)* *(`human_only`, `--trigger` and the trigger field added via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

## Orchestrator Loop Atoms (Phase C)

> Registered via /graduate 2026-06-15 Phase C. Built by [[Orchestrator_C1_Run_Loop_And_Dispatch]] – [[Orchestrator_C4_Stale_Lock_Recovery]]. They compose the autonomous outer loop ([[Orchestrator_PRD_v2]]); the `/orchestrator_tick` macro orchestrates them. Read-only atoms emit no telemetry (Composition Rule 4).

### `fetch_next_task`
- **Inputs:** `--project <name>` `[--board <path>]` `[--tasks-dir <path>]`
- **Outputs:** Next eligible task basename from the project's Todo column on stdout — status `todo` (so never `blocked`, `in_progress` or `deferred`), `type != epic`, and every task named in its optional `depends_on` frontmatter list has status `done` (live or archived, any project; a deferred, blocked, in-progress, missing or unparseable dependency, a self-dependency or a cycle keeps the task skipped); priority high>medium>low, board order as tiebreak (§4.1). *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Errors:** exit 1 if no eligible task (the loop STOP signal); E2 bad args / board missing.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/fetch_next_task.sh`

### `run_digest`
- **Inputs:** `--run-id <id>` `--line <text>` `[--digest-dir <path>]`
- **Outputs:** Appends one ISO-stamped line to `04_Logs/Orchestrator/<run_id>.md` (header created if absent). The REPORT primitive (§3); run-keyed, distinct from date-keyed `append_log`.
- **Errors:** E2 bad args / write failure.
- **Idempotent:** ❌ (always appends). **Persona Gate:** any. **Telemetry:** none (logging primitive).
- **Script:** `.vault_link/.scripts/run_digest.sh`

### `spec_rubric`
- **Inputs:** `--task-path <abs>`
- **Outputs:** Deterministic FORM layer of the spec gate (§4.4 layer 1): spec populated + file-change list present + zero open-question markers. The semantic layer is the `pm-reviewer` subagent.
- **Errors:** exit 0 PASS; 3 rubric FAIL (reason on stderr); E2 bad args / file missing.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/spec_rubric.sh`

### `panel_guard`
- **Inputs:** `--task <name>` `--run-id <id>` `[--state-file <path>]`
- **Outputs:** Enforces the failure panel convenes at most once per task per run (§4.3). First convene exit 0; repeat exit 3 (escalate, do not re-panel). Also used by `/orchestrator_tick` Step 4 as the once-per-run dispatch guard (`--state-file 04_Logs/Orchestrator/.dispatched.<run_id>`). Also the once-only repair-round and conflict-attempt budget of `publish` (`--state-file 04_Logs/Orchestrator/.publish_repair` and `.publish_conflict`, § 1.3 Git flow rule 7). *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
- **Errors:** E2 bad args.
- **Idempotent:** ❌ (records convene state). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/panel_guard.sh`

### `task_owner`
- **Inputs:** `--task-path <abs>` `[--run-id <id> --source-persona <name>]` `[--get]`
- **Outputs:** Stamps/reads `orchestrator_run_id` in task YAML (run-ownership marker, §6). Set is atomic (mktemp+mv); `--get` prints the current value.
- **Errors:** E1 task missing / write fail; E3 missing args; E4 persona (set only).
- **Idempotent:** ❌ on set (last write wins); ✅ on `--get`. **Persona Gate:** Executioner (set); any (`--get`). **Telemetry:** MANDATORY on set.
- **Script:** `.vault_link/.scripts/task_owner.sh`

### `stale_lock_scan`
- **Inputs:** `--project <name>` `--live-run-id <id>` `[--tasks-dir <path>]` `[--route]` `[--queue-file <path>]` `[--host-project <name>]`
- **Outputs:** Prints in_progress, non-epic task basenames carrying a DEAD (≠ live) `orchestrator_run_id` — orphans to queue (§6). Unstamped / live-owned / todo / epic are skipped. With `--route`, prints one TAB-separated verdict line for the project's lock holder: `free` | `human<TAB>H` (any holder unstamped) | `escalated<TAB>H<TAB>state` (open non-orphaned_lock entry under `## Open` in the queue file) | `resume<TAB>H<TAB>owner_run_id`. With `--host-project` set to a non-empty name other than `--project`, plain mode prints nothing and exits 0 without reading the tasks dir; no effect with `--route`. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Errors:** E2 bad args / dir missing.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/stale_lock_scan.sh`

### `budget_check`
- **Inputs:** `--run-id <id>` `--ceiling <minutes>` `[--digest-dir <path>]`
- **Outputs:** Wall-clock minutes since the run start encoded in the run id (`run-YYYYMMDDTHHMMSSZ`; falls back to the first digest line for ids without a timestamp), checked against `budget.max_minutes` (§3 BUDGET). Exit 0 under the ceiling (or no digest lines yet); exit 3 when elapsed >= ceiling → the tick writes a `stop` line.
- **Errors:** E2 invalid args / missing digest file / unparseable timestamp; E3 ceiling reached.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/budget_check.sh`
- *(Built by [[Orchestrator_Budget_Measurement]]; registered via /graduate 2026-10-30. Epoch parse pins `TZ=UTC` — BSD date reads the literal `Z` as local time otherwise.)*

---

### `resolve_attention`
- **Inputs:** `--task <[[Name]]|Name>` `--state <enum>` `--run-id <id>` `--resolution <fixed_code|fixed_spec|fixed_brief|fixed_brain|wont_fix|duplicate|promoted>` `--source-persona <name>` `[--note <single-line text>]` `[--queue-file <path>]`
- **Outputs:** Flips the first UNCHECKED `- [ ]` entry under `## Open` matching the `(task, state, run_id)` triple to `- [x]` and appends ` | resolved: <class> | resolved_at: <ISO8601Z> [| note: <text>]`. Atomic via mktemp + mv. The `resolved:` class is the countable field consumed by `/retrospective`.
- **Pre-conditions:** Queue file exists; a matching open entry exists (or the matching entry is already checked → idempotent no-op).
- **Errors:** E1 queue file missing / write failure; E3 invalid args, invalid resolution class, newline in `--note`, or no matching open entry; E4 persona.
- **Idempotent:** ✅ (already-resolved matching entry → exit 0 no-op, no double-append)
- **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`)
- **Telemetry:** MANDATORY (`resolve_attention` record; per Rule 1 carve-out)
- **Script:** `.vault_link/.scripts/resolve_attention.sh`
- *(Implemented 2026-07-07 by [[Orchestrator_Feedback_Loop]] slice A; registered via /graduate 2026-07-07. Resolve-side counterpart to `queue_attention` — resolution is a distinct verb from queueing, hence a sibling atom rather than a write-side flag.)*

---

### `run_gateway`
- **Inputs:** `--task-path <abs>` `--source-persona <name>` `[--orchestrator-mode]`
- **Outputs:** Self-extracts the `**Test Command:**` from the task file's `§ 🧪 Verification Gateway` (NEVER accepts the command as an argument — single source of truth is the file), validates it, executes it via `bash -c`, and prints the pinned stdout contract: `GATEWAY_CMD=<cmd>` / `GATEWAY_EXIT=<inner exit>` / `--- GATEWAY OUTPUT ---` / combined output. Atom exit 0 means "gateway ran"; the inner result is `GATEWAY_EXIT`.
- **Validation chain (all E3):** command substitution (`$(` or backtick) denied anywhere; absolute-path leading token denied; destructive leading tokens (`rm dd mkfs shred truncate kill`) denied; first-token-bounded allowlist (`bash sh node npm pnpm npx uv make go grep git curl docker python(3) pytest xcodebuild sqlite3 test cd` + `./`, `.venv/bin/` and `.vault_link/` path prefixes); a path-prefixed leading token containing a `..` segment or any character outside `[A-Za-z0-9._/+-]` is denied (later words are not constrained). Under `--orchestrator-mode`, `gateway_provenance != human` in task frontmatter (absent = `human`) → E3 refuse.
- **Errors:** E1 task file / section / Test Command missing; E3 allowlist or provenance refusal (distinct stderr reasons); E4 persona.
- **Idempotent:** depends on the gateway command itself (the atom adds no state).
- **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`)
- **Telemetry:** MANDATORY (`run_gateway` record)
- **Script:** `.vault_link/.scripts/run_gateway.sh`
- *(Implemented 2026-07-07 by [[Harden_Verification_Gateway_Eval]]; registered via /graduate 2026-07-07. Replaces the raw `eval "$TEST_CMD"` at `/execute_task` Step 13. Documented residual gaps: `&&`/`;` chains under trusted human authorship, `cd`-absolute args, no sandbox — the provenance gate is the control for the untrusted-inbox path. `gateway_provenance` is stamped at authoring time by `author_contract.sh --provenance`.)*

---

### `commit_task`
- **Inputs:** `--task-path <path>` `--source-persona <name>` `[--run-id <id>]` `[--caller-role <role>]`
- **Outputs:** Reads the task's `## Spec` → `### Files touched` block itself, keeps entries inside the cwd's git repo, stages exactly those dirty paths (plus the acceptance-test ride-along), commits them on the temporary `task/<slug>` cut from the tip of the task's integration branch, then lands that commit as ONE single-parent squash on the integration branch (§ 1.3 Git flow rules 1 and 4) with `Task-Branch:` / `Task-Commit:` trailers. The integration branch is decided by `gf_resolve` from the task's `epic` field and the repo only; an `epic: none` task in a repo without staging keeps its commit on its own `task/<slug>`. `--run-id` only adds an `Orchestrator run:` body line and switches out-of-list reporting to `IGNORED:`; it never chooses a branch. Stdout (exit 0, pinned): `COMMIT_BRANCH=<integration branch|none>` / `COMMIT_SHA=<landed sha|none>` / `COMMIT_STAGED=` / `COMMIT_TESTS=` plus `NOTE:` (`created <integ> from <base> <short>`, `landed pending <branch> onto <integ>`), `SKIPPED:`, `WARN_OUT_OF_LIST:` (interactive) or `IGNORED:` (`--run-id`) lines. Nothing to commit = exit 0, `COMMIT_SHA=none`.
- **Pre-conditions (all E3, before any git change):** Files touched block with marked entries and no unclosed code fence; HEAD attached and born; no merge / cherry-pick / revert / rebase / sequencer in progress; `epic` field valid; no legacy `orch/<run>/<slug>` branch for the task; base guard: the work sits on the tip of its integration branch (or on the base-branch tip when that branch does not exist yet); integration branch not checked out in another worktree; default branch resolvable when needed (`origin/HEAD`, else exactly one of `main`/`master`); valid branch names and no ref-name conflict; nothing staged outside the list. Each refusal names a remedy.
- **Errors:** E1 task file missing or cwd not a work tree; E2 switch / add / commit failed before a task commit exists (incl. hooks), or a landing step failed (a re-run finishes it); E3 precondition refusal; E4 persona or worker-class `--caller-role`.
- **Side effects:** Before the commit, switches to `task/<slug>` cut at the integration tip. After the commit the landing is ref-only (`commit-tree`, compare-and-swap `update-ref`, `symbolic-ref` of HEAD, `branch -D`): no switch, the worktree is untouched, HEAD is left on the integration branch and the temporary branch is deleted. New branches never track a remote. `WARN: swept into commit: <path>` names out-of-list paths a hook or concurrent `git add` put into the commit. Never pushes, fetches, merges, stashes or resets.
- **Idempotent:** ✅ (a re-run finds the listed paths clean and is a no-op, or lands a pending `task/<slug>` left by a failed landing)
- **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`)
- **Telemetry:** MANDATORY (`commit_task` record)
- **Script:** `.vault_link/.scripts/commit_task.sh`. Sourced libraries shared by the Git flow atoms: `lib_epic.sh` (epic field parse, open-epic check, `epic_slug`), `lib_git_flow.sh` (integration-branch resolution, ref-only landing, run-chain listing) and `lib_git_flow_publish.sh` (in-memory trial merge, clean-tree check, published marker).
- *(Implemented by [[Close_Task_Commit_Step]]; registered via /graduate 2026-11-07. Called by `/close_task` before Populate. Integration-branch landing built by [[Git flow B - commit and integrate onto the integration branch]]; amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `integrate_task`
- **Inputs:** `--task-path <path>` `--source-persona <name>` `[--allow-missing-branch]` `[--caller-role <role>]` (cwd = project repo)
- **Outputs:** Local-only and idempotent. Reports `already-integrated` for a task `commit_task` already landed; lands a leftover or legacy task branch (`task/<slug>` or `orch/<run>/<slug>`) that is based on the integration tip, with HEAD on it, as ONE single-parent squash (`task(<Project>): <Task_Name>`, body `Closes [[<Task_Name>]]`, trailers `Task-Branch:` / `Task-Commit:`). Stdout (exit 0, pinned, in this order): `INTEGRATE_SHA=<short sha|none>` / `INTEGRATE_STATE=integrated|already-integrated|skipped-no-branch` / `INTEGRATE_TASK_BRANCH=<name|none>` / `RELEASE_PR=skipped` (always) plus `WARN:` lines. On failure: one `E<n>:` line on stderr, empty stdout.
- **Pre-conditions (all before any change):** HEAD attached and born; no git operation in progress; `epic` field valid; at most one candidate branch (none → `already-integrated` from the `Task-Branch` trailer on the integration branch, `skipped-no-branch` with `--allow-missing-branch`, else E3); an `orch/` candidate not on a leftover run-branch chain; integration branch not checked out in another worktree; HEAD on the candidate, which is built on the integration tip; the squash changes the tree.
- **Errors:** E1 task file / work tree; E2 git plumbing failure at a landing step (a re-run finishes it); E3 precondition; E4 persona or worker-class `--caller-role`. Exit 5 is retired.
- **Side effects:** Ref-only landing as in `commit_task`; the index and worktree are never touched; the default branch is never merged into. Never fetches, pushes, lists remotes, runs `gh` or touches a PR.
- **Idempotent:** ✅ keyed on `Task-Commit: <task tip sha>` in the integration branch's first-parent history, or on the task tip being contained in it.
- **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`)
- **Telemetry:** MANDATORY (`integrate_task` record)
- **Script:** `.vault_link/.scripts/integrate_task.sh`
- *(Implemented by [[Integrate_Task_Squash_Atom]]; made local-only by [[Git flow B - commit and integrate onto the integration branch]]. Called by `/close_task` Step 2.6 for every close in a staging project. Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `publish`
- **Inputs:** `--mode epic|tail|backup|cleanup` `--source-persona Executioner` plus, per mode: epic `--project <name> --epic <name|[[link]]> [--run-id <id>] [--validated <full epic sha>]`; tail `--project <name> [--run-id <id>]`; backup `--task-path <task.md> [--run-id <id>]`; cleanup `--project <name> --epic <name|[[link]]>`; always optional `[--caller-role <role>] [--queue-file <path>]`. Run from inside the project repo.
- **Outputs:** § 1.3 Git flow rules 7 to 9. Epic mode: back-merge the base into `epic/<slug>` (merge, never rebase), every gateway of the epic's tasks, then a merge commit into `staging`, push of `staging` and the single Release PR (staging project) or a push of the epic branch and its PR to the default branch (no staging); then the published marker `refs/published/epic/<slug>` and, in a staging project, cleanup. Tail mode: gateways of the standalone commits on local `staging`, push of `staging`, Release PR. Backup mode: pushes the epic branch only when the committed `.vault_project.conf` on the base branch sets `backup_push: on` and `branch_push_starts_build: no`, else `backup-off`. Cleanup mode: deletes the branch of a published epic (no staging: only after its PR is merged). Stdout (exit 0): `PUBLISH_MODE=` / `PUBLISH_STATE=` / `PUBLISH_BRANCH=` / `RELEASE_PR=`, then `GATEWAY:`, `GATEWAY_SKIPPED:` and `NOTE:` lines; every non-zero exit prints one `E<n>: <reason>; <remedy>` line.
- **Errors (exit codes):** 0 done or no-op; 1 E1 missing; 2 E2 a git or `gh` step failed (an identical re-run finishes it); 3 E3 refusal, nothing changed; 4 E4 persona or worker; 5 red gateway, the repair round is available; 6 merge conflict, the one resolution attempt is available; 7 validator required for a hand-resolved merge; 8 `publish_gate` already queued (the round or attempt is spent, counted with `panel_guard`).
- **Side effects:** The only script that pushes: `staging` or an `epic/` branch, never forced, never a `+` refspec, never the default branch. `gh pr list|create` only, never merges a PR. Never fetches or rebases. Calls `run_gateway` for every gateway it runs, `panel_guard` to count the repair round and the resolution attempt, and `queue_attention` for `publish_gate` entries (one Needs_Attention write each; Composition Rule 1 second exception). *(Amended via /graduate 2026-11-30 by [[Git flow F - fixes before publication of the epic branch model]]; approval delegated by operator.)*
- **Idempotent:** ✅ every step is skipped once its effect is present; a re-run resumes at the first unfinished step.
- **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`)
- **Telemetry:** MANDATORY (`publish` record; the epic or project name as the task field)
- **Called by:** `/publish` (epic, tail, cleanup); `/close_task` Step 2.5 (backup).
- **Script:** `.vault_link/.scripts/publish.sh`
- *(Built by [[Git flow C - publish command drift check and cleanup]]; registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `drift_check`
- **Inputs:** `--task-path <task.md>` `[--run-id <id>]` `[--queue-file <path>]`, run from inside the project repo.
- **Outputs:** § 1.3 Git flow rule 6. For an epic task whose epic branch exists, trial-merges the base branch into it in memory (`merge-tree --write-tree` into a throw-away object directory; git ≥ 2.38). Silent when clean or already up to date; on a conflict queues `drift_conflict` once per base-branch tip and prints one `DRIFT:` line. Anything that stops the check prints `WARN: drift check skipped: <reason>`.
- **Errors:** none; always exit 0.
- **Side effects:** none in the project repo (no file, ref, index or object change); one queue entry through `queue_attention`.
- **Idempotent:** ✅ (dedup on epic, state and base tip, checked or not). **Persona Gate:** any (the queue write is gated inside `queue_attention`). **Telemetry:** none.
- **Called by:** `/orchestrator_tick` Step 5, before dispatch.
- **Script:** `.vault_link/.scripts/drift_check.sh`
- *(Built by [[Git flow C - publish command drift check and cleanup]]; registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `epic_switch_check`
- **Inputs:** `--task-path <task.md>`, run from inside the project repo.
- **Outputs:** § 1.3 Git flow rules 3 and 9. Exit 0 prints `SWITCH_TARGET=<branch>` and `SWITCH=<none|needed>`. Refuses (E3, one line with the remedy) a task of a published epic, an invalid epic field, or a needed switch when the tree is not clean (staged, unstaged, or untracked outside the ignore rules). Never switches.
- **Errors:** E1 task file or work tree missing; E3 refusal.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none.
- **Called by:** `/execute_task` Step 5.7, which performs the switch.
- **Script:** `.vault_link/.scripts/epic_switch_check.sh`
- *(Built by [[Git flow C - publish command drift check and cleanup]]; registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `migrate_run_chain`
- **Inputs:** `--repo <path>` (`--epic <name|[[link]]>` | `--branch epic/<slug>`) `[--tip <branch>]` `[--write --source-persona Executioner]` `[--caller-role <role>]`
- **Outputs:** Names the tip of a leftover chain of `orch/<run>/<slug>` run branches as the epic branch given explicitly. Dry-run by default (`MODE:` and `PLAN:` lines); `--write` creates or fast-forwards `epic/<slug>`, moves HEAD by `symbolic-ref` when it is on the tip, and deletes the chain members (`DONE:` lines). No commit is created or rewritten. `NOTHING:` when there is no chain.
- **Errors:** 1 repo missing or not a work tree; 2 git failure while writing; 3 refusal (several tips without `--tip`, diverged epic branch, HEAD on a non-tip member, ref conflict, `--epic none`); 4 persona or worker.
- **Idempotent:** ✅ **Persona Gate:** Executioner for `--write` (dry run: any). **Telemetry:** MANDATORY with `--write`.
- **Script:** `.vault_link/.scripts/migrate_run_chain.sh`
- *(Built by [[Git flow B - commit and integrate onto the integration branch]]; registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `audit_run_chains`
- **Inputs:** `[--repo <path>]...` `[--search-root <dir>]...` (no argument: the git toplevel of the cwd)
- **Outputs:** Lists leftover run-branch chains: `REPO:`, `CHAIN:` and `ERROR:` lines, final `AUDIT: repos=<n> chains=<n> errors=<n>`. Exit 0 when there is none, 1 when at least one chain exists, 2 on bad arguments or errors only.
- **Idempotent:** ✅ (read-only; git read subcommands only, `GIT_OPTIONAL_LOCKS=0`). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/audit_run_chains.sh`
- *(Built by [[Git flow B - commit and integrate onto the integration branch]]; registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `backfill_epic_field`
- **Inputs:** `[--confirm --source-persona Executioner]`
- **Outputs:** One proposal row per `.md` under `02_Tasks/*/` (`add | fill | keep | review | skip`, the value, the derivation) and a `TOTAL` line; writes nothing without `--confirm`. With `--confirm` inserts or fills the `epic` line and retypes an epic-named, referenced `type: task` file to `type: epic`; atomic per file. One-off migration, applied 2026-11-29.
- **Errors:** 1 a file write failed; 3 bad args or `--confirm` without a persona; 4 persona.
- **Idempotent:** ✅ (a second confirm changes nothing). **Persona Gate:** Executioner with `--confirm` (dry run: any). **Telemetry:** MANDATORY with `--confirm`.
- **Script:** `.vault_link/.scripts/backfill_epic_field.sh`
- *(Built by [[Git flow A - mandatory epic field on every task]]; registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

---

### `invoke_planner`
- **Inputs:** `task_path`, `refresh: bool`
- **Outputs:** `## 📐 Spec` persisted by the planner subagent itself (`write_task_section --section spec --content-file -`), with Responsibility map, Context pack, Files touched and `Build split` line; ≤2-line status (`WROTE spec`, `open_questions: N`).
- **Errors:** E3 if the spec is not persisted (coordinator checks with `grep_section`).
- **Persona Gate:** Executioner (coordinator)
- **Telemetry:** MANDATORY (`invoke_planner`, `auto`, task-attributed)
- *(Default first agent of `/execute_task` since [[Chain_Consolidation_Planner_Context_Pack]]; registered via /graduate 2026-11-09 by [[Kernel_Graduate_Chain_Consolidation]]. `invoke_researcher` / `invoke_spec_writer` remain for /feature, /feature-prd, /bugfix.)*

---

### `codemap_refresh`
- **Inputs:** `[--sha <commit>]` (cwd = project repo)
- **Outputs:** Writes only `<repo>/CODEMAP.md` (structure map, ≤50 files per directory, stable output); prints `CODEMAP: refreshed|unchanged|skipped (...)`. With `--sha`, refreshes only when that commit added, deleted or renamed files.
- **Errors:** none fatal — best-effort, always exit 0 (non-git dir, bad sha, non-regular target → `skipped`).
- **Idempotent:** ✅
- **Persona Gate:** Any
- **Telemetry:** None (best-effort helper of `/close_task`)
- **Script:** `.vault_link/.scripts/codemap_refresh.sh`
- *(Implemented by [[CODEMAP_Per_Project_Refresh_At_Close]]; registered via /graduate 2026-11-09. Called by `/close_task` Step 4.6; the planner reads CODEMAP.md first.)*

### `synthesize_run`
- **Inputs:** subcommand `week [--today YYYY-MM-DD]` | `plan --week YYYY-Www [--today YYYY-MM-DD]` | `report --week YYYY-Www [--unattended]` | `scope --session-id <id> [--head <sha>]`
- **Outputs:** stdout only (key=value lines, rendered log lines, `SCOPE: clean|...`); errors print `E<n>: ...` to stderr. Writes nothing.
- **Errors:** exit 1 = E1 blocker (Weekly_Synthesis or facts.jsonl missing, no session marker, python3 missing); exit 3 = E3 malformed input or inconsistent outputs, an unresolved `facts.jsonl.next`, a week that has not ended (`plan` only), or a usage error; exit 4 = E4 scope violation (`scope` only); exit 6 = `plan` only, both outputs already exist (already_synthesized).
- **Idempotent:** ✅ (read-only)
- **Persona Gate:** Any
- **Telemetry:** None (read-only helper of the `/synthesize` runbook)
- **Script:** `.vault_link/.scripts/synthesize_run.sh`
- *(Implemented by [[Scheduled weekly synthesize - runbook and unattended run]]; registered via /graduate 2026-11-27. Called by the `/synthesize` runbook `.scripts/runbooks/synthesize.md`. `--today` guard registered via /graduate 2026-11-27 by [[Synthesize - refuse an unfinished week]].)*

---

## Resolution Ladder Atoms (Orchestrator v2.1)

> Registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator. Built by [[Decision_Log_Atoms]], [[Goal_Based_Inner_Loops]], [[Council_Call_Atom]], [[Deferred_Status_And_Task_Rollback]], [[Attention_Queue_Human_Only_Rework]], [[Prune_Task_Branches_Atom]], [[Quick_Lane_Routing]] and [[Parallel_Solutions_Worktrees]]. They are the keepers of the [[System_Agents]] § 1.4 resolution ladder and quick lane and of the `/orchestrator_tick` housekeeping; the runbook wiring of the ladder is [[Resolution_Ladder_Wiring]]. Read-only atoms emit no telemetry (Composition Rule 4).

### `log_decision`
- **Inputs:** `--project <name>` `--task <[[Name]]|Name>` `--kind <decision|runbook|deferred|arbiter>` `--tier <pm|council|arbiter|breaker>` `--topic <text>` `--decision <text>` `--basis <text>` `--scope <task|project|global>` `--source-persona <name>` (all required; an empty value counts as missing)
- **Outputs:** Appends one line under `## Entries` of `04_Logs/Decisions/<project>.md` (`_global.md` for `--scope global`), seeding the file from `00_Templates/Decision_Log_Template.md` with an atomic no-clobber link: `- <ISO8601Z> | project: <p> | task: [[<t>]] | kind: <k> | tier: <t> | topic: <text> | decision: <text> | basis: <text> | scope: <s>`. One append write per line. Stdout `logged: 04_Logs/Decisions/<file> <line>`.
- **Errors:** E1 (exit 1) directory, seed or append failure; E3 (exit 3) missing, empty, invalid-enum or multi-line field, invalid project name (`A-Za-z0-9._-`, not starting with `_` or `.`), unknown flag, or an entry line over 1000 bytes; E4 (exit 4) persona.
- **Idempotent:** ❌ (append-only). **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`). **Telemetry:** MANDATORY.
- **Script:** `.vault_link/.scripts/log_decision.sh`
- *(Built by [[Decision_Log_Atoms]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `decision_lookup`
- **Inputs:** `--project <name>` `--query <text>`
- **Outputs:** At most 5 entry lines, newest first, whose text contains the query as a case-insensitive plain substring (no regex), from `04_Logs/Decisions/<project>.md` and then `_global.md`. Writes nothing.
- **Errors:** exit 1 no match (also when neither file exists); E3 (exit 3) missing, empty or unknown flag, or an invalid project name.
- **Idempotent:** ✅ (read-only). **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/decision_lookup.sh`
- *(Built by [[Decision_Log_Atoms]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `loop_counter`
- **Inputs:** `--task <name>` `--run-id <id>` `--loop <test_verifier|pm_decision|council|arbitration>` `--max <N>` `[--state-file <path>]`
- **Outputs:** Charges one unit against the budget of (run id, task, loop), kept in `04_Logs/Orchestrator/.loop_count.<run>.<task>.<loop>` under a mkdir lock. `--max N` grants N calls and the next call exits 3; every call persists the new count, a refused one too. Stdout `LOOP_COUNT=<n>` then `LOOP_MAX=<max>`. Callers: the `/execute_task` test loop (`test_verifier`, max 2), the § 1.4 caps (`pm_decision` 2, `council` 2) and `worktree_arbiter` (`arbitration` 1, with its own record file).
- **Errors:** exit 2 (E2) invalid args, unknown loop name, corrupt state, unwritable state dir, busy lock or write failure (nothing written); exit 3 cap spent.
- **Idempotent:** ❌ (each call charges). **Persona Gate:** any. **Telemetry:** none. Calls no other atom.
- **Script:** `.vault_link/.scripts/loop_counter.sh`
- *(Built by [[Goal_Based_Inner_Loops]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `council_call`
- **Inputs:** round 1 `--task <name> --round 1 --brief-file <json> --guard-dir <git work tree>`; round 2 `--task <name> --round 2 --conversation <id> --reply-file <json> --guard-dir <git work tree>`; optional `[--timeout <seconds>]` (default 300) and `[--source-persona <name>]`. Brief: a JSON object with exactly `goal`, `error_or_diff`, `prior_attempts`, `hypothesis`, `option_a`, `option_b`; reply: exactly `proposal`, `rationale`; non-blank strings, at most 3200 characters in total, never truncated.
- **Outputs:** Exit 0 prints `COUNCIL_VERDICT=` (round 1 AGREE or COUNTER, round 2 ACCEPT or REJECT), `COUNCIL_CONVERSATION=` (round 1 only, and only when an id is present) and `COUNCIL_JSON=`; exits 3-5 print `COUNCIL_REFUSED reason=<r>`, exits 6-9 `PEER_UNAVAILABLE reason=<r>`. The peer is the `council.peer` key of `Orchestrator_Config.yaml` (`COUNCIL_CONFIG` overrides the path); agy runs in print mode with `--sandbox` and slash commands disabled, in a throwaway workspace with a private TMPDIR.
- **Errors (exit codes):** 2 usage (no call, no telemetry); 3 brief or reply refused; 4 recursion, `TITAN_COUNCIL_DEPTH` is set (no telemetry); 5 another council for the same task is running (lock held for that one call); 6 not runnable (a tool or agy missing, `council.peer` empty, absent or invalid, config missing); 7 timeout; 8 bad peer response; 9 guard tripped: the workspace or `--guard-dir` changed, verdict void. Exit 6 or higher: continue without a council.
- **Side effects:** The peer is not proven read-only: the prompt asks for a text-only answer, and the post-call snapshot detects changes in the two directories; it neither prevents them nor sees writes elsewhere. Keeps no cap count; the per-task cap is the caller's (`loop_counter`).
- **Idempotent:** ❌ (each call spends peer quota). **Persona Gate:** none. **Telemetry:** MANDATORY, one row per call after argument parsing (`council_call_r<round>_<outcome>`).
- **Script:** `.vault_link/.scripts/council_call.sh`
- *(Built by [[Council_Call_Atom]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `dispatch_baseline`
- **Inputs:** `--run-id <id>` `--task <name|[[name]]>` `[--baseline-dir <path>]`, run from inside the task's code repo.
- **Outputs:** Write-once record `04_Logs/Orchestrator/Baselines/<run>/<task>.baseline`: repo toplevel, HEAD sha, every dirty, staged or untracked path and the paths ignored at dispatch. Stdout `BASELINE=`, `BASELINE_HEAD=`, `BASELINE_DIRTY=`, plus `NOTE: existing baseline kept` when the record already exists.
- **Errors:** exit 1 not a git work tree; 2 git status or write failure; 3 invalid args, unborn HEAD, an unsafe id, or a dirty path holding a newline or carriage return.
- **Idempotent:** ✅ (the first record is kept). **Persona Gate:** any. **Telemetry:** none.
- **Called by:** the Orchestrator dispatch of `/execute_task`, once per dispatch right after its Step 5.7 switch to the task's integration branch (wired by [[Resolution_Ladder_Wiring]]); the reference of § 1.4 T4 and T5.
- **Script:** `.vault_link/.scripts/dispatch_baseline.sh`
- *(Built by [[Deferred_Status_And_Task_Rollback]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `task_rollback`
- **Inputs:** `--task-path <path>` `--run-id <id>` `--source-persona <name>` `[--caller-role <role>]` `[--baseline-dir <path>]` `[--postmortem-dir <path>]`, run from inside the task's code repo.
- **Outputs:** Patch first: it refuses on any doubt, saves the task's full diff since its `dispatch_baseline` as one verified patch under `04_Logs/Postmortems/`, and only then restores the paths that were clean at dispatch (tracked: back to HEAD; created after dispatch: removed), each path named explicitly. Paths dirty, untracked or ignored at dispatch stay byte-identical. Stdout `ROLLBACK_PATCH=<path|none>`, `ROLLBACK_REVERTED=<n>`, `ROLLBACK_REMOVED=<n>`, then `KEPT:` and `SKIPPED:` lines; `ROLLBACK_PATCH=none` can come with `ROLLBACK_REMOVED` above 0.
- **Errors:** exit 1 task file missing or not a work tree; 2 a revert step failed after the patch was saved (names the path and the patch); 3 refusal, nothing changed (no valid baseline, HEAD moved, patch not written and verified); 4 persona or a worker-class `--caller-role`.
- **Side effects:** No stash, clean, reset or push.
- **Idempotent:** ✅ (a second run finds an empty scope). **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`). **Telemetry:** MANDATORY.
- **Called by:** § 1.4 T5 circuit breaker.
- **Script:** `.vault_link/.scripts/task_rollback.sh`
- *(Built by [[Deferred_Status_And_Task_Rollback]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `sweep_attention`
- **Inputs:** `--source-persona <name>` `[--queue-file <path>]`
- **Outputs:** Resolves, with one `resolve_attention` call per entry, every open entry whose task has no live copy and an archived copy with status done (`archived_done`), and every open `orphaned_lock` entry whose task is no longer in progress (`orphan_not_in_progress`); a live copy wins over an archived one. It never writes the queue itself, and it skips an ambiguous match and a name `resolve_attention` cannot round-trip. Stdout: one `swept` line per resolved entry and a final `sweep: resolved=<N> skipped=<K> failed=<F>`; skips and failures go to stderr.
- **Errors:** exit 0 success (also nothing to sweep and a missing queue file); 1 a `resolve_attention` call failed; 3 missing or unknown arg; 4 persona.
- **Side effects:** Shares no lock with `queue_attention` and `resolve_attention` yet ([[Attention_Queue_Shared_Lock]]): a concurrent writer can lose an update, so it is not run against the live queue while another session writes it. Calls `resolve_attention` (Composition Rule 1 second exception).
- **Idempotent:** ✅ **Persona Gate:** Executioner (source-persona arg + `persona_check.sh`). **Telemetry:** MANDATORY (each resolve call emits its own row too).
- **Script:** `.vault_link/.scripts/sweep_attention.sh`
- *(Built by [[Attention_Queue_Human_Only_Rework]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `prune_task_branches`
- **Inputs:** `--repo <path>` `[--dry-run]` `[--base <branch>]` (default base: `staging` when the repo has it, else the default branch)
- **Outputs:** Deletes local `orch/*` and `task/*` branches whose work is already on the base branch: the tip is an ancestor, or a squash landing carries the matching `Task-Commit` / `Task-Branch` trailer pair and the same tree. The deletion is a compare-and-swap on the verified tip. One line per local branch, `PRUNED`, `WOULD_PRUNE` or `KEPT` with the branch, the full tip sha and the reason; a pruned branch is restored with `git branch <name> <sha>`. Never deletes the base, the current branch, a branch checked out in any worktree, a symbolic ref, a branch outside the two prefixes or any remote ref; never pushes or fetches; never touches the worktree.
- **Errors:** exit 1 repo missing or not a work tree; 2 a deletion failed or stdout was not writable (the branch in hand is restored); 3 refusal (bad argument, bare repo, base not found, rebase or bisect in progress).
- **Idempotent:** ✅ **Persona Gate:** any. **Telemetry:** none.
- **Script:** `.vault_link/.scripts/prune_task_branches.sh`
- *(Built by [[Prune_Task_Branches_Atom]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `task_lane`
- **Inputs:** `--task-path <path> --get` | `--task-path <path> --lane <quick|chain> --source-persona Executioner`
- **Outputs:** `--get` prints `quick` or `chain` from the frontmatter `lane:` line only (a body `lane:` line and a `# lane:` comment are ignored; the value is stripped of whitespace, a trailing `# comment` and one pair of quotes). Exactly `quick` is quick; an absent field means `chain`; any other non-empty value prints `chain` plus a stderr WARN line. Set replaces the frontmatter `lane:` line or inserts `lane: <v>` before the closing `---`, atomically, and leaves exactly one `lane:` line.
- **Errors:** exit 1 task file missing or write failure (E1); 3 bad or missing args, or an invalid `--lane` value (file untouched); 4 persona.
- **Idempotent:** ✅ **Persona Gate:** Executioner on set; any for `--get`. **Telemetry:** MANDATORY on set (`set_task_lane`); none for `--get`.
- **Called by:** `/execute_task` Step 5.8 (get) and the quick-lane promotion (set `chain`).
- **Script:** `.vault_link/.scripts/task_lane.sh`
- *(Built by [[Quick_Lane_Routing]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `quick_lane_guard`
- **Inputs:** `snapshot --state <file> [--repo <dir>]` | `check --state <file> [--report <file>] [--max-files <n>] [--max-lines <n>]`
- **Outputs:** `snapshot` writes the state file atomically (the repo, `BASE` = HEAD sha, and one `PRE` line with its blob hash per path that was already dirty or untracked) and prints `QL_SNAPSHOT=`, `QL_MAX_FILES=`, `QL_MAX_LINES=`. `check` takes the changed set (the diff against `BASE`, covering committed, staged and unstaged changes, plus untracked files, minus snapshot paths whose content did not change), evaluates every rule (`empty`, `file_count`, `manifest`, `migration`, `schema`, `binary`, `size`, `path`; each failure prints `QL_REASON=<code>: <detail>`) and ends with `GUARD=pass` or `GUARD=fail`. On pass with `--report` it writes the quick-lane record atomically, with a Files touched list for `/close_task`; on fail it removes the report file. The script is the single production source of the quick-lane file and line limits.
- **Errors:** exit 0 guard pass (check) or snapshot written; 2 usage, state or git error (E2); 3 guard fail.
- **Idempotent:** ✅ (read-only on the repo; `snapshot` rewrites its state file). **Persona Gate:** any. **Telemetry:** none.
- **Called by:** `/execute_task` quick lane (the diff guard of § 1.4).
- **Script:** `.vault_link/.scripts/quick_lane_guard.sh`
- *(Built by [[Quick_Lane_Routing]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `worktree_arbiter`
- **Inputs:** `prepare --task-path <path> --run-id <id> --source-persona Executioner [--baseline <file>] [--worktree-base <dir>] [--setup-timeout <s>] [--config <file>] [--record-file <file>]`; `finish --task-path <path> --run-id <id> --source-persona Executioner [--worktree-base <dir>]`; `abort --task-path <path> (--run-id <id> | --all-runs) [--worktree-base <dir>]`; run from inside the project repo.
- **Outputs:**
  - `prepare` checks the preconditions: the `dispatch_baseline` record names this repo and HEAD equals its head, every dirty path is listed in it, and `task/<slug>` is absent or current. It then charges the task's single arbitration through `loop_counter` (record `04_Logs/Orchestrator/.arbitration_record.<task>`, keyed by task, never refunded), creates two worktrees on `arb/<run>/<slug>/a` and `/b` cut from the baseline head, outside the repo, the vault and sync-provider paths, and runs the worktree setup from the committed `CLAUDE.md` `## Build & run` section in each.
  - `finish` commits build leftovers, scores both options with `arbiter_score`, removes both worktrees, lands the winner on `task/<slug>` and deletes the arb branches.
  - `abort` is idempotent cleanup for one run or `--all-runs`.
  - Last marker: `ARB=ready|NO_WINNER|cap_spent|leftover` (prepare), `ARB=landed|NO_WINNER|land_refused` (finish), `ARB=aborted|nothing_to_abort` (abort).
- **Errors (exit codes):** 0 prepare ready, finish landed, abort done; 2 usage, git, IO or scorer error; 3 precondition refusal; 4 persona; 5 arbitration already recorded for this task; 6 NO_WINNER, nothing lands; 7 landing refused, winner branch kept; 129, 130 and 143 after cleanup.
- **Side effects:** Never pushes, fetches or moves the integration branch ref; cleanup never runs switch, checkout, reset or stash on the main checkout. Calls `loop_counter` and `arbiter_score` (Composition Rule 1 second exception).
- **Idempotent:** ❌ (prepare charges the arbitration; abort is idempotent). **Persona Gate:** Executioner for prepare and finish (source-persona arg + `persona_check.sh`); none for abort. **Telemetry:** one best-effort row per subcommand (`worktree_arbiter_<subcommand>`).
- **Called by:** § 1.4 T4.
- **Script:** `.vault_link/.scripts/worktree_arbiter.sh`
- *(Built by [[Parallel_Solutions_Worktrees]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

### `arbiter_score`
- **Inputs:** `--task-path <abs> --base <sha>` plus, for each of `a` and `b` exactly once, `--option <a|b> <worktree dir>` or `--failed <a|b> <reason>`; optional `[--spec-files <file>] [--gateway-runner <exe>] [--orchestrator-mode]`.
- **Outputs:** Runs the Verification Gateway (default runner: `run_gateway` inside each worktree) in each viable worktree, one after the other, and ranks: only a green gateway makes an option eligible, then fewer changed files outside the spec's Files touched list, then fewer diff lines (added plus deleted), and a tie goes to option A. Stdout exactly three lines: one `OPTION=<a|b> status=... reason=... gateway_exit=... out_of_spec=... diff_lines=... changed_files=... head=...` line per option, then `WINNER=<a|b>` or `NO_WINNER`.
- **Errors:** exit 0 a winner; 6 NO_WINNER; 2 (E2) usage error, a dir that is not its own git toplevel, a base that does not resolve, or an explicit `--gateway-runner` that is not executable.
- **Side effects:** Read-only on the repo and the vault apart from what the gateway runner does. Calls `run_gateway` (Composition Rule 1 second exception).
- **Idempotent:** depends on the gateway it runs. **Persona Gate:** none (the gateway runner has its own). **Telemetry:** none.
- **Called by:** `worktree_arbiter finish`.
- **Script:** `.vault_link/.scripts/arbiter_score.sh`
- *(Built by [[Parallel_Solutions_Worktrees]]; registered via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

---

## Tool Composition Rules

1. **No tool calls another tool — with two carve-outs.** Composition happens at the macro layer. **Exception:** `emit_telemetry.sh` is kernel telemetry infrastructure, not a peer atom; any write tool MAY call it solely to self-emit its mandatory telemetry record per Rule 3. **Second exception:** `publish` may call `queue_attention`, `panel_guard` and `run_gateway`, `drift_check` may call `queue_attention`, `sweep_attention` may call `resolve_attention`, `worktree_arbiter` may call `loop_counter` and `arbiter_score`, and `arbiter_score` may call `run_gateway`, because escalating, resolving, charging the arbitration cap and running the gateway are part of their single contract; each such call is declared in the caller's registry entry. No other tool→tool calls are allowed. If you find yourself wanting to compose atoms inside a script, lift the composition to the macro layer instead. Added 2026-05-28 by [[TiTan_Kit_Integration_Phase2]] to legitimize `write_task_section.sh` → `emit_telemetry.sh`; that first carve-out is **deliberately narrow** — for telemetry, `emit_telemetry.sh` is the only exempt callee. *(Amended via /graduate 2026-11-30 by [[Git flow F - fixes before publication of the epic branch model]]; approval delegated by operator.)* *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
2. **Tools must declare side effects** in this file. Hidden side effects are a kernel violation.
3. **All write tools must produce telemetry** via `emit_telemetry` (per Rule 1 carve-out, the one tool→tool call every write tool may make). *(Amended via /graduate 2026-11-30 by [[Git flow F - fixes before publication of the epic branch model]]; approval delegated by operator.)*
4. **Read tools never trigger telemetry** (would flood logs). **Exception:** subagent-invoking atoms (`invoke_*`) always emit telemetry, because LLM token cost is itself a side effect worth measuring even when the subagent is read-only.
5. **Persona-origin guard:** Atoms that accept a `source_persona` argument MUST verify it against the live session persona, not trust caller input. Mismatches are E4 (Permission Denied). This is the only way to prevent a subagent — which inherits the kernel's tool access but not its identity — from impersonating a privileged persona to reach gated vault writes.

---

## Telemetry Schema

```json
{
  "ts": "2026-05-04T10:30:00Z",
  "tool": "create_task",
  "macro": "new_task",
  "task": "Add_Multiply",
  "persona": "Executioner",
  "status": "success | error",
  "duration_ms": 124,
  "error_class": null,
  "args_hash": "sha1(args)"
}
```

`args_hash` is used instead of raw args to avoid leaking sensitive content into telemetry.

**Fields emitted by `emit_telemetry.sh` today:** `ts, macro, status, duration_ms, error_class, persona, task`. The `task` field (added [[TiTan_Kit_Integration_Phase3b]], 2026-05-28) carries the task identity for per-task attestation; it is `null` for macro-level records with no single task in scope. `tool` and `args_hash` are reserved (specced for future per-atom telemetry) and not yet emitted by the live script. Telemetry-write failures are recorded to `04_Logs/Telemetry/.write_failures.log` (best-effort sentinel); `emit_telemetry.sh` still exits 0 so it never blocks a macro.
