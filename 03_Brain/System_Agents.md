# AGENTS.md (LLM OS Engine)

## 1. Paths & Environment
- **Vault Location:** `./.vault_link/`
- **Tasks Directory:** `./.vault_link/02_Tasks/`
- **Logs Directory:** `./.vault_link/04_Logs/`
- **Kanban Board:** `./.vault_link/[[Project_Name]]_Board.md` (Located in the vault root; identify `[[Project_Name]]` via the local `AGENTS.md`)
**Project Discovery:** To identify the current project name, check the current working directory (CWD). Match the folder name to a corresponding file in `./.vault_link/01_Projects/`. If you are in `/Users/titane0/Programming/PWA_Courier`, the project name is `[[PWA_Courier]]`


### 1.1 Boot Protocol & Persona (CRITICAL)
- **Context Injection:** At handshake, follow [[Context_Injection_Protocol]] strictly. Pre-load kernel + role + latest log + project state BEFORE responding to first user instruction.
- **Active Persona:** [[Agent_Roles]] defines all personas (Executioner, Architect, Researcher, Synthesizer, Content Producer). Default = `Executioner`. Switch via `role=<Name>` in handshake.
- **Error Framework:** Every macro inherits [[Error_Recovery]]. On failure: classify (E1–E5), write report from `00_Templates/Error_Report_Template.md`, HALT. No silent failures.
- **Tool Atoms:** Macros compose tools from [[Tool_Registry]]. No inline shell logic in macro definitions.
- **Memory:** Synthesized facts live in `03_Brain/Weekly_Synthesis/`. See [[Memory_Schema]] for fact format and decay rules.
- **Observability:** Every macro emits a telemetry record via `emit_telemetry`. See [[Observability]].

### 1.2 Macro Execution Contract (CRITICAL)
Every macro execution MUST follow this lifecycle:

1. **Capture start timestamp** (epoch ms) before any work begins.
2. **Execute the macro steps.** On any failure, classify per [[Error_Recovery]] (E1–E5) and HALT.
3. **Emit telemetry** AS THE FINAL STEP, regardless of outcome:
   ```bash
   ./.vault_link/.scripts/emit_telemetry.sh <macro_name> <success|error> <duration_ms|auto> <error_class|null> <persona> [task]
   ```
   The helper script is best-effort — it never blocks or fails the macro. `auto` reads the start instant that `telemetry_start.sh <macro> [task]` wrote to a timer file at step 1, so the duration survives separate shell calls; `[task]` attributes the row to a task. *(Amended via /graduate 2026-11-09 by [[Kernel_Graduate_Chain_Consolidation]].)*

4. **Telemetry is mandatory.** A macro that completes without emitting telemetry violates the kernel contract. Treat omission as E2 Tool Failure.

5. **Confirm completion** to the user with: `"Macro <name> completed in <ms> ms. Telemetry emitted."`

Macros that don't write any vault state (e.g., `/trace`, `/refresh_context`) still emit telemetry — the data is useful for measuring read-only usage too.

### 1.3 Task Completion Gate (CRITICAL)
Agents MUST NOT mark a task as done, archive task files, or move Kanban status to `Done` without **explicit user approval** OR a fully-passed Verification Gateway that the user has reviewed and acknowledged.

- `/close_task` is a **user-triggered macro only.** The agent must NEVER call it autonomously after finishing implementation work.
- After completing task work, the agent MUST surface the Verification Gateway results and **HALT**, waiting for the user to explicitly trigger `/close_task`.
- Stating "Done." or "Task complete." in prose without running `/close_task` is NOT task completion — it is a kernel violation.
- This rule applies even when all success criteria appear to be met.
- **Session-end scan (graduated 2026-05-16):** At session end, scan the board for any In Progress tasks whose work is visible in the current session context. If the task is complete, surface it to the user and offer to run `/close_task` immediately — do not defer to a future session.
- **Commit instruction (graduated 2026-11-07):** a user-typed `/close_task` is the explicit instruction to commit the task's spec file list via `commit_task`. Every close, human or Orchestrator, follows the Git flow rules below; run ids, sessions, ticks and the harness never choose a branch. *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
- **Git flow (epic branches; operator-approved rules 2026-11-29, [[Epic - Git flow on epic branches]]).** This is the only place the rules are defined; other sections cite them as "§ 1.3 Git flow rule N".
  1. **Integration branch.** Every task integrates into exactly one branch: `epic/<epic-slug>` when the task names an epic; the base branch for an `epic: none` task in a project that has `staging`; its own `task/<slug>` for an `epic: none` task in a project without `staging`. Base branch means `staging` where it exists, otherwise the default branch.
  2. **Epic field is mandatory.** Every task file carries `epic: [[<epic task title>]]` (an open epic task of the same project) or the explicit `epic: none`. A missing or empty field is a refusal at `/new_task` and again before `/execute_task` spends any agent. Absence never means standalone.
  3. **Epic branch.** Created from the base-branch tip when the first task of the epic starts; it lives until the epic is published. It does not depend on run ids, sessions, ticks or the harness. The Orchestrator always takes the active task's integration branch as its base, never the branch of a previous run.
  4. **Task.** Work happens on a temporary `task/<slug>` cut from the tip of its integration branch (no worktree: one task in progress per project). On close (validator SHIP and gateway PASS) the task is squashed into one commit on the integration branch with the `Task-Branch` and `Task-Commit` trailers, the temporary branch is deleted, and the checkout is left on the integration branch and clean. Nothing is pushed. The rule is the same for a human `/close_task` and an Orchestrator close.
  5. **Projects without staging.** Tasks that name an epic still collect on the epic branch. Tasks that depend on each other must share an epic.
  6. **Drift.** At each tick the base branch is trial-merged in memory into the epic branch of the task being dispatched, without changing any file. No conflict: silence. A real conflict is queued once per base-branch tip (`drift_conflict`) and work on the epic continues; it is resolved at publication.
  7. **Publication** is its own explicit command (`/publish`) and never part of a tick. Epic mode, when every task of the epic is closed: merge the base branch into the epic branch (always a merge, never a rebase), run the full gateway, merge the epic branch into the base branch with a merge commit so the one-commit-per-task history survives; a staging project then pushes `staging` and keeps the single Release PR to the default branch current, a project without staging pushes the epic branch and opens or updates its PR to the default branch. Tail mode, for standalone commits waiting on local `staging`: gateway, push `staging`, update the Release PR. A red gateway gets one bounded repair round through the failure panel; a merge conflict gets one resolution attempt followed by the full gateway and the validator; anything else goes to the attention queue (`publish_gate`). The system never pushes or merges the default branch and never merges a PR.
  8. **Backup push.** A per-project flag, off by default. When on, the epic branch (never `staging`) is pushed after each task lands on it, never forced. It may be enabled only for a project whose committed configuration states that pushing a non-release branch starts no build, preview or deploy.
  9. **Cleanup and switching.** After publication the epic branch is deleted: in a staging project locally and on the remote if it was backed up; in a project without staging after its PR is merged. A published epic is never reopened: a later bug is a new task. Switching to a task of another integration branch requires a clean index and no untracked files outside the ignore rules.
  10. **Nothing stays outside a commit.** In a vault-aware project no change is left uncommitted in the working tree. The direct-change commands (`/quick`, `/bugfix`, `/feature`, `/feature-prd`) either run their work as a task through the quick lane or refuse and point to `/new_task`. The quick lane skips the spec and the reviewer but ends like any task: one commit on the integration branch and a log line. A bug in an unpublished epic is a task of that epic; a bug in published code and a production hotfix are `epic: none` tasks published through tail mode. In projects without a vault these commands work as before.
  *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
- **Orchestrator amendment (graduated 2026-07-07):** under Orchestrator runs this gate is *delegated, not removed* — see § 1.4 Close-gate delegation (validator **SHIP** + Verification Gateway **PASS** → auto-`/close_task`; a FIX or BLOCK verdict or a gateway FAIL goes to the § 1.4 resolution ladder (see its Transition), and a commit or integration refusal is queued as `close_gate`). Outside Orchestrator runs, § 1.3 stands unchanged. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

### 1.4 Orchestrator Gate Delegations (CRITICAL)
These delegations apply **only to runs under the Orchestrator persona** ([[Agent_Roles]]). Interactive, human-driven macros are unchanged — every gate below stays a checkpoint; what changes is who mans it first. Each names a **keeper** and an **escalation path**; for the spec gate, the close gate and a failed build that path is the resolution ladder below (see Transition), which reaches the human only through a `human_only` entry in the [[Needs_Attention]] queue (via `queue_attention`). Ratified via /graduate 2026-06-15 Phase B, per [[Orchestrator_PRD_v2]] § 8. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

