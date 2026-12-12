---
name: edro-git
description: >-
  Edro's Git workflow conventions, dedicated working branch rules,
  branch-prefixed commit message formatting (`<branch> <description>`),
  mandatory explicit user confirmation before committing or pushing, and
  multi-repo fetch/branch inventory utilities. Use when creating branches,
  staging changes, drafting commit messages, executing Git commit/push
  operations, or fetching/listing branches across one or more services.
---

# Edro Git Workflow & Commit Conventions

Use this skill when managing branches, preparing changes, drafting commit messages, and performing Git operations across any repository.

---

## 1. Branching Workflow (Preflight Gate)

- **Active branch check**: Always inspect the active branch before making changes:
  ```bash
  git branch --show-current
  ```
- **Protected branches**: Never develop or commit directly on `main` or `master` (except when the user explicitly overrides, e.g., initial bootstrap commit).
- **Dedicated working branches**: Work must occur on a dedicated branch (`feat/<slug>`, `fix/<slug>`, `TASK-<id>`, `chore/<slug>`).
- **Gate behavior**: If the repository is currently on `main` or `master`, pause and ask the user whether to create/switch to a dedicated branch before editing code.

---

## 2. Mandatory Commit Message Format

Unless the repository explicitly defines another standard (such as Conventional Commits in a team repo), every commit message **MUST** start with the exact name of the active branch, followed by a single space and a concise description written in the imperative or present tense (no colon `:`):

```text
"<branch-name> <change description>"
```

- **No Co-Authors**: Agents are **STRICTLY PROHIBITED** from adding `Co-authored-by:` trailers or any co-author attribution to commit messages.

### Examples by Branch Type

- **Task branch (`TASK-...`)**:
  - Branch: `TASK-001`
  - Commit: `"TASK-001 implement health checks for database"`
- **Feature branch (`feat/...`)**:
  - Branch: `feat/integrate-go-utils`
  - Commit: `"feat/integrate-go-utils add git convention skill and register in agent instructions"`
- **Bugfix branch (`fix/...`)**:
  - Branch: `fix/read-timeout`
  - Commit: `"fix/read-timeout adjust server timeout to prevent early disconnect"`

---

## 3. Explicit User Confirmation (Golden Rule)

1. **Never commit or push automatically**:
   - Agents must **NEVER** run `git commit` or `git push` autonomously or as part of an automated chain.
2. **Prepare the working tree**:
   - Inspect `git branch --show-current` and `git status --short`, stage/verify changes as needed, and present the proposed commit message.
3. **Wait for explicit user instruction**:
   - Only run `git commit` (and `git push` if requested) when the user explicitly instructs it (e.g., *"commit"*, *"haz el commit"*, *"commit and push"*).

---

## 4. Multi-Repo Scripts (Load Docs on Demand)

Run bundled PowerShell scripts via `powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-this-skill>/scripts/<script>"`. Read each script's `.md` guide on demand for full flags and examples:

| Task | Script | Key Flags | Docs |
| --- | --- | --- | --- |
| Fetch remotes & generate branch inventory (`branches-report.md`) | `scripts/fetch-branches.ps1` | `-Jobs 6`, `-Services`, `-NoFetch`, `-Console` | [scripts/fetch-branches.md](scripts/fetch-branches.md) |
| Safely `git pull --ff-only` across repos (`pull-report.md`) | `scripts/pull-repos.ps1` | `-DryRun`, `-Jobs 6`, `-Stash`, `-ReportFile` | [scripts/pull-repos.md](scripts/pull-repos.md) |
| Switch branches across repos (`switch-report.md`) | `scripts/switch-branches.ps1` | `-DryRun`, `-TargetMain`, `-Branch`, `-Pull`, `-Stash` | [scripts/switch-branches.md](scripts/switch-branches.md) |
| Clean merged `[gone]` local branches (`clean-branches-report.md`) | `scripts/clean-branches.ps1` | `-DryRun`, `-Services`, `-NoFetch` | [scripts/clean-branches.md](scripts/clean-branches.md) |
| Create branch + open Draft MR/PR (`glab`/`gh` or REST fallback) | `scripts/bulk-branch-mr.ps1` | `-DryRun`, `-FromMain`, `-NewBranch`, `-NoDraft` | [scripts/bulk-branch-mr.md](scripts/bulk-branch-mr.md) |

- Always preview mutating scripts (`switch-branches`, `clean-branches`, `bulk-branch-mr`, `pull-repos`) with `-DryRun` first on large workspaces.
- For large fleets (`>10` repos), pass `-Jobs 6` (or `4`–`8`) to `fetch-branches.ps1` and `pull-repos.ps1` to parallelize network I/O; keep `bulk-branch-mr.ps1` sequential to avoid GitLab/GitHub API rate limits.

---

## 5. UTF-8 Encoding for PR/MR Titles & Descriptions (Windows PowerShell)

On Windows PowerShell 5.1, passing non-ASCII characters (accents, `ñ`, `¿`, `¡`, emojis) inline inside a command string corrupts them into mojibake or replacement characters (`U+FFFD`) when creating or updating GitHub PRs / GitLab MRs.

- **Never inline non-ASCII PR/MR bodies in PowerShell command strings**: Always write the Markdown body to a temporary/scratch UTF-8 file first (e.g., via `write_file`).
- **When using `gh` / `glab` CLIs**: Pass the file via `--body-file <path>` (`gh`) or `--description` read as UTF-8.
- **When calling GitHub / GitLab REST APIs from PowerShell**:
  1. Read the file explicitly as UTF-8:
     ```powershell
     $prBody = [System.IO.File]::ReadAllText("<path>", [System.Text.Encoding]::UTF8)
     ```
  2. Encode the JSON payload as UTF-8 bytes and set `charset=utf-8`:
     ```powershell
     -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) -ContentType "application/json; charset=utf-8"
     ```
  3. Verify the API response contains no replacement character (`$res.body -match [char]0xFFFD` must be `False`).
