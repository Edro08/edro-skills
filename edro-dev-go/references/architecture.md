# Go Architecture, SOLID Principles & Engineering Rules

Canonical Go architectural boundaries, SOLID idioms, linting standards, error handling, and lifecycle rules for microservices, CLI tools, and libraries developed with Edro.

---

## 1. Project Layout & Hexagonal Boundaries (`ports` + flat `adapters`)

For backend microservices (such as projects derived from `go-template`), enforce strict hexagonal boundaries with a **flat `adapters/` layer** (no `in/` or `out/` nesting). *(Standalone CLI tools or shared libraries may use a flatter `cmd/` + `internal/` layout when full hexagonal layering is unnecessary).*

```text
cmd/
├── main.go                       # Thin entry point: calls bootstrap.Run()
└── bootstrap/
    ├── bootstrap.go              # Signals, config/logger boot, shared pools, HTTP server & graceful shutdown
    └── app/                      # Composition Root (app.go, common.go, <context>.go — sole wiring package)

internal/
├── health/                       # Liveness, readiness, and startup probes
└── <context>/                    # Business bounded context (replace placeholder names like `example`)
    ├── application/
    │   └── <usecase>/            # Feature/workflow orchestration (`service.go`)
    ├── domain/
    │   ├── model/                # Entities, value objects, aggregates, domain errors, invariants
    │   └── ports/                # Segregated interfaces required by domain or application
    └── adapters/                 # Flat concrete implementations (no `in/` or `out/` nesting)
        ├── handler/              # Inbound protocol adapters (`http/`, `grpc/`, `soap/`, `graphql/`)
        ├── storage/              # Owned persistence & object adapters (`mysql/`, `postgres/`, `memory/`, `s3/`, `redis/`)
        ├── client/               # Outbound external service clients organized by service (`<service>/`, e.g. `inventory/`)
        └── messaging/            # Broker producers & consumers (`kafka/`, `rabbitmq/`, `pubsub/`)

kit/
├── constants/                    # Stable cross-cutting technical constants (not domain values)
├── errs/                         # Cross-cutting technical sentinel errors
├── client/                       # Optional: custom generic technical clients (rest/, soap/, ssh/, aws/ — zero business logic)
└── utils/                        # Small generic technical helpers (stdlib + kit/errs only)
```

### Mandatory Dependency & Role Rules
- **`domain`**: Must never import `application`, `adapters`, `cmd`, or transport/persistence SDKs.
- **`application/<usecase>`**: Depends only on `domain` and narrow port interfaces. Must not expose HTTP, SQL, SOAP, GraphQL, or broker DTOs.
- **Adapter responsibilities**:
  - `adapters/handler`: Inbound protocol exposure; translates requests/responses and maps domain errors to status codes. Must never access `storage` or `client` directly. Avoid "God Handlers": when a context grows beyond ~3 endpoints or has independent operations, split into focused per-operation handler structs (`<op>.go`, `<op>_dto.go`, `<op>_test.go`) inside the protocol package with a near-zero, transport-only `common.go` (never sharing per-endpoint error mappings or business logic; see [layers/adapters/handler.md](layers/adapters/handler.md)).
  - `adapters/storage`: Persists or reads owned data/objects (`mysql/`, `postgres/`, `memory/`, `s3/`, `redis/`) implementing a storage port (one repository per table/resource for SRP/OCP).
  - `adapters/client/<service>`: Consumes an external third-party or remote service organized **by service** (e.g., `client/inventory/`), choosing REST/SOAP/gRPC internally to avoid package name collisions and isolate DTOs.
  - `adapters/messaging`: Broker producers and consumers; consumers delegate business rules to application use cases.
- **`cmd/main.go` / `cmd/bootstrap/` & `cmd/bootstrap/app/` (Composition Root)**: See [layers/cmd.md](layers/cmd.md). Initialize shared infrastructure resources **once** in `cmd/bootstrap/bootstrap.go` (or `cmd/main.go` in flatter repos) — config, logger, DB connection pools, shared HTTP/SOAP client pools — own their LIFO graceful shutdown (`sc.closers`), and pass them via `app.Options` into `app/`. Never open DB pools (`sql.Open`) or create shared transport clients (`rest.New`/`soap.New`) inside `app/`. Wire each bounded context in an unexported `register<Context>(ao Options) error` (`order.go`, `ticket.go`) as a **flat top-down orchestrator** (adapters → use cases → handler + explicit routes), and call `healthHandler.MarkStartupReady()` **last** in `Initializer` after every business module succeeds.
- **`kit`**: See [layers/kit.md](layers/kit.md). Technical-only packages (`constants/`, `errs/`, `utils/`, and optionally `client/<tech>/` for custom generic REST/SOAP/SSH/AWS clients with zero business logic); must never import `internal` or `cmd`, and never duplicate shared libraries in `go.mod`. Keep `kit/utils/` strictly limited to stdlib + `kit/errs` (never import transport clients, DB drivers, or loggers), split by topic (`uuid.go`, `validate.go`, `http.go`). Under `internal/`, always organize by bounded context (`internal/<context>/`, plus `internal/health/`) — never introduce a generic `internal/platform/` dumping ground.