- **Execution-approval delegation (§ 8.1):** for Orchestrator-*created* tasks, the `/new_task` step-7 HALT is delegated to keeper = the run's SCOPE allowlist + intake routing rules. Escalation: any uniqueness or board anomaly → `queue_attention` and skip. **Human-created tasks keep the step-7 HALT unchanged.**
- **Spec-gate delegation (§ 8.2):** the `/execute_task` step-8 human "approved" keyword is delegated to keeper = a deterministic rubric (every acceptance criterion mapped to a spec section, file-change list present, zero open questions) **plus** an adversarial **PM-reviewer subagent** in review mode with **flag-only** authority (verdict APPROVE | FLAG — it can reject a rubric-pass, never rescue a rubric-fail). Escalation: a rubric fail, or a reviewer flag still open after the revision rounds of `/orchestrator_tick` step 6 → the resolution ladder below (see Transition). Its T2 rung, the **PM Decider**, is the same `pm-reviewer` agent in decide mode (a brief with exactly one `Mode: decide` line), always a fresh instance, never the one that reviewed the spec. It returns one verdict from the closed set PROCEED | SIMPLIFY | CUT | SPLIT | RESPEC | FORK | DEFER | HUMAN(H1-H4) with a basis line that cites a PRD, passport or DoD line. It never passes a rubric-failed spec (there only RESPEC, SIMPLIFY, CUT, SPLIT, DEFER or HUMAN apply, and the amended spec re-passes the rubric and the review before build), never edits the gateway command, tests or `03_Brain/`, turns every cut item into a follow-up task, answers a product change with no citable basis with HUMAN(H3), splits off the part agents can do before a HUMAN(H4), and applies the § 1.6 dependency rule. It writes its record only to the task's PM Decision section (`write_task_section --section pm_decision`); the coordinator logs the decision (`log_decision`) and mints CUT and SPLIT follow-ups (`create_task`). *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Close-gate delegation (§ 8.3):** kernel § 1.3 ("`/close_task` is user-triggered only") is amended for Orchestrator runs: keeper = validator **SHIP** AND Verification Gateway **PASS** → auto-`/close_task`. Escalation: any FIX or BLOCK verdict or a gateway FAIL → the resolution ladder below (see Transition). The Orchestrator close lands the task exactly as a human close does (§ 1.3 Git flow rule 4). A commit refusal or failure, or a non-zero local integration check → `queue_attention` (`close_gate`) and the task stays `in_progress`. *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)* **Quick lane** ([[Quick_Lane_Routing]]): a task whose `lane` field (`task_lane`) is `quick` runs one builder, the diff guard (`quick_lane_guard`) and the Verification Gateway, with no planner, reviewer, test-verifier or validator; its close keeper is a diff guard pass AND Verification Gateway **PASS**, and the Orchestrator auto-closes it only when `Orchestrator_Config.yaml` sets `quick_lane_close: true`. A diff-guard trip or a failing gateway judge before the recorded gateway run promotes the task to the full chain in the same invocation, with no queue entry and no ladder rung spent; a failing recorded gateway run, or `quick_lane_close` not `true`, is queued as `close_gate` (see Transition). *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)* **Outside Orchestrator runs, § 1.3 stands unchanged.**
- **Blocker-resolution delegation (resolution ladder, [[Orchestrator_PRD_v2]] § 4.3):** once wired (Transition below), a blocked task is never blind-retried and never parked in the queue. Inputs: a rubric fail or an open reviewer flag (spec gate), a validator FIX or BLOCK or a gateway FAIL (close gate), a build or test failure the inner loop cannot resolve, an exhausted test loop (E5) and no-progress. The host project's lock holder is not an input: `/orchestrator_tick` step 4 routes it, and only a failure of a resumed task enters the ladder. The rungs run one at a time, each with its keeper: **rung 0 Human-Only check** (the § 1.6 triggers): a blocker that needs H1-H4 gets one `human_only` queue entry naming the trigger (`queue_attention --state human_only --trigger <H1-H4>`) and the task goes to T5; **T1 decision lookup** (`decision_lookup`): a prior decision on the same blocker in decision memory is reused and the reuse is logged, no match goes to T2; **T2 PM Decider** (`pm-reviewer` decide mode, see Spec-gate delegation): FORK goes to T3, DEFER to T5, HUMAN to rung 0; **T3 council** (`failure-panel` with one peer of another engine per § 1.5, through `council_call`, at most two rounds): agreement applies the option, a round-2 reject (ARBITRATE) goes to T4; **T4 worktree arbiter** (`worktree_arbiter`, scored by `arbiter_score`, at most once per task): the two options are built in two git worktrees cut from the task's dispatch baseline and the gateway runs in each, only a green option can win, two green options are ranked by fewer changed files outside the spec's Files touched list, then by the smaller diff, then option A, no green option goes to T5, and the winner lands on `task/<slug>` while both worktrees are removed; **T5 circuit breaker**: `task_rollback` saves the task's diff since its `dispatch_baseline` as a patch under `04_Logs/Postmortems/` and then reverts it, `set_task_status` moves the task from `in_progress` to `deferred` and `update_kanban` moves its card to a `Deferred` column, one decision-memory line records the rung reached and the reason, the run digest gets a line, and the run continues with the next task. A `deferred` task is never fetched and goes back to `todo` only by a human board move. Every rung that decides logs one line to decision memory (`04_Logs/Decisions/<project>.md`, through `log_decision`). Caps per task and run, counted on disk by `loop_counter`: `pm_decision` 2, `council` 2, `arbitration` 1. An exhausted cap defers the task and never stops the run. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- **Transition (until [[Resolution_Ladder_Wiring]] lands):** `/execute_task` and `/orchestrator_tick` keep today's queue escalation (`spec_gate`, `close_gate`, `no_progress`, `orphaned_lock`, `panel_escalate`, `retries_exhausted`), record no dispatch baseline and run no housekeeping; the resolution ladder, § 1.6 and the matching § 7 steps are ratified here and take effect in the command text when that wiring task lands. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

### 1.5 Cross-Harness Model Routing (CRITICAL)

Map subagents by role class, not by model name, in every harness (Claude Code, OpenCode, Antigravity and others). Gate-class roles (spec-writer, planner, pm-reviewer, validator, failure-panel, test-verifier) always run on an explicit gate class binding and never use inherit: an unset model counts as inherit, and the harness's built-in generic agents never stand in for a gate role. **Exception:** `test-verifier` runs on the explicit tier of its own agent definition, which need not be the gate class tier; it still never uses inherit, and that binding counts as its gate binding for the checks below. *(Amended via /graduate 2026-11-30 by [[Git flow F - fixes before publication of the epic branch model]]; approval delegated by operator.)* Worker-class roles (researcher, story-writer, builder, backend-builder, frontend-builder) run on the worker class binding; they may inherit, and the Orchestrator may choose any available model for them, but it never chooses a gate class model. A class binding is the harness's tier alias where one exists; otherwise it is the operator's per-role agent definition in the operator's harness config (on OpenCode, a provider/model string), never in the kit or the vault, and kit agent files may carry a tier alias but never a provider/model string. On harnesses whose subagent tool caps tiers below frontier models (Antigravity), an operator-configured one-shot swarm route that loads the kit role prompt (`agents/<role>.md`), enforces pre/post workspace snapshot checks on non-editing roles, terminates the worker immediately on completion, and retains a non-`inherit` scoped tier fallback satisfies the explicit gate-class binding and may also serve worker quota spillover. When multi-pool quotas permit, prefer routing review and judgment gates (`pm-reviewer`, `validator`, `failure-panel`) to a different model family than `builder`. Before the chain starts the coordinator checks every role it will spawn; a missing agent definition or a missing gate class binding is E1 naming the role, and under the Orchestrator it goes to queue_attention and the task is skipped. The operator places the coordinator on the cheapest model that reliably follows the command runbook. A general cheaper-model instruction never applies to gate-class roles; downgrading one requires explicit confirmation naming the role. The run report states, for each subagent, the requested class and the model identifier the harness reports, or unverified.

*(Registered via /graduate 2026-11-07 by [[Cross_Harness_Model_Routing_Rule]]. `planner` / `builder` classes added via /graduate 2026-11-08 by [[Chain_Consolidation_Planner_Context_Pack]]. Hybrid swarm routes and cross-family judge preference added via /graduate 2026-11-25 by [[Antigravity_Hybrid_Swarm_And_Quota_Routing]].)*

**Council peer (T3 of § 1.4).** The operator binds the peer; the Orchestrator never picks one. It is the model id in the `council.peer` key of `Orchestrator_Config.yaml` (a non-Claude model that `agy models` lists; the value `default` uses the agy default model). An empty or absent key means no council: `council_call` exits 6 (PEER_UNAVAILABLE) and the failure panel's own verdict stands. The cross-engine peer call is the shipped atom `council_call` (agy print mode with `--sandbox` and slash commands disabled, in a throwaway workspace with a private temp dir), run by the failure panel or relayed by the coordinator; `claude -p` stays forbidden. Antigravity-hosted projects leave `council.peer` empty; the swarm-route rule for gate roles above is unchanged. The peer is not proven read-only: it is told to answer in text only, with no tools, commands or file writes, and a post-call snapshot of its workspace and of the guard directory voids a changed answer (exit 9), which the failure panel turns into DEFER. Anti-recursion: `council_call` exports `TITAN_COUNCIL_DEPTH` to the peer and refuses to run when it is already set (exit 4), the peer is told it may not call another CLI, agent or model, and a per-task lock refuses a second concurrent council on the same task (exit 5); the lock is held for one call only, and the per-task cap of 2 councils is counted by the caller (`loop_counter`). A brief holds at most 3200 characters and is refused, never truncated (exit 3). *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

