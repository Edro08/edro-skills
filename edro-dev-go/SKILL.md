---
name: edro-dev-go
description: >-
  Edro's Go development conventions, hexagonal microservice architecture
  (ports & flat adapters), SOLID principles in idiomatic Go, .golangci.yaml
  linting rules, shared library integration patterns, error handling,
  concurrency, and testing standards (go-sqlmock, httptest, coverage). Use when
  creating, refactoring, reviewing, or testing Go modules, CLI tools, MCP
  servers, or backend services.
---

# Edro Go Development Standards

Base skill defining idiomatic Go engineering practices, hexagonal microservice boundaries (*Ports & Adapters*), testing conventions, and shared library integration guides for projects developed with Edro.

---

## Core Go Pillars

> **Greenfield vs. Existing / Legacy Repos**: Apply the full hexagonal layout (`cmd/bootstrap/app/`, `kit/errs/`, `adapters/`) on new services (`go-template`). On existing or legacy repositories, **respect the repository's established folder structure, libraries, and conventions** — apply compatible idioms (`%w` wrapping, `context.Context`, focused tests) without introducing `kit/`, `swag`, or structural rewrites unless explicitly requested.

1. **Idiomatic & Simple Go**: Prefer standard library solutions (`net/http`, `database/sql`, `log/slog`, `errors`, `context`) and documented libraries under `references/libraries/` (when present in `go.mod`) over heavy frameworks or redundant wrappers.
2. **Hexagonal Boundaries & SOLID in Go**: Restrict `cmd/` to lifecycle and dependency wiring (`cmd/bootstrap/app`), keep `domain` pure, organize adapters flat under `adapters/`, and apply SOLID idiomatically via small consumer-side interfaces and composition ([references/architecture.md](references/architecture.md)).
3. **Explicit Error & Linter Discipline**: Use sentinel errors split by ownership (`domain/model/errors.go` vs. `kit/errs/errors.go`), wrap with `%w`, keep messages lowercase, and honor `.golangci.yaml` limits (`revive`, `staticcheck`, `gosec`) without bypassing rules ([references/errors.md](references/errors.md)).
4. **Context & Resource Lifecycle**: Propagate `context.Context` as the first parameter on I/O, DB, and network calls; use `t.Context()` in tests; coordinate graceful shutdown across HTTP servers and `sync.WaitGroup` workers.
5. **Path-Agnostic & Portable**: Never hardcode host paths; resolve runtime paths from `os.Executable()`, flags, env vars, or relative config paths.

---

## Pre-Delivery Go Verification Gate

Before marking a Go task complete (or handing off to QA in `edro-sdlc`):

```bash
go vet ./...
go test -race -coverprofile=coverage.out ./...
```

- Run race detection and coverage in a single pass; if `cgo`/`gcc` is unavailable on the host, fall back to `go test -coverprofile=coverage.out ./...` and state explicitly that `-race` could not run.
- Remove temporary `coverage.out` after inspecting/reporting coverage (never delete pre-existing user files).
- Run `golangci-lint run` (when `.golangci.yaml` / tool is available) and `govulncheck ./...` when auditing dependencies.

---

## Bulk Repo Scripts (Multi-Service)

Run bundled PowerShell scripts via `powershell -NoProfile -ExecutionPolicy Bypass -File "<path-to-this-skill>/scripts/<script>"`. Read the script's `.md` guide on demand for flags and examples:

| Task | Script | Docs |
| --- | --- | --- |
| Audit or remediate vulnerabilities (`govulncheck`) across Go repos | `scripts/fix-go-vulns.ps1` | [scripts/fix-go-vulns.md](scripts/fix-go-vulns.md) |
| Run `go vet` + `go test` across Go repos and generate a Markdown report | `scripts/test-go-repos.ps1` | [scripts/test-go-repos.md](scripts/test-go-repos.md) |

- **Large Go Fleets (>10 repos)**: Follow the 2-phase strategy in [scripts/fix-go-vulns.md](scripts/fix-go-vulns.md) — run `fix-go-vulns.ps1` first with `-Jobs 4` (and `-Resume` if interrupted) to clear `Clean`/`Fixed` repos with 0 LLM tokens, then dispatch bounded subagent waves (**max 5 repos/subagent, max 5 concurrent subagents**) only for services listed under `Needs AI / Manual Follow-up`.
- Never auto-commit or push changes; follow `edro-git` for branch and commit confirmation.

---

## Reference Guides (Load on Demand)

### Core & Layers

- [references/architecture.md](references/architecture.md): Hexagonal package layout (`domain/ports` + flat `adapters/{handler, storage, client/<service>, messaging}`), **SOLID** principles in Go, `.golangci.yaml` rules, and logging/lifecycle patterns.
- [references/errors.md](references/errors.md): Sentinel error taxonomy & locations (`domain/model/errors.go` vs. `kit/errs/errors.go`), cross-layer wrapping flow, templates, and HTTP status mapping.
- [references/layers/cmd.md](references/layers/cmd.md): Process bootstrap (`cmd/main.go`, `cmd/bootstrap/bootstrap.go`), graceful shutdown with LIFO resource cleanup, and Composition Root (`cmd/bootstrap/app/`).
- [references/layers/domain.md](references/layers/domain.md): Purity rules, aggregate constructors, invariants, sentinel errors, and segregated `domain/ports`.
- [references/layers/application.md](references/layers/application.md): Use-case package layout (`application/<usecase>`), `Options` constructors, orchestration, and compensation rules.
- [references/layers/adapters/handler.md](references/layers/adapters/handler.md): Inbound protocol handlers (`http/`, `grpc/`), DTO pairing, input hardening, and error mapping.
- [references/layers/adapters/storage.md](references/layers/adapters/storage.md): Owned storage adapters (`mysql/`, `postgres/`, `memory/`, `redis/`, `s3/`), one repo per table/resource, SQL logging, and Canonical Storage Skeleton.
- [references/layers/adapters/client.md](references/layers/adapters/client.md): Service-scoped outbound clients (`client/<service>/`), REST/SOAP logging, error translation, and Canonical Client Skeleton.
- [references/layers/adapters/messaging.md](references/layers/adapters/messaging.md): Broker producers & consumers (`kafka/`, `rabbitmq/`, `pubsub/`).
- [references/layers/kit.md](references/layers/kit.md): Cross-cutting technical kit (`kit/constants/`, `kit/errs/`, `kit/utils/`) boundaries and helper contracts.
- [references/testing.md](references/testing.md): Table-driven tests, `t.Context()`, `httptest`, `go-sqlmock` expectations, and coverage hygiene.

### Libraries (`references/libraries/`)

Load only when the corresponding module appears in `go.mod`:

| Module (`go.mod`) | Guide | Scope |
| --- | --- | --- |
| `github.com/edro08/go-utils` | [references/libraries/go-utils.md](references/libraries/go-utils.md) | `config`, `logger`, `cors`, `jwt`, `cipher`, `client/{rest,soap}` |
