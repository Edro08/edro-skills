# Go Conventions, Hexagonal Architecture & Testing Standards

Canonical Go engineering conventions for microservices, CLI tools, and libraries developed with Edro.

---

## 1. Project Layout & Hexagonal Boundaries (`ports` + flat `adapters`)

For backend microservices (such as projects derived from `go-template`), enforce strict hexagonal boundaries with a **flat `adapters/` layer** (no `in/` or `out/` nesting). *(Standalone CLI tools or shared libraries may use a flatter `cmd/` + `internal/` layout when full hexagonal layering is unnecessary).*

```text
cmd/
├── main.go                       # Root context, OS signals, config/logger boot, HTTP server & graceful shutdown
└── app/                          # Composition Root (sole place assembling concrete implementations)

internal/
├── health/                       # Liveness, readiness, and startup probes
└── <context>/                    # Business bounded context (replace placeholder names like `example`)
    ├── application/
    │   └── <usecase>/            # Feature/workflow orchestration (`service.go`)
    ├── domain/
    │   ├── model/                # Entities, value objects, aggregates, domain errors, invariants
    │   └── ports/                # Interfaces required by domain or application
    └── adapters/                 # Flat concrete implementations (no `in/` or `out/` nesting)
        ├── handler/              # Inbound protocol adapters (`http/`, `grpc/`, `soap/`, `graphql/`)
        ├── storage/              # Persistence & object adapters (`database/`, `s3/`, `redis/`, `filesystem/`)
        ├── client/               # Outbound external API/service clients (`rest/`, `soap/`, `graphql/`)
        └── messaging/            # Broker producers & consumers (`kafka/`, `rabbitmq/`, `pubsub/`)

kit/
├── constants/                    # Stable cross-cutting technical constants (not domain values)
└── utils/                        # Small generic technical helpers (never duplicate `go-utils`)
```

### Mandatory Dependency & Role Rules
- **`domain`**: Must never import `adapters`, `cmd`, or transport/persistence SDKs.
- **`application/<usecase>`**: Depends only on `domain` and port interfaces. Must not expose HTTP, SOAP, GraphQL, or broker DTOs. Declare interfaces close to the consumer (in `domain/ports` or in the consuming `application` package when ownership is clearer).
- **Adapter responsibilities (`handler` vs `storage` vs `client` vs `messaging`)**:
  - `adapters/handler`: Exposes application capabilities over a protocol and invokes use cases (must never access `storage` or `client` directly).
  - `adapters/storage`: Persists or reads owned data/objects (SQL databases, S3, Redis, SFTP, filesystem) implementing a port.
  - `adapters/client`: Consumes external third-party or remote services/APIs (REST, SOAP, GraphQL) implementing a port.
  - `adapters/messaging`: Broker producers and consumers; consumers delegate business rules to application use cases.
- **`cmd/app` (Composition Root)**: Sole package allowed to wire concrete `adapters` into `application` use cases and `handler` routes; fail fast on initialization errors instead of passing `nil` dependencies.
- **`kit`**: Technical-only packages; must never import `internal`. (If service-wide infrastructure grows beyond simple helpers, prefer `internal/platform/` over bloating `kit/`).

---

## 2. Static Linting & Code Rules (`.golangci.yaml`)

- When `.golangci.yaml` exists in the repository, read it **before** writing or modifying Go code and treat its enabled linters and thresholds as the source of truth.
- Standard microservice baseline (`revive`, `staticcheck`, `gosec`):
  - `function-length`: max `50` statements/lines.
  - `argument-limit`: max `4` input parameters (group cohesive dependencies into an `Options` struct when needed).
  - `function-result-limit`: max `2` return values.
  - `cognitive-complexity`: max `10`.
  - `inefficient-map-lookup`: avoid redundant two-step map lookups.
- **Never** disable, bypass (`//nolint`), or weaken a linter rule merely to force code to pass. If a rule conflicts with a requirement, explain the trade-off and propose the smallest clean refactor.
- Run `golangci-lint run` after code changes whenever the binary is available in the environment.

---

## 3. Error Handling, Logging & Lifecycle

- **Errors**:
  - Wrap errors with context at boundary crossings: `fmt.Errorf("load user %s: %w", id, err)`.
  - Inspect sentinel/typed errors with `errors.Is` and `errors.As`.
  - Keep error strings lowercase without trailing punctuation; map domain errors to transport status codes inside `adapters/handler`.
- **Configuration & Logging**:
  - When `github.com/edro08/go-utils` is present in `go.mod`, always inject `config.IConfig` and `logger.ILogger` interfaces rather than concrete structs (see [go-utils.md](go-utils.md)).
  - Otherwise, default to the standard library's structured `log/slog`. Never log secrets, tokens, passwords, or raw credentials.
- **Concurrency & Graceful Shutdown**:
  - Pass `ctx context.Context` as the first parameter on all I/O, DB, HTTP, and messaging operations.
  - Handle OS termination signals via `signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)`.
  - Coordinate shutdown with a bounded timeout context: disable keep-alives, call `http.Server.Shutdown(shutdownCtx)`, and wait on `sync.WaitGroup` / `errgroup` for background workers before closing loggers/connections.

---

## 4. Testing, SQL Mocking & Coverage Standards

- **General Test Conventions**:
  - **Placement**: Keep tests in the same package by default; use an external `<pkg>_test` package when testing public API contracts or avoiding import cycles.
  - **Naming**: Use `Test_<Receiver>_<MethodName>` or `Test<FunctionName>`.
  - **Context**: Prefer `t.Context()` (Go 1.24+) for test contexts; attach context values only when required by the behavior under test.
  - **Table-driven tests**: Use table-driven subtests (`t.Run`) when testing related input/output variations; keep separate test functions when setup differs substantially.
- **Mocks & Integration Boundaries**:
  - **Domain / Application**: Mock port interfaces or function dependencies (using existing project mocks or `testify/mock` when already used in the module).
  - **HTTP / REST Client Adapters (`adapters/client`)**: Use `net/http/httptest.NewServer` to exercise the real HTTP client request, serialization, status codes, headers, and error paths instead of mocking the HTTP client.
  - **SQL Storage Adapters (`adapters/storage`, `database/sql`)**: Use `github.com/DATA-DOG/go-sqlmock` — never connect to a real database in unit tests:
    - Create the mock DB inside each test function and `defer db.Close()`.
    - Configure SQL expectations per table case (`setup func(sqlmock.Sqlmock)`), wrapping queries with `regexp.QuoteMeta(...)` and asserting exact arguments via `WithArgs(...)`.
    - Cover happy paths and failure paths: single/multiple rows, `sql.ErrNoRows`, scan errors, affected rows (`sqlmock.NewResult`), execution errors, and context cancellation.
    - For transactions, verify the full lifecycle: `ExpectBegin` -> query/exec -> `ExpectCommit` (or `ExpectRollback` on failure, plus commit/rollback errors).
    - Always assert `mock.ExpectationsWereMet()` at the end of each case, and **never** call `t.Parallel()` across subtests sharing the same `sqlmock` DB instance.
- **Validation & Coverage Hygiene**:
  ```bash
  go vet ./...
  go test -race ./...
  go test ./... -coverprofile=coverage.out
  ```
  - Always remove any temporary `coverage.out` generated during validation before finishing (never delete pre-existing user-owned files).
  - Report executed commands, pass/fail status, measured coverage percentage, and any unreachable/uncovered paths preventing 100% coverage.