### 1.6 Responsibility Matrix (CRITICAL)

Applies only to Orchestrator runs, like § 1.4; interactive runs keep every human gate. Per [[Orchestrator_PRD_v2]] § 14.

- **Autonomous zone:** the loop decides and logs to decision memory: spec content, scope cuts and splits within the DoD, retries, approach choice, rollback and deferral, test additions, free dependencies, housekeeping.
- **Human-Only triggers** (rung 0 of the § 1.4 ladder; one `human_only` queue entry naming the trigger):
  - **H1 spend:** any money beyond the run BUDGET, paid dependencies, paid APIs or plans.
  - **H2 irreversible external action:** pushing or merging the default branch, publishing, sending messages or email, deploys, deleting remote data.
  - **H3 business pivot:** changing a project mission, passport, audience, pricing or a DoD item's intent; a product change with no citable basis.
  - **H4 owner hands or credentials:** logins, 2FA, secrets, account creation, physical devices; the part agents can do is split off first.
- When an autonomous-zone item also matches H1-H4, Human-Only wins.
- **Dependency rule:** a new free dependency under an MIT, Apache or BSD license is decided by the PM Decider and logged with name, version and license. A project-level dependency or bundle restriction (in its passport, `CLAUDE.md` or `AGENTS.md`) wins over that default: such a dependency, or one under any other license, is DEFER or HUMAN. A paid dependency is H1.

