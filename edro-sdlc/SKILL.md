---
name: edro-sdlc
description: >-
  Edro's tri-mode engineering workflow (Lite, SDLC, and Docs modes) enforcing
  branch safety, independent verification, path portability, and explicit Git
  commit consent. Use when implementing features, fixing bugs, refactoring,
  running standalone code reviews, QA, or security audits, reverse-documenting
  or designing mockups/specs for a codebase, or when `/edro-sdlc` is invoked.
---

# Edro SDLC & Dev Standards Workflow

Pick the lightest mode that fits the task (or follow the user's explicit request):

| Mode | When to Use | Path & Execution Summary |
| :--- | :--- | :--- |
| **Lite Mode** *(Modular Router)* | Bugfixes, minor refactors, small features, standalone Code Review / QA / Security, repo onboarding, or closing a reviewed task | **`Step 0` (`Gate 0`)** → **`Step 4`** (`+ 4.4`), **`5`**, **`6`**, or **`7`** → **`Gate 3`** → **`Step 8`** *(or `Step 4.4 → Step 8` if already reviewed)*. Uses role subagents when requested, substantial, or verifying post-`Step 4`; tiny fixes may run directly. Never auto-remediates past `Gate 3`. |
| **SDLC Mode** *(Multi-Role)* | New features, UI/API/CLI design, substantial architecture changes, or explicit `/edro-sdlc` requests | **`Step 0 → Step 8`** *(or `Step 0 → Step 3 → Step 8` if specs approved)*. Orchestrator coordinates clean role subagents via `docs/` & `agents/context/`. |
| **Docs Mode** *(Read-Only on Code)* | Existing codebase lacking specs/mockups (**Full Reverse-Docs**), or targeted specs/mockups (**Assisted Docs**) without editing code | **`Step 0` (Variant + Scope)** → needed doc role(s) (`product`, `design`, `tech-lead`) → **`audit-paths` (`4.4`)** → **`Gate 3`** → **`Step 8`**. |

```text
[Lite Mode]:  [0. Git & Onboarding] ─┬─▶ [4. Dev + 4.4] ──┬─▶ ✋ GATE 3 (Consultant — Always stops):
                                     ├─▶ [5. Review] ─────┤     ├── Request changes ─▶ [4. Dev + 4.4] / loop
                                     ├─▶ [6. QA] ─────────┤     ├── Trigger step ────▶ [5] / [6] / [7]
                                     └─▶ [7. Security] ───┘     └── Approve ("todo bien") ─▶ [8. Closure & Git]

[Docs Mode]:  [0. Variant + Output Scope] ─┬─ Full Reverse-Docs ─▶ [product] ─▶ [design] ─▶ [tech-lead (+ fases.md)]
                                           └─ Assisted / Targeted ─▶ [Only requested doc/mockup/spec role(s)]
                                           ─▶ [4.4 audit-paths] ─▶ ✋ GATE 3 (Review docs & mockups) ─▶ [8. Closure / Git]

[SDLC Mode]:  [0. Git, Onboarding & Security Opt-in] ─▶ [1. Product] ─▶ [2. Design + ✋ GATE 1 (skip if non-UI)]
                 ─▶ [3. Tech Lead (+ contracts if Step 2 skipped)] ─▶ ✋ GATE 2 (if substantial / Step 2 skipped)
                 ─▶ [4. Dev + 4.4] ─▶ [5. Review (5.1 Initial+2 retries → 5.2 ✋ GATE 3 → 5.3 Consolidate)]
                 ─▶ [6. QA (Initial+2)] ─▶ [7. Security (Initial+2, if opted in at Step 0)]
                 ─▶ [8. ✋ GATE 5: UAT + History + Explicit Git Consent]
```

---

## Roles, Subagents & Global Rules

| Role | Role Prompt | Allowed Writes & Templates | Invocation & Lifecycle |
| :--- | :--- | :--- | :--- |
| `product` | [roles/product.md](roles/product.md) | `docs/specs/prd.md` ([template](resources/prd.md)) | Always subagent (SDLC/Docs); reuse via `send_message` on scope updates. |
| `design` | [roles/design.md](roles/design.md) | `docs/specs/design.md` ([template](resources/design.md)), API specs, `docs/mockups/*` ([shell](resources/mockups/)) | Always subagent (SDLC/Docs); reuse via `send_message` during `Gate 1` tweaks. |
| `tech-lead` | [roles/tech-lead.md](roles/tech-lead.md) | `docs/specs/architecture.md` ([template](resources/architecture.md)), `agents/context/fases.md` ([template](resources/fases.md)), `agents/context/code-review.md` ([template](resources/code-review.md)) | Subagent in SDLC/Docs & Lite *(reuse via `send_message` across `Step 3–5`); direct only on tiny standalone Lite reviews if not requested*. |
| `dev` | [roles/dev.md](roles/dev.md) | Repo code/tests/scripts + `agents/context/fases.md` | Subagent in SDLC & Lite when requested or substantial *(reuse via `send_message` in fix loops); direct only on tiny Lite fixes*. |
| `qa` | [roles/qa.md](roles/qa.md) | Test runs + `agents/context/qa-report.md` ([template](resources/qa-report.md)) — **no code edits** | **Fresh** `invoke_subagent` whenever `Step 4` ran, in SDLC, or when requested/substantial; direct only on tiny standalone Lite checks. |
| `security` | [roles/security.md](roles/security.md) | Scanners + `agents/context/security-report.md` ([template](resources/security-report.md)) — **no code edits** | **Fresh** `invoke_subagent` whenever `Step 4` ran, in SDLC, or when requested/substantial; direct only on tiny standalone Lite checks. |

- **Orchestrator-Owned Context Templates**: Root `AGENTS.md` ([resources/AGENTS.template.md](resources/AGENTS.template.md)) and `agents/context/history.md` ([resources/history.md](resources/history.md)).
- **Lean Subagent Context & Lite Dispatch**: Define role subagents on demand (`define_subagent` with `EnableWriteTools: true`, `EnableSubagentTools: false`) with a minimal write-boundary `SystemPrompt`, and instruct each subagent in `Prompt` to read its own `roles/<role>.md` plus resolved artifact paths—do **not** preload all `roles/*.md` into the Orchestrator's context.
  - **Lite Mode Dispatch Rule**: Always spawn the role subagent when (a) the user explicitly names/requests the role (e.g., *"dile a Dev"*, *"levanta QA"*), (b) the task is substantial/multi-file, (c) a custom model is assigned to that role, or (d) running `Step 5`/`6`/`7` *after* `Step 4` modified code in the same session (**fresh** subagent). Only execute directly in the Orchestrator when the user didn't ask for a role and the task is tiny/localized.
- **Session Model Routing (Opt-in & Platform-Agnostic)**:
  - By default, every role inherits the Orchestrator's active model (`inherit`); never switch models on your own initiative.
  - At `Step 0` or at any point/gate during the session, the user may assign or change models per role (e.g., *"use model X for `dev`, model Y for `qa`"*).
  - Adapt cleanly to the current host/IDE runtime: if the runtime supports pinning exact models per worker/agent and live switching, bind the exact requested model (and switch or respawn the role agent with current context when changed mid-session); if the runtime only exposes abstract capability tiers (e.g., `inherit`, `pro`, `flash`) or lacks per-agent model overrides, **inform the user of the runtime's constraint** so they can choose the closest tier or switch manually—never silently ignore a model request.
- **Orchestrator Boundary**: Only the Orchestrator talks to the user (`Gate 0`–`Gate 5`) and routes handoffs. Never merge `dev` with `qa` or `security` when code was modified in the session.
- **Global Portability ([references/portability.md](references/portability.md))**: Never write hardcoded host paths (`C:\...`, `/Users/...`, `/home/...`, `file:///`) into repo code, scripts, tests, specs, or reports. Audit with [scripts/audit-paths.ps1](scripts/audit-paths.ps1) or [scripts/audit-paths.sh](scripts/audit-paths.sh).
- **Lite Mode `Gate 3` Rule**: Every Lite entry (`Step 0 → 4 / 5 / 6 / 7`) stops at **`Gate 3`** on completion (`PASS` or `FAIL`) without autonomous remediation; the user decides whether to fix, trigger another step (`5`/`6`/`7`), or close (`Step 8`).
- **Retry Budget (`Initial` + Max 2 Retries)**: Autonomous verification loops (`Step 5.1`, `Step 6`, `Step 7`) run **`Initial` → `Retry #1` → `Retry #2`**, recording the active cycle in the step's report. If still failing **after `Retry #2`**, **STOP** and escalate to **`Gate 3`**. Human direction at `Gate 3` resets the cycle to `Initial`.

---

## Step 0: Git Preflight & Project Onboarding (`Gate 0` — Mandatory)

1. **Branch Safety Preflight**:
   - Run `git rev-parse --is-inside-work-tree`, `git branch --show-current`, and `git status --short`.
   - **HARD GATE**: If on `main` or `master` and files will be modified, **STOP** and ask the user to create/switch to a dedicated branch (following `edro-git` when active).
2. **Context Onboarding & Legacy Layout Check**:
   - Check for root `AGENTS.md`, `docs/` (`specs/`, `mockups/`), and `agents/context/`.
   - **Legacy spec layout**: If older paths exist (e.g., `agents/specs/architecture.md`, `agents/specs/arquitectura.md`, or `agents/specs/history.md` without `docs/specs/` or `agents/context/`), **STOP** and ask whether to **migrate** them to `docs/specs/` + `agents/context/` or **respect** existing paths for this session—never silently duplicate specs.
   - **Missing structure**: If neither `AGENTS.md` nor `agents/` exists, **STOP** and ask verbatim:
     > *"He notado que este proyecto aún no cuenta con `AGENTS.md` ni la estructura de contexto en `agents/`. ¿Deseas que los configure ahora para llevar el registro de fases, historial de cambios y arquitectura?"*
     - **If approved**: Scaffold **only the base context files** (`AGENTS.md`, `agents/context/fases.md`, `agents/context/history.md`, plus `docs/specs/architecture.md` if architectural context applies). Create `prd.md`, `design.md`, `docs/mockups/`, `code-review.md`, `qa-report.md`, and `security-report.md` lazily only when their owning step runs.
     - **If declined**: Route all handoff/report artifacts under `<Artifact Directory Path>/scratch/`.
   - **If already present**: Read `AGENTS.md`, `agents/context/fases.md`, and the top of `agents/context/history.md`.
3. **Upfront Security Opt-in (SDLC Mode)**: Unless the user already stated whether to run `Step 7 (Security)`, ask once at `Step 0` (alongside any branch/onboarding question if applicable) whether to include the **Security Audit (`Step 7`)** after QA passes, so the flow does not need an extra mid-run pause later.
4. **Lite Mode Routing**: Jump to the target step (`4`, `5`, `6`, or `7`); ask if ambiguous.

---

## Step 1: Product Definition (`product`)
1. Invoke `product` to surface ambiguities (relay open questions to the user before locking scope) and produce `docs/specs/prd.md` with clear **In Scope**, **Out of Scope**, and testable **Acceptance Criteria**.

## Step 2: Design & Mockups (`design` + `Gate 1`)
1. **Non-UI Fast Path**: If the task has **no UI/HTML mockups** and no complex multi-endpoint API spec (e.g., pure backend/library/refactor or simple non-TUI CLI), skip `design` and fold API/CLI contracts directly into **Step 3 (`tech-lead` + `Gate 2`)**.
2. Otherwise, invoke `design` with `docs/specs/prd.md` to create interactive mockups in `docs/mockups/` (copying only applicable screens from [`resources/mockups/`](resources/mockups/)), API contracts in `docs/specs/`, and `docs/specs/design.md`.
3. **✋ HARD GATE 1 (User Design Sign-off)**: Present design and mockups to the user; iterate via `send_message` to `design` (and `product` if scope shifts) until explicitly approved.

## Step 3: Architecture & Phase Planning (`tech-lead` + `Gate 2`)
1. Invoke `tech-lead` with `prd.md` (and `design.md` when Step 2 ran) to update `docs/specs/architecture.md` (plus API/CLI contracts if Step 2 was folded in) and plan phases in `agents/context/fases.md`.
2. **✋ GATE 2 (Tech Lead Consultant)**: For substantial features, architectural shifts, or when Step 2 was folded in, align with the user on `architecture.md` and `fases.md` before coding.

## Step 4: Development & Change Handling (`dev`)
1. **4.1 Implementation**: Invoke the `dev` subagent with active phase tasks (or follow the **Lite Mode Dispatch Rule** for tiny localized fixes) to implement clean code + unit tests.
2. **4.2 Progress Sync**: Update checklist progress in `agents/context/fases.md` and return a concise progress report.
3. **4.3 Change Request Protocol**:
   - **Minor adjustment** *(contracts intact)*: `tech-lead` approves and `dev` applies directly.
   - **Contract-changing adjustment** *(scope, UI/API/CLI, architecture, or phases)*: pause affected code and sync impacted specs first (`product` → `prd.md`, `design` → `design.md`/`mockups` + quick `Gate 1`, `tech-lead` → `architecture.md`/`fases.md`).
4. **4.4 Portability & Test Gate**: Verify unit tests pass and `audit-paths` ([references/portability.md](references/portability.md)) exits `0`, then proceed to **Step 5 (`5.1`)** in SDLC Mode or **`Gate 3` (`5.2`)** in Lite Mode.

## Step 5: Code & Architecture Review (`tech-lead` + `Gate 3`)
Track review state and findings in `agents/context/code-review.md` ([resources/code-review.md](resources/code-review.md)).

1. **5.1 Autonomous Review (`Initial` + Max 2 Retries)**:
   - *(Skipped in Lite Mode: standalone `Step 0 → 5` invokes the `tech-lead` subagent to inspect and goes straight to `Gate 3` without auto-edits.)*
   - In SDLC Mode, `tech-lead` reviews `dev`'s diff against specs, `fases.md`, and stack standards (e.g., `edro-dev-*`). On issues within budget (`Initial` / `Retry #1`), `dev` fixes + re-runs `Step 4.4` → `tech-lead` re-reviews; if still failing after `Retry #2`, escalate to **`Gate 3`**.
2. **5.2 ✋ HARD GATE 3: Tech Lead Consultant Review (`N` Human Iterations)**:
   - Present a concise technical summary (and any `5.1` escalation).
   - On consultant change requests: reset cycle to `Initial` → log request in `code-review.md` → `dev` implements + `Step 4.4` → `tech-lead` verifies (`Initial` + max 2 retries) → return to **`Gate 3`**.
   - In Lite Mode, if the user triggers `Step 5`, `6`, or `7` *after* `Step 4` ran, launch a **fresh** subagent for independent verification.
3. **5.3 Consolidation on Sign-off (*"todo bien"*)**:
   - Mark `STATUS: PASS` in `code-review.md` and consolidate final decisions into `docs/specs/architecture.md` and `agents/context/fases.md` (syncing `design.md`/`prd.md` if external contracts shifted).
   - Proceed to **Step 6 (QA)** in SDLC Mode (or **Step 8** in Lite Mode unless Step 6/7 was requested).

## Step 6: QA Verification (`qa`, `Initial` + Max 2 Retries)
1. Run `qa` (**fresh** subagent in SDLC, post-`Step 4`, or per the **Lite Mode Dispatch Rule**) to execute real integration/E2E checks against `prd.md` and `design.md` (or codebase contracts in Lite Mode) and write `agents/context/qa-report.md`.
2. **Verdict**:
   - **Lite standalone (`Step 0 → 6`)**: follow the **Lite Mode `Gate 3` Rule**.
   - **SDLC / post-`Step 4`**: `PASS` → **Step 7** *(if opted in at `Step 0`, else **Step 8**)*. `FAIL` → within budget (`Initial` / `Retry #1`), route directly to `dev` (`Step 4.4`) when the fix is localized/clear (escalate to `tech-lead` triage only if the fix impacts contracts/architecture or if `Retry #1` still fails) → re-run **fresh `qa`** (`Retry #1` / `Retry #2`); if `Retry #2` fails, **STOP** and escalate to `Gate 3`.

## Step 7: Security Audit (`security`, Optional via `Step 0`, `Initial` + Max 2 Retries)
1. **Opt-in Check**: Run if the user opted in at `Step 0` or explicitly requested `Step 7` (if not decided yet in SDLC Mode, ask once before running); otherwise skip straight to **Step 8**.
2. **Audit**: Run `security` (**fresh** subagent in SDLC, post-`Step 4`, or per the **Lite Mode Dispatch Rule**) to run scanners + manual hardening review and write `agents/context/security-report.md`.
3. **Verdict**:
   - **Lite standalone (`Step 0 → 7`)**: follow the **Lite Mode `Gate 3` Rule**.
   - **SDLC / post-`Step 4`**: `PASS` → **Step 8**. `FAIL` → within budget (`Initial` / `Retry #1`), route directly to `dev` (`Step 4.4`) when the fix is localized/clear (escalate to `tech-lead` triage only if the fix impacts contracts/architecture or if `Retry #1` still fails) → re-run **fresh `qa`** *(if Step 6 ran)* → re-run **fresh `security`** (`Retry #1` / `Retry #2`); if `Retry #2` fails, **STOP** and escalate to `Gate 3`.

## Step 8: UAT Delivery, Context Closure & Git Consent (`Gate 5`)
1. **Context Retention** *(when `agents/context/` exists)*: prepend completed milestone to `agents/context/history.md` (reverse chronological, relative links, verified commands; include `Referencia` with Epic/Task/Initiative **only** if provided or present in the branch name) and mark completed phases `🟢` in `agents/context/fases.md`.
2. **Final Portability Check**: Run `audit-paths` only if docs/context files were edited after `Step 4.4` (or in Docs Mode), confirming exit `0`.
3. **✋ HARD STOP — Gate 5 (UAT & Git Handoff)**:
   - Present finished work, test/`audit-paths` results, and executed report summaries (`code-review.md`, `qa-report.md`, `security-report.md`).
   - Run `git branch --show-current` and `git status --short`.
   - **NEVER** run `git commit` or `git push` autonomously; defer to `edro-git` or explicit user instruction.

---

## Docs Mode Execution (Full Reverse-Docs & Assisted Docs)

Use **Docs Mode** when generating docs or mockups **without modifying application source code**:

1. **Step 0 — Variant & Output Scope Prompt (Mandatory)**:
   - Run branch safety and legacy spec layout checks (if repo files will be written).
   - Confirm variant: **Full Reverse-Documentation** (`prd.md` + `design.md` + `docs/mockups/*` + `architecture.md`) vs **Assisted / Targeted Docs** (specific requested doc/mockup/module).
   - **STOP and ask verbatim**:
     > *"En **Docs Mode** no modificaré el código fuente. ¿Cómo quieres generar la documentación?"*
     > 1. **Solo `docs/`** (`docs/specs/` + `docs/mockups/`, sin crear `AGENTS.md` ni `agents/context/fases.md` — ideal si solo quieres la documentación o usarla en otra parte).
     > 2. **Completo (`docs/` + `AGENTS.md` + `agents/context/`)** (incluye `fases.md` con lo ya implementado en `🟢` y pendientes en `⚪`, más `history.md`).
     > 3. **Solo exportación temporal** (guardar en `<Artifact Directory Path>/scratch/docs/` sin tocar el repositorio).
2. **Execution (`read-only` on source code)**:
   - **Full**: `product` (`prd.md`) → `design` (`design.md` + `docs/mockups/*`) → `tech-lead` (`architecture.md`, plus `fases.md` only if Option 2).
   - **Assisted**: clarify missing details if from scratch, then run only the needed role(s) (`product`, `design`, or `tech-lead`).
3. **Portability Audit & Closure**:
   - Run `audit-paths` (`Step 4.4`) and fix any leaked host paths **before** user review.
   - Present artifacts at **`Gate 3`** (iterating via `send_message` if adjustments are requested) → **Step 8** (update `history.md` only if Option 2; Git consent only if repo files were written).