---

## 2. SOLID Principles in Idiomatic Go

Apply **SOLID** pragmatically in Go without Java-style boilerplate or speculative abstractions:

- **S — Single Responsibility Principle (SRP)**:
  - Each package, struct, and function has one clear reason to change.
  - Keep HTTP DTO mapping (`adapters/handler`), business orchestration (`application/<usecase>`), domain invariants (`domain/model`), SQL persistence (`adapters/storage`), and wiring (`cmd/bootstrap/app`) strictly separated.
- **O — Open/Closed Principle (OCP)**:
  - Extend behavior by defining small behavioral interfaces and composing structs/options rather than editing sprawling `switch` or `if/else` chains across layers.
  - Add new external implementations (e.g., `storage/database` alongside `storage/memory`, or a new provider under `adapters/client/<service>`) without modifying `domain` or `application`.
- **L — Liskov Substitution Principle (LSP)**:
  - Every concrete implementation of a port must honor the exact behavioral contract expected by callers: same domain sentinel errors (e.g., `model.ErrOrderNotFound`), same `context.Context` cancellation semantics, and defensive isolation (never leaking mutable internal state).
- **I — Interface Segregation Principle (ISP)**:
  - Define small, focused interfaces on the **consumer side** (or segregated in `domain/ports`, e.g., `OrderReader` vs `OrderWriter`; narrow `CreateUseCase`/`GetUseCase`/`CancelUseCase` in `adapters/handler`) instead of monolithic "god interfaces".
  - Never force a use case or test stub to implement methods it does not call.
- **D — Dependency Inversion Principle (DIP)**:
  - High-level `domain` and `application` policies depend only on abstractions (port interfaces), never on concrete `storage`, `client`, or `go-utils` concrete structs.
  - Concrete dependencies are instantiated and injected exclusively at the Composition Root (`cmd/bootstrap/app`).

---

## 3. Static Linting & Code Rules (`.golangci.yaml`)

- When `.golangci.yaml` exists in the repository, read it **before** writing or modifying Go code and treat its enabled linters and thresholds as the source of truth.
- Standard microservice baseline (`revive`, `staticcheck`, `gosec`):
  - `function-length`: max `50` statements/lines.
  - `argument-limit`: max `4` input parameters (group cohesive dependencies into an `Options` struct when needed).
  - `function-result-limit`: max `3` return values (group larger multi-field results into a small struct when needed).
  - `cognitive-complexity`: max `10`.
  - `inefficient-map-lookup`: avoid redundant two-step map lookups.
- **Function Signature Rules**:
  - Max `4` input parameters and max `3` return values per function.
  - Pass `ctx context.Context` as the first parameter on main/operation functions (`application` `Execute`, `ports`, `storage`, `client`, `messaging`, workers) when cancellation, deadlines, tracing, logging, or I/O apply; omit `ctx` whenever it adds no value (e.g., pure domain logic, DTO mappers, or stateless computations).
- **Never** disable, bypass (`//nolint`), or weaken a linter rule merely to force code to pass. If a rule conflicts with a requirement, explain the trade-off and propose the smallest clean refactor.
- Run `golangci-lint run` after code changes whenever the binary is available in the environment.

---

## 4. Error Handling, Logging & Lifecycle

- **Errors**:
  - Always use sentinel errors divided by ownership (`internal/<context>/domain/model/errors.go` for pure business rules vs. `kit/errs/errors.go` for cross-cutting technical/validation sentinels), wrap with `%w`, inspect with `errors.Is`/`errors.As`, and map to transport status codes inside `adapters/handler` (see [errors.md](errors.md)).
- **Configuration & Logging**:
  - Use the configuration and logging library already present in `go.mod` and inject it via interfaces (for example, `config.IConfig` and `logger.ILogger` when `github.com/edro08/go-utils` is in `go.mod`, see [libraries/go-utils.md](libraries/go-utils.md); reuse built-in helpers like `GetDurationOr`/`Get*Or` instead of writing manual parsing wrappers).
  - **Trace ID in all logs**: Prefer registering a context extractor on the logger (e.g., `extractTraceAttrs(ctx)` extracting `constants.CtxTraceID` as `slog.String(constants.LogTraceID, id)`) so every `*Ctx` call includes `traceID` automatically. If the logging library does not support a context extractor, append `constants.LogTraceID, ctx.Value(constants.CtxTraceID)` (or `constants.CtxTraceID, ctx.Value(constants.CtxTraceID)`) at the end of every log call.
  - If no config, logger, or HTTP client library is configured in a new project, **ask the user** before introducing one (or default to stdlib `log/slog` / `net/http` only if confirmed). Never log secrets, tokens, passwords, or raw credentials.
- **Concurrency & Graceful Shutdown**:
  - Pass `ctx context.Context` as the first parameter on all I/O, DB, HTTP, and messaging operations.
  - Handle OS termination signals via `signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)`.
  - Coordinate shutdown with a bounded timeout context: disable keep-alives, call `http.Server.Shutdown(shutdownCtx)`, and wait on `sync.WaitGroup` / `errgroup` for background workers before closing loggers/connections.