*(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

## 2. Vault Security Protocol (CRITICAL)
- **READ-ONLY:** You have strictly read-only access to `./.vault_link/01_Projects/` (Project Passports) and `./.vault_link/03_Brain/` (Architecture Rules). Do NOT modify files in these directories during standard coding sessions.
- **`03_Brain/` carve-out (metric):** the Synthesizer writes `03_Brain/Weekly_Synthesis/` by design (`/synthesize`), and the Architect edits `03_Brain/` via `/graduate` with per-change user approval. The Vault-Security metric is therefore "**no `03_Brain/` mutations outside the Synthesizer synthesis carve-out and approved `/graduate` edits**" — NOT "never writes `03_Brain/`." (Reworded via /graduate 2026-06-15 Phase B, resolving the v1 self-contradiction.)
- **READ/WRITE:** You may read and write to `./.vault_link/02_Tasks/`, `./.vault_link/04_Logs/`, - and the current project's board (e.g., `[[nearest-address-codes_Board]]`).
- **Human-in-the-Loop:** For any macro that creates a new state (tasks, threads, or files), you MUST halt after creation and await user verification before proceeding to execution.

## 3. Anti-Token-Waste Rules
- **DO NOT** use `glob` or `find` on the vault. 
- **DO** use `ls ./.vault_link/02_Tasks/<Project>/` for one project's tasks, or `ls ./.vault_link/02_Tasks/*/` to see all projects. Tasks live in per-project subfolders matching `01_Projects/<Project>.md` basenames.
- **Session Start:** Always read the latest log file in `04_Logs/` before taking action to restore context.

## 4. Kanban Management
- When changing a task status, you MUST move the task link `[[Task_Name]]` from its current header to the new one in the task's project board (`<Project>_Board.md`, e.g. `TiTan_LLM_OS_Board.md`).
- The status in the task's individual file YAML MUST match its column in the Kanban Board.

## 5. 🔗 Wiki-Links Protocol (Context Traversal)
- If you encounter a term wrapped in double brackets (e.g., `[[Architecture_Rules]]` or `[[PWA_Courier]]`) inside any `.md` file, you MUST treat it as a direct reference.
- Locate that exact `.md` file within the vault and read its contents to gain the required context BEFORE writing code or planning.

## 6. Wiki-Links Mandate (CRITICAL)
All internal file references within the vault MUST use the Obsidian Wiki-Links format `[[filename]]` or `[[filename|Display Text]]`. This ensures semantic linking and cross-compatibility with Obsidian's graph visualization.

## System Documentation Sync (CRITICAL)
Whenever a new `/macro` command is added to this `System_Agents.md` file, you MUST automatically open `./.vault_link/Welcome.md` and append the new command and its description to the appropriate category. The `Welcome.md` file must always perfectly reflect the active macros in the OS.

## 7. MACRO COMMANDS (System Aliases)
Constantly monitor the user's prompt for the following `/` commands. If triggered, HALT normal coding operations and execute the corresponding protocol step-by-step:

> **Macro runbooks (any harness).** When the harness has an executable runbook for a macro (Claude Code: `.claude/commands/<name>.md` in the project or `~/.claude/commands/`, invoked as a skill; OpenCode: `<opencode config dir>/command/<name>.md`, default `~/.config/opencode/command/`, generated by `install.sh setup-opencode`), run the macro from that runbook, including when it is requested in free text: compose the arguments from the request, run one full pass per task, and never reconstruct it from the § 7 summary or the `.scripts/` sources. When the current harness has no runbook for the macro, the § 7 entry below is the protocol.

> **Universal Error Contract:** Every macro below inherits [[Error_Recovery]]. On any step failure: classify (E1–E5), write a report to `04_Logs/Errors/` using `00_Templates/Error_Report_Template.md`, and HALT. No silent failures. Three macros below include explicit `on_error:` lines as exemplars — all others follow the same contract via § 1.2.

### `/close_task [Task_Name]`
1. **Identify:** Read the task's `project:` YAML field to resolve `<Project>`. If ambiguous, `Invoke: scan_inbox()` is not applicable — use `find ./.vault_link/02_Tasks -name '[Task_Name].md'` as a one-time lookup only.
2. **Extract:** Pull technical facts from current session context (code changes, decisions, blockers resolved).
2.5. **Commit:** `Invoke: commit_task(task_path, source_persona=Executioner[, run_id])` — stages only the spec's `### Files touched` entries inside the project's code repo and lands them as one commit on the task's integration branch (§ 1.3 Git flow rules 1 and 4); `run_id` only labels the commit. After a commit onto an `epic/` branch, `Invoke: publish(mode=backup, task_path)` runs (§ 1.3 Git flow rule 8); its failure is recorded in the summary and never fails the close. Runs before Populate so a refusal leaves the task untouched and `in_progress`. *(graduated 2026-11-07)* *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
2.6. **Integrate (staging projects only):** `Invoke: integrate_task(task_path, source_persona=Executioner[, allow_missing_branch])` — after Commit and the CODEMAP refresh, before Populate, for every close in a staging project: a local, idempotent check that reports the task Commit already landed, or lands a leftover task branch; it never pushes. `allow_missing_branch` is passed only when Commit made no commit (`COMMIT_SHA=none`). Non-zero → the task stays `in_progress`. *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
3. **Populate:** `Invoke: populate_summary(task_path, {technical_meat, deviations, debt, proof})`
4. **Status flip:** `Invoke: set_task_status(task_path=02_Tasks/<Project>/[Task_Name].md, from_status=in_progress, to_status=done)`. MUST run BEFORE Archive so it targets the live `02_Tasks/` path (the same `task_path` used by Populate) and the file is already `status: done` when it is moved — keeping YAML and Kanban column consistent per § 4.
5. **Archive:** `Invoke: archive_file(source=02_Tasks/<Project>/[Task_Name].md, dest=99_Archive/Tasks/2026/<Project>/[Task_Name].md)`
6. **Kanban:** `Invoke: update_kanban(board_path=<Project>_Board.md, task_link=[[Task_Name]], from_column=current, to_column=Done)`
7. **Log:** `Invoke: append_log(date=today, entry="✅ [[Task_Name]] completed: <1-line summary>.")`
8. **Telemetry:** `Invoke: emit_telemetry(macro=close_task, status=success|error, duration_ms, error_class, persona)`

**On error:** E1 if task file or archive parent directory missing (do NOT auto-create); E2 if file move fails (retry once, then halt with exact error); E3 if the Status-flip step finds YAML status != `in_progress` (task was never started or is in an unexpected state — halt, do not force the flip), OR if task YAML status contradicts Kanban column position (halt, surface 3-option reconciliation menu); E2 if `commit_task` git operations fail; E3 if `commit_task` refuses a precondition — either way the task stays `in_progress`; any `integrate_task` failure likewise leaves the task `in_progress`; an E2 at a landing step (from either atom) is finished by re-running `/close_task`, E1, E3 and E4 are fixed first. *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*

### `/graduate`
1. **Outcome**: A proposal for a new "Core Principle" or "Architecture Rule" is generated based on successful patterns from the last 7 days.
2. **Verification**: The proposal identifies validated architectural solutions, recurring bug fixes, or stable technical patterns.
3. **Human-in-Loop**: Agent outputs proposal and halts, awaiting explicit "Approve" from user.
4. **Execution**: Upon approval, the new rule is appended perfectly formatted to the relevant file in `./.vault_link/03_Brain/`.

### `/trace [topic/filename]`
1. **Scope:** Search across the following directories in order: - `./.vault_link/01_Projects/` (Current status). -`./.vault_link/03_Brain/` (Evolution of rules). - `./.vault_link/04_Logs/` (Historical decisions). -`./.vault_link/99_Archive/Tasks/` (Detailed task history). 
2. **Output:** Provide a chronological evolution of the [topic], citing specific files and dates.

### `/archive_done`
1. **Identify:** Recursively scan `./.vault_link/02_Tasks/*/*.md` (one level deep into project subfolders) for all `.md` files where YAML frontmatter contains `status: done` or `status: completed`.
2. **Move:** For each match, preserve the project subfolder — relocate `02_Tasks/<Project>/<File>.md` → `99_Archive/Tasks/2026/<Project>/<File>.md`. Run `mkdir -p` on the archive subfolder if needed.
3. **Cleanup:** Review each affected project's board (`./.vault_link/<Project>_Board.md`). If a link to an archived task remains in the 'Done' column, keep it but ensure the link remains valid or append an "(Archived)" suffix to the display text if necessary.
4. **Report:** Output a list of all moved tasks and confirm the new location.

### `/new_task [Title] for [[Project]] epic [[<Epic>]] | epic none`
1. **Auto-Identify:** Resolve `{{PROJECT}}` from `AGENTS.md` header or CWD folder name.
2. **Find Board:** Locate `./.vault_link/{{PROJECT}}_Board.md`.
3. **Source Template:** Read `00_Templates/Task_Template.md`.
4a. **Uniqueness Guard:** Run `find ./.vault_link/02_Tasks ./.vault_link/99_Archive/Tasks -name '[Title].md' 2>/dev/null`. If any match → refuse with E3 (basename collision; wiki-links require uniqueness).
4b. **Create:** `Invoke: create_task(title=[Title], project={{PROJECT}}, priority=medium, epic=<epic task title|none>)` — the epic argument is mandatory (§ 1.3 Git flow rule 2): without it the macro halts with E3 before any step and never defaults to `none`. *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
4c. **Contract:** Author the header contract through the guarded writer — never an inline `.md` edit (harness-blocked). `create_task` (4b) seeds `§ Declarative Objective` via `--objective`; author `§ Definition of Done` and `§ Verification Gateway` with `Invoke: author_contract(task_path, section=dod|gateway, content=<criteria | test-command + protocol>, source_persona=Executioner)` (multi-line content via a `--content-file`/mktemp). **Content source + non-blocking rule:** an interactive caller supplies the DoD and test command (ask once if absent); the Orchestrator uses the `00_Inbox` body and, if a section is unspecified, leaves the placeholder rather than blocking — `/execute_task` step 5.5 then escalates the unfilled contract via `queue_attention`. *(graduated 2026-06-17)*
5. **Kanban:** `Invoke: update_kanban(board_path={{PROJECT}}_Board.md, task_link=[[Title]], from_column=none, to_column=Todo)` — `from_column=none` is the insertion mode implemented in `update_kanban.sh` (synthesizes `- [ ] [[Title]]` at the top of Todo; no manual board edit). *(graduated 2026-06-07)*
6. **Confirm:** Output `"Task [Title] created and added to [[{{PROJECT}}_Board]]."`
7. **HALT:** You MUST stop here. Do NOT proceed to implementation. Wait for the user to provide "Execution Approval".
8. **Gate:** Attempting to solve the problem instead of documenting it is a kernel violation (§ 1.3). Stay in the vault.
9. **Telemetry:** `Invoke: emit_telemetry(macro=new_task, status=success|error, duration_ms, error_class, persona)`

**On error:** E3 if uniqueness guard fires (task name collision — refuse, do NOT create with suffix); E1 if project board file missing (halt, ask user to run `/new_project` first); E3 if the epic argument is missing or names no open epic task (`type: epic`) of the project.

### `/execute_task [[Task_Name]] [--refresh]`
1. **Persona Gate + start_ts:** Executioner only (E4 otherwise). Capture epoch ms.
2. **Vault-mode guard:** Verify project root has `.vault_link/`. If not, refuse with E1: *"`/execute_task` requires a vault-aware project. Use `/feature`, `/bugfix`, or `/quick` from the kit instead."*
3. **Identify:** Resolve `[[Task_Name]]` → `./.vault_link/02_Tasks/<Project>/[Task_Name].md`. On miss → E1.
4. **Status guard:** Task YAML `status:` must be `todo` or `in_progress` (resuming). Any other value → E3.
5. **In-Progress lock:** Scan `./.vault_link/02_Tasks/<Project>/*.md` YAML `status:` fields. If any OTHER **non-epic** task in the project has `status: in_progress` → E3: *"Project <Project> already has [[OtherTask]] In Progress. Complete or pause it before starting [[Task_Name]]."* Lock is per-project, enforced cooperatively via YAML. **Epics (`type: epic`) are exempt** — an umbrella epic legitimately stays `in_progress` across many child tasks, so it neither counts toward nor trips the single-in-progress limit. Two concurrent *non-epic* `in_progress` tasks still trip the lock.
5.5. **Contract guard:** `Invoke: task_contract_check(task_path)`. If it exits 3 — `§ Declarative Objective`, `§ Definition of Done`, or `§ Verification Gateway` is still a `Task_Template` placeholder — HALT with E3 (under an Orchestrator run, `queue_attention` `spec_gate` reason "contract unfilled" and skip instead). The header is the subagents' brief and the gateway command; this stops the researcher/spec-writer, the validator (audits the DoD), and the Verification Gateway (step 12) from running against a hollow contract. *(Added /graduate 2026-06-17 by [[Task_Contract_Population_And_Guard]].)*
5.7. **Integration branch:** `Invoke: epic_switch_check(task_path)`; `SWITCH=needed` → switch to `SWITCH_TARGET`; a refusal (E3) halts with its one-line remedy (under an Orchestrator run, `queue_attention` `close_gate` and skip). (§ 1.3 Git flow rules 3 and 9.) *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
5.8. **Lane:** `task_lane` reads the task's `lane` frontmatter field ([[Quick_Lane_Routing]]); an absent field or any value other than `quick` means the full chain. `quick` skips the planner, the spec gate, the test-verifier and the validator (Steps 6, 8, 10 and 11): one builder makes the change, then the diff guard (`quick_lane_guard`) and the Verification Gateway run. A diff-guard trip or a failing gateway judge before the recorded run promotes the task to the full chain in the same invocation (`task_lane` sets `chain`). Interactively the quick lane still halts for build authorization and for `/close_task`; the Orchestrator close of a quick-lane task follows § 1.4. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
6. **Planner phase (research + spec + context pack):** `Invoke: invoke_planner(task_path, refresh=<flag>)`. One planner pass reads the task, the project passport and cached `## Research Notes` (unless `--refresh`), and persists `## Spec` itself via `write_task_section --content-file -`; the spec carries a Responsibility map, a Context pack (CODEMAP.md first when it exists), a Files touched list and a `Build split` line. The coordinator only checks presence with `grep_section`.
7. **Board + status:**
   - `Invoke: update_kanban(board=<Project>_Board.md, task_link=[[Task_Name]], from_column=Todo, to_column="In Progress")` (idempotent if already there)
   - Update task YAML `status: in_progress` (must match column per § 4)
8. **HALT for spec gate.** Surface the spec to user. Wait for "approved" keyword OR spec corrections. On corrections: re-run step 6 with the user's notes appended to the planner brief (resume the same planner when possible). Loop until approved.
9. **Build phase:**
   - `Invoke: invoke_builders(task_path, spec=<approved_spec>)` — one `builder` for the whole slice by default; `backend-builder` then `frontend-builder` only when the spec says `Build split: backend-frontend`.
   - (Builders modify repo source code. Source-code gate must be UNLOCKED, else E4.)
   - Under `/execute_task`, builder, test-verifier and validator run only targeted tests (tests for the files changed plus the task gateway in its skip mode); the full kit and vault suites run once, at the Verification Gateway (step 12).
10. **Test phase (loop):**
    - `Invoke: invoke_test_verifier(task_path, story=<acceptance_criteria_from_task>)`
    - The test-verifier's `run_result` is advisory; the gateway judge alone decides. Each iteration runs the task gateway through `run_gateway` and routes on `TL=`: `TL=PASS` → continue; `TL=FIX` → the gateway tail and the verifier's bug list go to a fix builder (under a split, the builder owning the failing files), then step 10 again; `TL=E5` → E5: *"Test-loop convergence failure. Halt for manual review."* The failure budget lives on disk (`loop_counter`, loop `test_verifier`, `--max 2`: two fix cycles), so the third failing gateway result is E5. Under an Orchestrator run E5 does not halt: the caller routes it as a § 1.4 ladder input. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
11. **Validation phase:**
    - `Invoke: invoke_validator(task_path)`
    - `Invoke: write_task_section(task_path, section=validator_report, content=<verdict>, source_persona=Executioner)`
12. **Verification Gateway:** Run the test command listed in the task's `## 🧪 Verification Gateway` section. Capture stdout + exit code.
    - `Invoke: write_task_section(task_path, section=verification_output, content=<command + stdout + exit_code>, source_persona=Executioner)`
13. **HALT for close gate.** Surface validator verdict + verification output. Do NOT auto-close (§ 1.3). Tell user: *"Phase complete. Verdict: <SHIP|FIX|BLOCK>. Verification: <PASS|FAIL>. Ready for `/close_task [[Task_Name]]` when you've reviewed."*
14. **Telemetry:** `Invoke: emit_telemetry(macro=execute_task, status=success|error, duration_ms, error_class, persona=Executioner)`
15. **Confirm:** `"Macro execute_task completed in <ms> ms. Telemetry emitted. Awaiting /close_task."`

**On error:**
- E1 if vault missing, task missing, or any phase's pre-conditions fail (e.g. `## Spec` empty when builders try to run)
- E3 if task status invalid, In-Progress lock fires, or a `## Section` is already populated and `overwrite` was not passed
- E4 if persona ≠ Executioner OR source-code gate is locked at the build phase
- E5 if test loop fails to converge after 3 iterations

**Hard constraints:**
- Vault writes happen ONLY through `write_task_section` and `update_kanban`. Planner, researcher, spec-writer, validator and pm-reviewer (decide mode only, section `pm_decision`) subagents persist their own task section by calling `write_task_section` directly (Bash scoped by hook to that atom, the briefed task file and the role's own section) and return a ≤3-line status; the coordinator verifies it with `grep_section`. Test-verifier and builders never write the vault; test-verifier returns only its `run_result` status. No subagent writes the vault by any other path. *(Amended via /graduate 2026-11-08 by [[Thin_Orchestrator_Subagent_Self_Write]]; test-verifier and hook scope corrected 2026-11-09 by [[Kernel_Graduate_Chain_Consolidation]].)* *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
- One `status: in_progress` task per project. The lock is the only thing preventing two parallel `/execute_task` runs from racing on the board.
- Researcher cache is the task .md itself, not an out-of-band cache. Single source of truth.

### `/orchestrator_tick`
Registered via /graduate 2026-06-15 Phase C ([[Orchestrator_PRD_v2]] §4; built by [[Orchestrator_C1_Run_Loop_And_Dispatch]]). One iteration of the autonomous outer loop — processes exactly ONE task and exits. Driven by the `/loop` host (`/loop 30m /orchestrator_tick`), subscription-billed; host-swappable to a subscription Routine; **`claude -p` / any API-credit host is forbidden**. **Persona is host-dependent:** **Executioner** under `/loop` (one session can't switch persona per tick, `/execute_task` writes source code — which the Orchestrator persona may not — and the loop atoms are Executioner-gated, so one Executioner session does dispatch + build), or **Orchestrator** under a fresh-session Routine (dispatch-only, spawns separate Executioner ticks). Each tick re-reads disk — it never relies on conversation context (the `/loop` session accumulates; the vault's anchor files are the truth).

1. **Boot + run id;** read `Orchestrator_Config.yaml` (SCOPE, MAX_TASKS, BUDGET, dispatch, `degraded_spec_gate`). *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)*
2. **Ownership / stale-lock (§6):** no `orphaned_lock` entries for scope projects other than the host project: `stale_lock_scan --host-project <host>` prints nothing for them, and each project's own tick routes its own lock holder. The host project's lock holder is routed at step 4; a lock is never force-flipped. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
3. **STOP (§3):** MAX_TASKS / budget → `run_digest` a stop line + exit. No-progress is a § 1.4 ladder input that defers the task; it never stops the run. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
4. **Lock-holder routing, then fetch (§4.1):** `stale_lock_scan --route` first: `free` → fetch; `resume` → dispatch the holder instead of fetching; `human` (unstamped) / `escalated` (open non-orphaned_lock entry) → `run_digest` a stop line naming the blocker + exit. Then `fetch_next_task` for the host repo's own project only (`AGENTS.md` Identity, the same resolution `/execute_task` Step 3 uses), and only if that project is in SCOPE; none eligible → idle + exit. *(Amended /graduate 2026-10-30: a tick dispatches into the repo it runs in, so fetching another scope project's task builds in the wrong repo — the 2026-06-26 no_progress incident.)*
5. **Once-per-run guard** (`panel_guard --state-file .dispatched.<run_id>`; a repeat dispatch is a `no_progress` input to the § 1.4 resolution ladder), **stamp** ownership (`task_owner`; re-stamps an adopted task to this run), run the **drift check** (`drift_check`, § 1.3 Git flow rule 6: read-only, always exits 0, never changes routing), then **dispatch** `/execute_task`; once that run has passed its Step 5.7 switch to the task's integration branch, the **dispatch baseline** is recorded once per dispatch (`dispatch_baseline`, write-once per run and task), because `task_rollback` and `worktree_arbiter` refuse when HEAD differs from it ([[Resolution_Ladder_Wiring]] implements this order). *(Amended via /graduate 2026-11-18, from the Channel_Autoposter / Fix_Subscription loop deadlock: a stale or escalated in_progress holder blocked the project and the tick looped on E3.)* Every resume rebuilds from Step 1. *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)* *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
6. **Spec gate (§1.4):** `spec_rubric` + `pm-reviewer` (flag-only). APPROVE → build → **close gate** (validator SHIP + Gateway PASS → auto-`/close_task`). A reviewer FLAG lists every defect in one pass; the planner revises and the reviewer re-checks only those findings, up to 3 reviewer rounds in total. Rubric fail / reviewer flag still open after 3 rounds / close fail (FIX, BLOCK or gateway FAIL) → the § 1.4 resolution ladder. *(Revision loop added via /graduate 2026-11-09 by [[Kernel_Graduate_Chain_Consolidation]], from [[PM_Reviewer_Single_Pass_Findings]].)* The close lands the task on its integration branch like any close (§ 1.3 Git flow rule 4); a commit refusal or a non-zero local integration check → `queue_attention` (`close_gate`). The tick never publishes (§ 1.3 Git flow rule 7). *(Amended via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator.)* *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
7. **Failure panel (§4.3):** a build or test failure the inner loop cannot resolve enters the § 1.4 resolution ladder. Its T3 rung is the `failure-panel`, convened at most once per task per run (`panel_guard`), which settles its verdict with the § 1.5 council peer (`council_call`, at most two rounds) and returns RETRY_BUILD(hints) | RESPEC(direction) | PM(question) | ARBITRATE(option A; option B) | DEFER(reason): RETRY_BUILD runs one more build pass under the E5 floor, RESPEC re-enters the spec phase and re-passes the spec gate, PM goes to T2, ARBITRATE to T4 and DEFER to T5. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
8. **REPORT** (`run_digest` + `append_log` + `emit_telemetry`) and **exit** — one task per tick, never block on a human. **Housekeeping**, once per run at its end: `prune_task_branches` deletes the host repo's local `task/*` and `orch/*` branches whose work is already on the base branch (never a remote, unmerged, current or checked-out branch), and `sweep_attention` resolves open queue entries whose task is archived as done and open `orphaned_lock` entries whose task is no longer in progress. The sweep runs only once [[Attention_Queue_Shared_Lock]] has landed, because the queue writers share no lock yet. Both are local-only, logged to the run digest, and never stop the run. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*

