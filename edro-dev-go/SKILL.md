---
name: edro-dev-go
description: >-
  Edro's Go development conventions, hexagonal microservice architecture
  (ports & flat adapters), .golangci.yaml linting rules, go-utils integration
  patterns, error handling, concurrency, and testing standards (go-sqlmock,
  httptest, coverage). Use when creating, refactoring, reviewing, or testing Go
  modules, CLI tools, MCP servers, or backend services.
---

# Edro Go Development Standards

Base skill defining idiomatic Go engineering practices, hexagonal microservice boundaries (*Ports & Adapters*), testing conventions, and `github.com/edro08/go-utils` integration for projects developed with Edro.

---

## Core Go Pillars

1. **Idiomatic & Simple Go**: Prefer standard library solutions (`net/http`, `database/sql`, `log/slog`, `errors`, `context`) and `github.com/edro08/go-utils` (when present in `go.mod`) over heavy frameworks or redundant wrappers.
2. **Hexagonal Boundaries (`ports` + flat `adapters`)**: Keep `cmd/` restricted to lifecycle and dependency wiring (`cmd/app` Composition Root); keep `domain` pure; organize concrete implementations flat under `adapters/{handler, storage, client, messaging}` without `in/`/`out/` nesting ([ref/conventions.md](ref/conventions.md)).
3. **Explicit Error & Linter Discipline**: Wrap errors with context (`fmt.Errorf("...: %w", err)`), keep messages lowercase, and honor `.golangci.yaml` limits (`revive`, `staticcheck`, `gosec`) without bypassing rules.
4. **Context & Resource Lifecycle**: Propagate `context.Context` as the first parameter on I/O, DB, and network calls; use `t.Context()` in tests; coordinate graceful shutdown across HTTP servers and `sync.WaitGroup` workers.
5. **Path-Agnostic & Portable**: Never hardcode host paths; resolve runtime paths from `os.Executable()`, flags, env vars, or relative config paths.

---

## Pre-Delivery Go Verification Gate

Before marking a Go task complete (or handing off to QA in `edro-sdlc`):

```bash
go vet ./...
go test -race ./...
go test ./... -coverprofile=coverage.out
```

- Remove temporary `coverage.out` after inspecting/reporting coverage (never delete pre-existing user files).
- Run `golangci-lint run` (when `.golangci.yaml` / tool is available) and `govulncheck ./...` when auditing dependencies.

---

## Bulk Go Vulnerability Audit & Remediation

When the user asks to scan or fix Go vulnerabilities across multiple services/repositories:

1. Run the bundled PowerShell script (defaults to `-Audit` mode and writes `go-vulns-report.md` to minimize token usage):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-this-skill>/scripts/fix-go-vulns.ps1" -Path "." -Audit
   ```
2. Add `-Fix` to automatically upgrade vulnerable third-party dependencies with a `fixed_version` (`go get` + `go mod tidy`), run `go vet` / `go test`, and re-scan:
   - `-FixStdlib`: also upgrade `go@<fixed_version>` when `govulncheck` reports `stdlib` vulnerabilities.
   - `-GoVersion <ver>`: run `go mod tidy -go=<ver>` across matching repos to pin/bump the Go directive.
   - `-UpgradeAll`: run `go mod tidy` + `go get -u ./...` + `go mod tidy` instead of surgical dependency upgrades.
   - `-Services svc-1,svc-2`: target specific Go service folders.
   - `-InstallTool`: auto-install `govulncheck` if not present.
   - `-Race` / `-SkipTests`: control test verification after upgrading.
   - `-OutFile <path.md>` / `-Console`: customize report output.
3. Never auto-commit or push changes; follow `edro-git` for branch and commit confirmation.

---

## Bulk Go Verification (`go vet` + `go test`)

When the user asks to run `go vet` and `go test` across multiple Go services:

1. Run the bundled PowerShell script (writes `go-tests-report.md` with summary table and failure details only for failed services):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-this-skill>/scripts/test-go-repos.ps1" -Path "."
   ```
2. Optional flags: `-Race` (`go test -race ./...`), `-SkipVet`, `-Services svc-1,svc-2`, `-OutFile <path.md>`, `-Console`, `-Depth 2`.

---

## Reference Guides (Load on Demand)

- [ref/conventions.md](ref/conventions.md): Hexagonal package layout (`domain/ports` + flat `adapters/{handler, storage, client, messaging}`), `.golangci.yaml` rules, lifecycle/shutdown patterns, `go-sqlmock` & `httptest` rules, and coverage hygiene.
- [ref/go-utils.md](ref/go-utils.md): Verified interfaces and usage patterns for `github.com/edro08/go-utils` (`config.IConfig`, `logger.ILogger`, `cors.CorsMiddleware`, `jwt`, and `cipher/{aesgcm,aescbc,rsa}`). Read whenever `go-utils` appears in `go.mod`.
