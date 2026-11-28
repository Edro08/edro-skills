---
name: edro-sdlc
description: >-
  Edro's tri-mode engineering skill and multi-role SDLC workflow. Runs in
  Lite Mode (mandatory Step 0 router -> jump to Step 4 Dev + mandatory Gate 3,
  Step 5 Code Review, Step 6 QA, or Step 7 Security), SDLC Mode (multi-role
  orchestrator via `/edro-sdlc`: Step 0 Onboarding -> Step 1 Product -> Step 2
  Design + Gate 1 -> Step 3 Tech Lead + Gate 2 -> Step 4 Dev -> Step 5 Code
  Review + Gate 3 Consultant -> Step 6 QA -> Step 7 Opt-in Security -> Step 8
  UAT & Git Consent), or Docs Mode (read-only reverse-documentation of an
  existing codebase into `docs/` with optional `agents/context/fases.md`),
  enforcing branch safety, context tracking, portability audits, and explicit
  Git commit consent.
---

# Edro SDLC & Dev Standards Workflow

Pick the lightest mode that fits the task (or follow the user's explicit request):

| Mode | When to Use | Execution Summary |
| :--- | :--- | :--- |
| **Lite Mode** *(Modular Router)* | Bugfixes, minor refactors, standalone Code Review / QA / Security, repo onboarding, or tasks not needing PRD/mockups | **Step 0 (`Gate 0`) is mandatory** → jump to **`Step 4`**, **`5`**, **`6`**, or **`7`**. **Every Lite Mode entry stops at `Gate 3` (Tech Lead Consultant)** on completion (`PASS` or `FAIL`)—never auto-remediating—until you approve moving to **`Step 8`**. |
| **SDLC Mode** *(Multi-Role)* | New features, product/UI/API/CLI design, substantial architecture changes, or explicit `/edro-sdlc` requests | **Orchestrator** coordinates clean role subagents via `docs/` & `agents/context/` from **`Step 0` → `Step 8`**. Never merge `dev` with `qa` or `security`. |
| **Docs Mode** *(Reverse & Assisted)* | Existing codebase lacking specs/mockups (**Full Reverse-Docs**), or targeted specs/mockups (**Assisted Docs**) without editing code | **Read-only on source code**. Step 0 asks **(A) Variant** and **(B) Output Scope** → runs only needed doc role(s) → **`Gate 3`** → `audit-paths` → **`Step 8`**. |

```text
[Lite Mode]:  [0. Git & Onboarding (Mandatory)]
                 ├──▶ [4. Dev + Tests + audit-paths] ──┐
                 ├──▶ [5. Code Review direct] ─────────┼──▶ ✋ GATE 3 (Tech Lead Consultant — Always triggered):
                 ├──▶ [6. QA direct] ──────────────────┤       ├── Request changes / remediation ──▶ [4. Dev] / loop
                 └──▶ [7. Security direct] ────────────┘       ├── Trigger another step ──▶ [5] / [6] / [7]
                                                               └── Approve ("todo bien") ──▶ [8. Closure & Git]

[Docs Mode]:  [0. Variant + Output Scope: Full Reverse-Docs vs Assisted/Targeted | docs/ only vs +fases.md vs scratch]
                 ├─ Full Reverse-Docs ─▶ [product: prd.md] ─▶ [design: design.md + mockups/*] ─▶ [tech-lead: architecture.md (+ fases.md)]
                 └─ Assisted / Targeted ─▶ [Only requested doc/mockup/spec role(s) from scratch or target module]
                 ──▶ ✋ GATE 3 (Review docs & mockups) ─▶ [audit-paths] ─▶ [8. Closure / Git (if repo files written)]

[SDLC Mode]:  [0. Git & Onboarding] ─▶ [1. Product (prd.md)] ─▶ [2. Design (docs/*)] ─▶ ✋ GATE 1 (User approves mockups)
                 ─▶ [3. Tech Lead] ─▶ ✋ GATE 2 (if substantial) ─▶ [4. Dev + Step 4.4]
                 ─▶ [5. Review (5.1 auto <=2) → 5.2 ✋ GATE 3 (N rounds) → 5.3 Consolidate]
                 ─▶ [6. QA (<=2)] ─▶ ✋ GATE 4 (Security Opt-in) ─▶ [7. Security (<=2, optional)]
                 ─▶ [8. ✋ GATE 5: UAT + History + Explicit Git Consent]
```

## Quick Routing

| Intent | Mode & Path |
| :--- | :--- |
| Bugfix, minor refactor, or small feature | **Lite**: `Step 0` → `Step 4` ([roles/dev.md](roles/dev.md) + `4.4`) → **`Gate 3`** → `Step 8` |
| Standalone Code Review / QA / Security | **Lite**: `Step 0` → `Step 5` / `6` / `7` (no auto-edits) → **`Gate 3`** → `Step 8` |
| Close an already-reviewed task | **Lite**: `Step 4.4` → `Step 8` |
| New feature / UI, API, or CLI design | **SDLC**: `Step 0 → Step 8` (or `Step 0 → Step 3 → Step 8` if specs approved) |
| Document existing code or targeted mockups (`read-only`) | **Docs**: `Step 0 (Variant + Scope)` → needed doc role(s) → **`Gate 3`** → `Step 8` |

---

## Subagent Setup & Global Rules

Define/invoke clean role subagents on demand (`define_subagent` with `EnableWriteTools: true`, `EnableSubagentTools: false` + `invoke_subagent`), passing each subagent **its role file** plus **only the relevant resolved artifact paths**:

| Role | Prompt | Write Scope Boundary | Primary Output |
| :--- | :--- | :--- | :--- |
| `product` | [roles/product.md](roles/product.md) | Only `docs/specs/prd.md` | `docs/specs/prd.md` |
| `design` | [roles/design.md](roles/design.md) | Only `docs/specs/*` & `docs/mockups/*` | `design.md` + `docs/mockups/*` / API specs |
| `tech-lead` | [roles/tech-lead.md](roles/tech-lead.md) | Only `docs/specs/architecture.md`, `agents/context/fases.md`, `code-review.md` | `architecture.md`, `fases.md`, `code-review.md` (`PASS \| FAIL`) |
| `dev` | [roles/dev.md](roles/dev.md) | Full repo + scripts + `agents/context/fases.md` | Code, unit tests, `audit-paths` clean |
| `qa` | [roles/qa.md](roles/qa.md) | Only test execution + `agents/context/qa-report.md` (no code edits) | `qa-report.md` (`PASS \| FAIL`) |
| `security` | [roles/security.md](roles/security.md) | Only scanners + `agents/context/security-report.md` (no code edits) | `security-report.md` (`PASS \| FAIL`) |

- **Global Portability ([references/portability.md](references/portability.md))**: Applies to all 3 modes and all roles—never write hardcoded host paths (`C:\...`, `/Users/...`, `/home/...`, `file:///`) into repo code, scripts, tests, specs, or reports.
- **Resolved Artifact Root**: Resolved in Step 0 (repository root when repo onboarding is enabled, or `<Artifact Directory Path>/scratch/` when declined).
- **Orchestrator Boundary**: Subagents return artifacts/summaries to the Orchestrator; only the Orchestrator interacts with the user (`Gate 0`–`Gate 5`) and invokes the next subagent.
- **Fresh Verification**: Always launch `qa` and `security` as **fresh subagents**—never inheriting `dev`'s assumptions.
- **Lite Mode Gate 3 Rule**: Direct Lite entries (`Step 0 → 4 / 5 / 6 / 7`) always stop at **`Gate 3`** (regardless of `PASS` or `FAIL`) without autonomous remediation; from `Gate 3`, the user decides whether to remediate, trigger another step (`5`/`6`/`7`), or close (`Step 8`).

---

## Step 0: Git Preflight & Project Onboarding (`Gate 0` — Mandatory)

1. **Branch Safety Preflight**:
   - Run `git rev-parse --is-inside-work-tree`, `git branch --show-current`, and `git status --short`.
   - **HARD GATE**: If on `main` or `master` and files will be modified, **STOP** and ask the user to create/switch to a dedicated branch (or follow the active Git skill such as `edro-git`).
2. **Context Onboarding & Legacy Layout Check**:
   - Check for root `AGENTS.md`, `docs/` (`specs/`, `mockups/`), and `agents/context/`.
   - **Legacy spec layout**: If older paths exist (e.g., `agents/specs/architecture.md`, `agents/specs/arquitectura.md`, or `agents/specs/history.md` without `docs/specs/` or `agents/context/`), **STOP** and ask whether to **migrate** them to the standard layout (`docs/specs/` + `agents/context/`) or **respect** the existing paths for this session—never silently duplicate specs.
   - **Missing structure**: If neither `AGENTS.md` nor `agents/` exists, **STOP** and ask verbatim:
     > *"He notado que este proyecto aún no cuenta con `AGENTS.md` ni la estructura de contexto en `agents/`. ¿Deseas que los configure ahora para llevar el registro de fases, historial de cambios y arquitectura?"*
     - If approved, scaffold from [`resources/`](resources/). If declined, route all handoff artifacts under `<Artifact Directory Path>/scratch/`.
   - If already present, read `AGENTS.md`, current `agents/context/fases.md`, and the top of `agents/context/history.md`.
3. **Lite Mode Routing**: Jump directly to the user's target step (`4`, `5`, `6`, or `7`); ask if ambiguous.

---

## Step 1: Product Definition (`product`)
1. Invoke `product` to analyze the request and surface ambiguities; relay any open questions to the user before finalizing scope.
2. Produce `docs/specs/prd.md` with clear **In Scope**, **Out of Scope**, and testable **Acceptance Criteria**.

## Step 2: Design & Mockups (`design` + `Gate 1`)
1. Invoke `design` with `docs/specs/prd.md` following the mockups standard in [roles/design.md](roles/design.md) and templates in [`resources/mockups/`](resources/mockups/).
2. Store interactive mockups in `docs/mockups/`, API contracts in `docs/specs/`, and summarize them in `docs/specs/design.md`.
3. **✋ HARD GATE 1 (User Design Sign-off)**: Present design and mockups to the user; iterate with `design` (and `product` if scope shifts) until explicitly approved.

## Step 3: Architecture & Phase Planning (`tech-lead` + `Gate 2`)
1. Invoke `tech-lead` with `prd.md` and `design.md` to update `docs/specs/architecture.md` and plan phases in `agents/context/fases.md`.
2. **✋ GATE 2 (Tech Lead Consultant)**: For substantial features or architectural shifts, align on `architecture.md` and `fases.md` before coding.

## Step 4: Development & Change Handling (`dev`)
1. **Implementation**: Invoke `dev` with active phase tasks (in Lite Mode, execute [roles/dev.md](roles/dev.md) directly). Implement clean code + unit tests, update `agents/context/fases.md`, and return a progress report.
2. **Change Request Protocol**:
   - **Minor adjustment** *(contracts intact)*: `tech-lead` approves and `dev` applies directly.
   - **Contract-changing adjustment** *(scope, UI/API/CLI, architecture, or phases)*: pause affected code and sync impacted specs first (`product` → `prd.md`, `design` → `design.md`/`mockups` + quick `Gate 1`, `tech-lead` → `architecture.md`/`fases.md`).
3. **Portability & Test Gate (`Step 4.4`)**: Verify unit tests pass and `audit-paths` ([references/portability.md](references/portability.md)) exits `0`.
4. **Transition**: Proceed to **Step 5** (`5.1`) in SDLC Mode, or directly to **`Gate 3` (`5.2`)** in Lite Mode.

## Step 5: Code & Architecture Review (`tech-lead` + `Gate 3`)
Initialize `review_retry_count = 0`; track findings in `agents/context/code-review.md` ([resources/code-review.md](resources/code-review.md)).

1. **5.1 Autonomous Review (`tech-lead ⇄ dev`, `review_retry_count <= 2`)**:
   - `tech-lead` reviews `dev`'s diff against specs, `fases.md`, and stack standards (e.g., `edro-dev-*`).
   - *(Skipped auto-fix in Lite `Step 0 → 5`: go straight to `Gate 3`.)*
   - In SDLC Mode, on issues: increment `review_retry_count`; if `<= 2`, `dev` fixes + re-runs `Step 4.4` → `tech-lead` re-reviews; if `> 2`, **STOP** and escalate to **`Gate 3`**.
2. **5.2 ✋ HARD GATE 3: Tech Lead Consultant Review (`N` Human Iterations)**:
   - Present a concise technical summary (and any `5.1` escalation).
   - On consultant change requests: **reset `review_retry_count = 0`** → `tech-lead` logs changes in `code-review.md` → `dev` implements + `Step 4.4` → `tech-lead` verifies (`<= 2` retries) → return to **`Gate 3`**.
   - In Lite Mode, the user may also trigger full `Step 5`, `Step 6 (QA)`, or `Step 7 (Security)` from `Gate 3`.
3. **5.3 Consolidation on Sign-off (*"todo bien"*)**:
   - `tech-lead` marks `STATUS: PASS` in `code-review.md` and consolidates final decisions into `docs/specs/architecture.md` and `agents/context/fases.md` (syncing `design.md`/`prd.md` if external contracts shifted).
   - Proceed to **Step 6 (QA)** in SDLC Mode (or **Step 8** in Lite Mode unless Step 6/7 was requested).

## Step 6: QA Verification (`qa`, `Max Retries = 2`)
Initialize `qa_retry_count = 0`.
1. Launch a **fresh `qa` subagent** to run real integration/E2E checks against `prd.md` and `design.md` (or codebase contracts/test goals in Lite Mode) and write `agents/context/qa-report.md`.
2. **Verdict**:
   - **Lite direct (`Step 0 → 6`)**: follow the **Lite Mode Gate 3 Rule** above.
   - **SDLC / post-`Step 4`**: `PASS` → **Step 7 (`Gate 4`)**. `FAIL` → increment `qa_retry_count`; if `> 2`, **STOP** and escalate to Tech Lead Consultant (direction resets count to `0`); if `<= 2`, `tech-lead` triages → `dev` fixes (`Step 4.4`) → re-run fresh **Step 6 (`qa`)**.

## Step 7: Security Audit (`Gate 4 Opt-in` + `security`, `Max Retries = 2`)
1. **✋ GATE 4: Security Opt-in** *(skip prompt if user explicitly requested Step 7)*:
   > *"QA ha finalizado con `STATUS: PASS`. ¿Deseas que ejecute la auditoría de Seguridad (`Step 7: security`) o pasamos directo al cierre y entrega (`Step 8`)?"*
   - If declined, go to **Step 8**.
2. **Audit**: Initialize `security_retry_count = 0`; launch a **fresh `security` subagent** to run scanners + manual hardening review and write `agents/context/security-report.md`.
3. **Verdict**:
   - **Lite direct (`Step 0 → 7`)**: follow the **Lite Mode Gate 3 Rule** above.
   - **SDLC / post-`Step 4`**: `PASS` → **Step 8**. `FAIL` → increment `security_retry_count`; if `> 2`, **STOP** and escalate (direction resets count to `0`); if `<= 2`, `tech-lead` triages → `dev` fixes (`Step 4.4`) → re-run **Step 6 (`qa`)** *(if Step 6 ran)* → re-run fresh **Step 7 (`security`)**.

## Step 8: UAT Delivery, Context Closure & Git Consent (`Gate 5`)
1. **Context Retention** *(when `agents/context/` exists)*: prepend completed milestone to `agents/context/history.md` (reverse chronological, relative links, verified commands) and mark completed phases `🟢` in `agents/context/fases.md`.
2. **Final Portability Check**: Confirm `audit-paths` exits `0` after final doc/context edits.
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
3. **Closure**: Review at **`Gate 3`** → run `audit-paths` (`Step 4.4`) → **Step 8** (update `history.md` only if Option 2; Git consent only if repo files were written).

---

## Quick Reference & Scaffolding Mapping

- **Roles**: [`roles/`](roles/) (`product.md`, `design.md`, `tech-lead.md`, `dev.md`, `qa.md`, `security.md`)
- **Portability**: [references/portability.md](references/portability.md) · **Audit**: [scripts/audit-paths.ps1](scripts/audit-paths.ps1), [scripts/audit-paths.sh](scripts/audit-paths.sh)

| Target Path | Template Source | Owner Role | Update Protocol |
| :--- | :--- | :--- | :--- |
| `AGENTS.md` | [resources/AGENTS.template.md](resources/AGENTS.template.md) | Orchestrator | Copy as repo root `AGENTS.md`; update on repo-wide contract changes. |
| `docs/specs/prd.md` | [resources/prd.md](resources/prd.md) | `product` | Step 1 or Docs Mode. |
| `docs/specs/design.md` | [resources/design.md](resources/design.md) | `design` | Step 2 or Docs Mode alongside `docs/mockups/` & API contracts. |
| `docs/mockups/*` | [`resources/mockups/`](resources/mockups/) | `design` | Copy base shell + create only project-applicable `screens/NN-*.html` per [roles/design.md](roles/design.md). |
| `docs/specs/architecture.md` | [resources/architecture.md](resources/architecture.md) | `tech-lead` | Step 3 / Docs Mode; consolidated at `Gate 3`. |
| `agents/context/fases.md` | [resources/fases.md](resources/fases.md) | `tech-lead` / `dev` | Track `🟢` / `🟡` / `⚪`; consolidated at `Gate 3`, closed in Step 8. |
| `agents/context/code-review.md` | [resources/code-review.md](resources/code-review.md) | `tech-lead` | Active log during Step 5 + `Gate 3`; `STATUS: PASS` on approval. |
| `agents/context/history.md` | [resources/history.md](resources/history.md) | `dev` / Orchestrator | Prepend milestone at top (reverse chronological) in Step 8. |
| `agents/context/qa-report.md` | [resources/qa-report.md](resources/qa-report.md) | `qa` | Step 6 (`STATUS: PASS \| FAIL`). |
| `agents/context/security-report.md` | [resources/security-report.md](resources/security-report.md) | `security` | Step 7 when opted in at `Gate 4` (`STATUS: PASS \| FAIL`). |