The executable form lives at `project-template/.claude/commands/orchestrator_tick.md` (kit). Brain owns this contract; the kit owns the runnable command — same split as `/execute_task` and `/close_task`.

### `/publish epic [[<Epic>]] | /publish tail | /publish cleanup [[<Epic>]]`
Registered via /graduate 2026-11-30 by [[Git flow E - graduate the epic branch model into the kernel]]; approval delegated by operator. The explicit publication command of § 1.3 Git flow rules 7 and 9. Executioner. Never run by `/orchestrator_tick`.
1. **Guard:** vault-aware project (E1 otherwise); resolve the project as `/close_task` does. `epic` and `cleanup` modes need the epic task title; any other shape (including `backup`, which runs only inside `/close_task`) → E3 usage.
2. **Publish:** `Invoke: publish(mode, project, epic[, run_id][, validated])` — the only atom that pushes.
3. **Route on its exit code:** 0 → report the state, the pushed branch and the PR. 1 or 4 → halt. 2 → re-run once; a second 2 → `queue_attention` (`publish_gate`). 3 → show the refusal (under the Orchestrator, `publish_gate`). 5 (red gateway) → `failure-panel`; `RETRY_BUILD` → the fix lands as a task of the epic (tail mode: `epic: none`), then `/publish` is re-run; any other verdict (`RESPEC`, `PM`, `ARBITRATE` or `DEFER`) → `panel_escalate`. 6 (merge conflict) → one `builder` resolution attempt, then re-run. 7 → `validator` on the hand-resolved merge range; SHIP → re-run with `validated`, else `publish_gate`. 8 → already queued; report. *(Amended via /graduate 2026-12-01 by [[Graduate_Autonomy_v2_1_Kernel]]; approval delegated by operator.)*
4. **Telemetry:** emitted by the `publish` atom on every run; the macro adds none.

The executable form lives at `project-template/.claude/commands/publish.md` (kit). Brain owns this contract; the kit owns the runnable command — same split as `/close_task`.

## 8. 📋 Template Protocol
- **Standardization:** All new files created in `01_Projects/` and `02_Tasks/` MUST follow the English-only templates in `00_Templates/`.
- **Project Initiation:** When a new project is mentioned, use `Project_Passport_Template.md`.
- **Task Creation:** Every new file in `02_Tasks/` must use `Task_Template.md` and include accurate YAML formatter for project linking.

## 9. 🔁 Goal-Driven Execution Protocol
- **Principle**: Define required end-state, not procedural steps. Agent acts until verification criteria are met.
- **Verification Gateway**: Every macro must include observable success conditions.
- **Human-in-Loop**: Macros creating new state halt for explicit approval before execution.

<!-- CONTENT PIPELINE: Before any drafting macro, read `05_Content/00_AGENT_GUIDE.md` for the full operating procedure: active module check, voice contract, two-pass drafting, frontmatter schema, status lifecycle, and error cases. -->

### Keyword: "/capture_idea [Idea]"
1. Read `05_Content/00_Content_Templates/Idea_Capture_Template.md`.
2. Append idea and timestamp to `05_Content/01_Content_Ideas.md`.
3. Add `[[[Idea]]]` to Ideas column in `Content_Board.md`.

### Keyword: "/new_thread [Topic] from [[Source_Project]]"  *(optionally `for [[Account]]`)*
1. **Account:** Resolve `account` from arg `for [[Account]]`, else from `05_Content/modules.yaml → accounts.default` (= `ogrizkov` today). If `05_Content/accounts/<account>/` is missing, refuse with E3 (account unknown — do not silently fall back).
2. **Module check:** Read `05_Content/modules.yaml`. Verify `twitter` is in `active_modules`. If not, refuse with E1.
3. **Identity:** Read `05_Content/accounts/<account>/account.md` for identity + hard never-do list.
4. **Voice:** Read `05_Content/accounts/<account>/voice.md`. Apply its `<voice_fingerprint>` and `<writing_laws>` as the tone source. Do not declare tone independently. Do not narrate the rules in output.
5. **Voice-pass:** Read `05_Content/_shared/voice_pass.md` — universal two-pass procedure, banned assistant-vocab register, hallway test, final checklist.
6. **Channel mechanics:** Read `05_Content/modules/twitter/drafting_partner.md` — one-round rule, never-fork, output format, workflow.
7. **Account-channel strategy:** Read `05_Content/accounts/<account>/channels/twitter/strategy.md` for account-channel tactics. Voice file wins on any conflict.
8. **Drafting contract (optional):** If `05_Content/accounts/<account>/channels/twitter/drafting_contract.md` exists, read it for the account-channel gate and never-list.
9. **Template:** Read `05_Content/modules/twitter/templates/Thread_Template.md`.
10. Generate the draft in `05_Content/03_Drafts/[Topic].md` using the template structure. **Frontmatter:** use `type: twitter`, `account: <account>` (matches `modules.yaml` registry key).
**This macro is a READ-ONLY operation for project and research files. Do NOT delete or modify any files in 01_Projects/ or 06_Research/.**
11. Extract technical context from BOTH:
   - [[Source_Project]] (for goals and mission)
   - [[06_Research/Source_Project_Research]] (for technical details and research)
12. Require at least 2 visual assets logged in `05_Content/05_Assets/`.
13. Append `[[[Topic]]]` to Drafting column in `Content_Board.md`.

### Keyword: "/new_post [Topic]"  *(optionally `from [[Source_Project]]` and/or `for [[Account]]`)*
1. **Account:** Resolve `account` from arg `for [[Account]]`, else from `05_Content/modules.yaml → accounts.default` (= `ogrizkov` today). If `05_Content/accounts/<account>/` is missing, refuse with E3 (account unknown — do not silently fall back).
2. **Module check:** Read `05_Content/modules.yaml`. Verify `twitter` is in `active_modules`. If not, refuse with E1.
3. **Identity:** Read `05_Content/accounts/<account>/account.md` for identity + hard never-do list.
4. **Voice:** Read `05_Content/accounts/<account>/voice.md`. Apply its `<voice_fingerprint>` and `<writing_laws>` as the tone source. Do not declare tone independently. Do not narrate the rules in output.
5. **Voice-pass:** Read `05_Content/_shared/voice_pass.md` — universal two-pass procedure, banned assistant-vocab register, hallway test, final checklist.
6. **Channel mechanics:** Read `05_Content/modules/twitter/drafting_partner.md` — one-round rule, never-fork, output format, workflow.
7. **Account-channel strategy:** Read `05_Content/accounts/<account>/channels/twitter/strategy.md` for account-channel tactics. Voice file wins on any conflict.
8. **Drafting contract (optional):** If `05_Content/accounts/<account>/channels/twitter/drafting_contract.md` exists, read it for the account-channel gate and never-list.
9. **Template:** Read `05_Content/modules/twitter/templates/Tweet_Template.md`.
10. **Source context (optional):** If `[[Source_Project]]` was supplied, extract technical context from `01_Projects/[[Source_Project]].md` and (if it exists) `06_Research/[[Source_Project]]_Research.md`. **READ-ONLY** — do not modify source or research files.
11. Generate the draft in `05_Content/03_Drafts/tweet_[Topic].md`. **Frontmatter:** use `type: twitter`, `thread: false`, `account: <account>`. Body is one tweet — 20–45 words; expand only if the material clearly demands it. One idea. Flat open. Lands flat. No thread structure.
12. Append `[[tweet_[Topic]]]` to Drafting column in `Content_Board.md`.
13. **HALT.** Emit draft + one assumption line per drafting_partner.md one-round rule. Do NOT set `status: ready`.
14. **Telemetry:** `Invoke: emit_telemetry(macro=new_post, status=success|error, duration_ms, error_class, persona)`

### Keyword: "/refactor_thread [[Target_File]]"
1. Read the draft located at `[[Target_File]]`.
1.5. Before refactoring, identify the project via the [[Project_Link]] in the draft's frontmatter. Read the corresponding 01_Projects/{{PROJECT}}.md (for mission) and 06_Research/{{PROJECT}}_Research.md (for technical precision).
2. Rewrite the file in place enforcing these strict constraints:
    - Eradicate "Local LLM" framing. Clarify that the vault is local memory, but the agent can be any cloud LLM (OpenCode, Claude Code, whatever).
    - **Voice:** Resolve `account` from the draft's frontmatter `account:` field, else from `05_Content/modules.yaml → accounts.default`. Read `05_Content/accounts/<account>/voice.md` and apply `05_Content/_shared/voice_pass.md` (universal two-pass procedure). Apply the voice's `<voice_fingerprint>` and `<writing_laws>` as the tone source. Do not declare tone independently. Do not narrate the rules in output.
    - Cut the fat and tighten every paragraph.
3. Instruction: Ensure the refactored version remains technically accurate to the research while preserving voice fidelity.
4. Output the final text for user approval before writing changes to disk.

### Keyword: "/process_inbox"
1. **Outcome**: All .md files in ./.vault_link/00_Inbox/ have been processed and routed to their correct destinations.
2. **Verification**:
    - The ./.vault_link/00_Inbox/ directory is empty of .md files
    - Each file has been routed according to rules:
        - Project-linked files → appended to appropriate ./.vault_link/06_Research/{{PROJECT}}_Research.md under ## {{Date}}: {{Topic}} header
        - Global OS rules/templates → moved to 03_Brain/Architecture_Notes/ or 05_Content/00_Content_Templates/
        - Unroutable files → marked with status: review in YAML frontmatter and left in Inbox
3. **Human-in-Loop**: Agent outputs summary of what was moved and where, then halts for user confirmation.
4. **Execution**: Upon confirmation, the agent considers the inbox processing complete.

### Keyword: "/update_index"
1. Execute the index generator script at `./.vault_link/.scripts/generate_index.sh`.
2. The script will generate/update `Internal_Index.md` at the vault root with LLM-optimized file summaries.
3. Output confirmation of successful index generation.

### `/synthesize [iso_week]`
1. **Persona Gate:** Must be `Synthesizer` (or fail E4).
2. **Inputs:** ISO week (e.g., `2026-W18`); defaults to the previous ISO week (the value `synthesize_run.sh week` prints). A week whose Sunday is on or after the Israel date is refused (E3). *(Amended via /graduate 2026-11-27 by [[Synthesize - refuse an unfinished week]].)*
3. **Read:** All log files in `04_Logs/` matching that week.
4. **Extract:** Candidate facts using [[Memory_Schema]] format.
5. **Reconcile:** Match against `03_Brain/Weekly_Synthesis/facts.jsonl` (increment citations, detect contradictions).
6. **Decay:** Apply rules from [[Memory_Schema]] § Decay Rules.
7. **Output:** Two files per week:
   - `03_Brain/Weekly_Synthesis/<iso_week>.synthesis.md` (human report)
   - `03_Brain/Weekly_Synthesis/<iso_week>.synthesis.json` (structured: facts_added, contradictions, rule_proposals) *(Amended via /graduate 2026-11-27 by [[Scheduled weekly synthesize - runbook and unattended run]].)*
8. **HALT:** If proposals[] non-empty, stop and surface to user. Promotion to Brain rules requires Architect + `/graduate`.
9. **Telemetry:** Emit `synthesize` record.

### `/refresh_context`
1. Re-execute the [[Context_Injection_Protocol]] boot sequence in-session.
2. Replaces stale context with fresh reads of latest log, project, board.
3. **Use when:** session has been idle, user switched directories, or context feels drifty.

### `/switch_project [[Project_Name]]`
1. **Validate:** `[[Project_Name]]` exists in `01_Projects/`.
2. **Re-inject:** Steps 5–8 of [[Context_Injection_Protocol]] using new project. Steps 1–4 (kernel + role + latest log) remain loaded.
3. **Confirm:** "Project switched to [[Project_Name]]. Persona retained."

### `/delegate [[Task_Name]] to @<RoleName>`
1. Follow [[Delegation_Protocol]] handoff rules.
2. Validate target role exists in [[Agent_Roles]] and can accept the work.
3. Move task to `[Delegated]` column on its board.
4. Write handoff record to `04_Logs/Delegations/`.
5. **HALT** — wait for user to re-handshake with target role OR `/recall`.

### `/recall [[Task_Name]]`
1. Read latest delegation record for the task.
2. Move task back to its prior Kanban column.
3. Append recall record alongside original delegation.
4. Confirm + emit telemetry.

### `/metrics [period]`
1. **Persona Gate:** Any.
2. `period` ∈ {`day`, `week`, `month`}; default `week`.
3. **Execute:** `PERSONA=<persona> ./.vault_link/.scripts/metrics_aggregate.sh <period>`
4. The script aggregates `04_Logs/Telemetry/*.jsonl` over the rolling window, writes CSV to `04_Logs/Telemetry/reports/<period>_<YYYY-MM-DD>.csv`, prints a console table, and self-emits telemetry on completion.
5. Surface top error classes and duration outliers from the table.
6. See [[Observability]] for full schema.
7. **Telemetry:** handled by the script itself (see step 3); no separate emit needed.

### `/retrospective [period]`
1. **Persona Gate:** Must be `Executioner` (or fail E4) — the ritual proposes, never applies.
2. `period` ∈ {`day`, `week`, `month`}; default `month`.
3. **Execute:** `metrics_aggregate.sh <period>` and `metrics_aggregate.sh <period> --breakdown error_class`; Read both report CSVs.
4. **Read:** `Needs_Attention.md` — tally open entries by state, resolved entries by `resolved:` class.
5. **Correlate:** top `error_class × macro`, recurring escalation reasons, resolution-class distribution — every finding cites counts.
6. **Output:** `proposals[]` — each names a target artifact (project `CLAUDE.md`, kit `CLAUDE.md` template, `spec_rubric.sh`, or a named agent brief), a concrete change, and its evidence. The command edits NONE of them.
7. **Escalate:** append one `retro_promote` entry via `queue_attention.sh` (task `Retrospective_<period>_<date>`).
8. **HALT:** Promotion to Brain rules, rubric, or briefs requires Architect + `/graduate`.
9. **Telemetry:** Emit `retrospective` record.

*(Registered via /graduate 2026-07-07; built by [[Orchestrator_Feedback_Loop]] slice A — gives the telemetry and attention queue a consumer, closing the encode-the-fix loop.)*

### `/enable_module <name>`
1. **Persona Gate:** Architect or Content Producer.
2. **Validate:** `05_Content/modules/<name>/README.md` exists.
3. **Update:** Edit `05_Content/modules.yaml`. Move `<name>` from `inactive_modules` to `active_modules`. Idempotent (no-op if already active).
4. **Confirm:** Output `"Module <name> activated. Active modules: [list]."`
5. **Telemetry:** `./.vault_link/.scripts/emit_telemetry.sh enable_module success <duration_ms> null <persona>`

### `/disable_module <name>`
1. **Persona Gate:** Architect or Content Producer.
2. **Update:** Edit `05_Content/modules.yaml`. Move `<name>` from `active_modules` to `inactive_modules`. Idempotent.
3. **Warning:** If `<name> == default_module`, refuse with E3 unless user passes `--force`.
4. **Confirm:** Output current active list.
5. **Telemetry:** standard.

### `/new_tiktok [Topic] from [[Source_Project]]`  *(optionally `for [[Account]]`)*
1. **Account & module check:** Resolve `account` from arg `for [[Account]]`, else from `05_Content/modules.yaml → accounts.default` (= `ogrizkov`). If `05_Content/accounts/<account>/` missing, refuse with E3. Verify `tiktok` in `active_modules`. If not → halt: *"tiktok module inactive — enable in modules.yaml before running."*
2. **Voice (account layer):** Load `05_Content/accounts/<account>/voice.md` + `05_Content/_shared/voice_pass.md`. Mandatory pair — never one without the other.
3. **Voice (project layer):** Load `01_Projects/[[Source_Project]]/VOICE.md` if it exists. If absent, warn once and continue with person layer only.
4. **Design:** Load `01_Projects/[[Source_Project]]/DESIGN.md`. If not found → halt: *"No DESIGN.md for [[Source_Project]] — copy `05_Content/00_Content_Templates/DESIGN_Template.md` to `01_Projects/[[Source_Project]]/DESIGN.md` and fill it in."*
5. **Strategy:** Read `05_Content/modules/tiktok/strategy.md`.
6. **Template:** Read `05_Content/modules/tiktok/templates/Script_Template.md`.
7. **Source:** Read `[[Source_Project]]` passport (`01_Projects/[[Source_Project]].md`) + `06_Research/[[Source_Project]]_Research.md` (if exists).
8. **Pass 1 (internal):** Technical scratch — scene breakdown, VO lines, on-screen elements. Not emitted.
9. **Pass 2:** Rewrite applying voice laws. One idea per clip. Hook in first 2s. Run banned-vocab filter. Hallway engineer test.
10. **Write script:** `05_Content/03_Drafts/tiktok_[Topic].md` with full universal frontmatter (`type: tiktok`, `project:`, `status: draft`, `category:`, `persona:`, `slug:`, `created:`).
11. **Write build artifacts** → `05_Content/modules/tiktok/build/[slug]/`:
    - `tts_input.txt` — VO lines only, plain UTF-8, one sentence per line
    - `captions.srt` — estimated timing @2.7 words/sec, indexed from `00:00:00,000`
    - `remotion_prompt.md` — per-scene visual brief: scene name / duration / screen content / VO line / caption text / design notes
12. **Board:** Append `[[[tiktok_[Topic]]]]` to Drafting column in `Content_Board.md`.
13. **Halt.** Surface all 4 artifact paths. Do NOT set `status: ready`.
14. **Telemetry:** standard.

### `/new_landing [Topic] from [[Source_Project]]`
**TODO — not yet implemented.** Module stub registered 2026-05-17.
**Guard:** Check `05_Content/modules.yaml`. If `landing` is not in `active_modules`, halt immediately: *"landing module inactive — enable in modules.yaml before running."* Do not proceed.
When implemented: mirror `/new_thread` flow using `05_Content/modules/landing/templates/Landing_Template.md` and `strategy.md`. Draft goes to `05_Content/03_Drafts/landing_[Topic].md`.

### `/x_review`  *(optionally `for [[Account]]`)*
1. **Persona Gate + start_ts:** Architect or Content Producer. Capture epoch ms.
2. **Account:** Resolve from arg `for [[Account]]`, else from `05_Content/modules.yaml → accounts.default` (= `ogrizkov` today). If `05_Content/accounts/<account>/` is missing, refuse with E3 (account unknown — do not silently fall back).
3. **Channel guard:** Read `05_Content/modules.yaml`. Verify `twitter` is in `active_modules`. If not, refuse with E1.
4. **Compute today:** `YYYY-MM-DD` (local date).
5. **Target path:** `05_Content/accounts/<account>/channels/twitter/analysis/<today>_account_review.md`.
6. **Uniqueness guard:** If target file already exists → refuse with E3 (one review per day per account; user must edit existing or delete first). Do not overwrite, do not back up.
7. **Resolve `prev_review`:** List `*.md` files in `05_Content/accounts/<account>/channels/twitter/analysis/`, exclude `README.md`, sort by filename descending. Take the first entry whose `YYYY-MM-DD` filename prefix is strictly before today. If none → set blank.
8. **Read template:** `05_Content/modules/twitter/templates/Account_Review_Template.md`.
9. **Substitute placeholders:**
   - `{{account}}` → resolved handle
   - `{{review_date}}` → today's `YYYY-MM-DD`
   - `{{period_covered}}` → `<prev_date>..<today>` if prev exists; blank otherwise
   - `{{prev_review_link}}` → `[[accounts/<account>/channels/twitter/analysis/<prev_filename_without_extension>]]` if prev exists; `(no previous review)` literal otherwise
10. **Write target file.** Never overwrite (uniqueness guard at step 6 enforces).
11. **HALT.** Surface target path with message: *"Skeleton written. Fill metric values in `<path>`, or paste a Grok summary into the Snapshot section and rewrite. The macro does not invent metrics. Use `n/a` for unavailable metrics — never leave blank."*
12. **Telemetry:** `Invoke: emit_telemetry(macro=x_review, status=success|error, duration_ms, error_class, persona)`
13. **Confirm:** `"Macro x_review completed in <ms> ms. Telemetry emitted. Target: <path>"`

**On error:** E1 if `twitter` not in `active_modules`; E3 if `accounts/<account>/` missing (do not silently fall back); E3 if target file already exists (refuse, do not overwrite).

**Hard constraints:**
- Writes ONLY to `05_Content/accounts/<account>/channels/twitter/analysis/<today>_account_review.md`. Touches no other file.
- Does NOT read, evaluate, or modify [[accounts/<account>/channels/twitter/strategy]]. Doctrine edits are human-only.
- Does NOT invent metric values. The skeleton ships with empty fields; the human fills them.

### `/recap [format]`  *(optionally `for [[Account]]`)*

End-of-session asset macro. Turns the current Claude Code session into a screenshot-ready Aurora Frost HTML card for X / LinkedIn / IG. Not a drafting macro — does not produce a `03_Drafts/` file, does not touch `Content_Board.md`, has no `status:` lifecycle. Pure brand asset.

1. **Persona Gate + start_ts:** Content Producer. Capture epoch ms.
2. **Account:** Resolve from `for [[Account]]`, else from `05_Content/modules.yaml → accounts.default` (= `ogrizkov` today). If `05_Content/accounts/<account>/` is missing → refuse with E3 (account unknown — do not silently fall back).
3. **Brand guard:** If `account != ogrizkov` → refuse with E3: *"No recap brand registered for <account>. Aurora Frost is wired to ogrizkov only. Other accounts need their own asset partner."*
4. **Template guard:** Verify `05_Content/_shared/asset_partners/aurora-frost/<format>.html` exists for all three formats (shipped, insight, stats). If any missing → refuse with E1 (vault template missing — re-vendor from skill or restore from git). Vault is source of truth; the macro is agent-agnostic (Claude Code, Codex, OpenCode, any other agent must run it identically).
5. **Format:** Resolve `format` ∈ {`shipped`, `insight`, `stats`}. Default `shipped` if absent. Anything else → refuse with E3 (*"format must be shipped|insight|stats"*).
6. **Session number:** List `05_Content/05_Assets/session-*-*.html`. Take the max numeric prefix, increment by 1, zero-pad to 3 digits. If none, start at `001`.
7. **Read template:** `05_Content/_shared/asset_partners/aurora-frost/<format>.html`. Do NOT read from `~/.claude/skills/` — that path is Claude-Code-only and breaks agent-agnosticism.
8. **Voice contract (non-negotiable for card text):** Load all three:
   - `05_Content/accounts/<account>/account.md` — identity + hard never-do list
   - `05_Content/accounts/<account>/voice.md` — voice fingerprint + writing laws
   - `05_Content/_shared/voice_pass.md` — banned-vocab register + hallway test + final checklist
   If any of the three is missing → refuse with E1. The card is public-facing brand surface; skipping voice ships drift onto X/LinkedIn.
9. **Extract values from this session — framing rule (READ FIRST, overrides skill default):**

   Each item / quote / hero label is a **user-facing capability shipped**, not a **file changed** or **step performed**. The card is read by someone outside this codebase. If a line names a file, a path, a function, or a macro internal — it's plumbing. Collapse it into the capability it enabled, or drop it.

   - Several technical edits usually collapse into one shipped capability. **Better 2 honest items than 4 plumbing items.** Skill says 3–5; "3" is a floor only if 3 real capabilities shipped. If only 1 did, use `insight` format instead.
   - Test each item: *"Would a reader who has never seen this repo nod at this line, or shrug?"* If shrug → cut.
   - Title = the capability the world can now do/see/feel. Detail = the concrete proof (numbers, tools, surface area), not the change site.

   **Anti-patterns (do not write these):**
   - ❌ "Added /foo macro to System_Agents.md" → ✅ "End-of-session brand cards now self-generate"
   - ❌ "Welcome.md HUD synced" → drop entirely (HUD sync is plumbing, not a shipped capability)
   - ❌ "Refactored module X" → ✅ what the refactor unlocked for the user
   - ❌ "Copied 3 files into vault" → ✅ "Recap runs from any agent now, not just Claude Code"

   Then pull placeholders: `{{HANDLE}}` = the account folder name (`ogrizkov` for the default account — **public social handle, NEVER the person's first name**); `{{SESSION_NUM}}`, `{{DATE}}` (`YYYY.MM.DD`), `{{TIME_UTC}}` (`HH:MM UTC`); and the format-specific fields (title split / 3–5 items / quote split + chips / hero + 4 stat cells). Length spec from `~/.claude/skills/aurora-frost/SKILL.md` § "Step 3 — Extract values" still applies. Style discipline from § "Style discipline" still applies — one italic serif accent per headline, no emoji, lowercase handle. **The skill's documented default of `evgeny` is wrong for this vault — always use the account handle.**
10. **Voice pass on the card text:** Rewrite every freeform string — title parts, item titles + details, quote, chip tags, hero label, stat labels + deltas — through the account's voice file as generative source. Apply the banned-vocab filter from `_shared/voice_pass.md`. Apply the hallway engineer test. Length constraints from the skill (4–7 word item titles, 8–14 word details, ≤25 word quote, 5–8 word hero label) are upper bounds on the voiced text, not targets — short and flat beats padded-to-fit. Verify the account's never-do list (from `account.md`) is not violated. Skip the two-pass drafting rule from §6 of the AGENT_GUIDE — card text is too short for a separate technical scratch pass.
11. **Fill template + write:** Substitute all `{{...}}` placeholders with the voice-passed values. Write to `05_Content/05_Assets/session-<num>-<format>.html`. Never overwrite — if target exists, increment session number once and retry; on second collision refuse with E3.
12. **Asset check (idempotent):** Verify `05_Content/05_Assets/aurora-frost.css` and `05_Content/05_Assets/avatar.png` exist. If missing, copy from `~/.claude/skills/aurora-frost/assets/`. The output HTML references them by relative path; both must sit alongside it in `05_Content/05_Assets/`.
13. **Open:** `open "05_Content/05_Assets/session-<num>-<format>.html"`.
14. **HALT.** Surface the output path with: *"Recap ready. Screenshot at 1:1 for X primary, 4:5 for IG/LinkedIn. Want a different format? `/recap insight` or `/recap stats`."* Do not narrate session content again.
15. **Telemetry:** `Invoke: emit_telemetry(macro=recap, status=success|error, duration_ms, error_class, persona)`
16. **Confirm:** `"Macro recap completed in <ms> ms. Telemetry emitted. Output: <path>"`

**On error:** E1 if any of the three vault templates (`_shared/asset_partners/aurora-frost/{shipped,insight,stats}.html`) or any of the three voice-contract files is missing; E3 if account unknown, brand not registered for the account, format arg invalid, or session-number collision after one retry.

**Hard constraints:**
- Writes ONLY to `05_Content/05_Assets/session-<num>-<format>.html` (plus one-time idempotent copy of `aurora-frost.css` and `avatar.png` into the same folder).
- Does NOT modify any draft in `03_Drafts/`, does NOT touch `Content_Board.md`, does NOT set any `status:` value. Recap is independent of the drafting lifecycle.
- Brand DNA is non-negotiable: dark background + violet→blue→cyan aurora gradient + frosted glass + Geist sans + Instrument Serif italic accent. Do not add new colors. Do not customize the "Built with Claude" footer.
- Voice contract is non-negotiable for card text. Brand surface = voice surface. Skipping the voice load is a kernel violation, not an optimization.
- Template source of truth lives at `05_Content/_shared/asset_partners/aurora-frost/` (vault). The Claude Code skill at `~/.claude/skills/aurora-frost/` is an optional proactive trigger — the macro does NOT depend on it. Any agent (Claude, Codex, OpenCode, etc.) can run `/recap` identically.