# Application Layer Rules (`internal/<context>/application/`)

Rules for use cases under `internal/<context>/application/<usecase>/`.

---

## 1. Package & Use-Case Organization

- **One package per use case**: Organize each workflow in its own focused package (e.g., `application/create`, `application/get`, `application/cancel`) with `service_contract.go`, `service.go`, and `service_test.go`.
- **Use-case contract (`service_contract.go`)**: Export the driving port `UseCase` interface and pure application input/output DTOs (`Command`/`Query`, `Result`) in `service_contract.go` with **no** transport/persistence tags (`json:`, `db:`). Never return `domain/model` entities directly from `Execute(...)` so inbound adapters (HTTP, gRPC, Kafka workers, CLI) reuse the same contract without coupling to internal domain entities. Add `var _ UseCase = (*Service)(nil)` in `service.go` while keeping `New(...)` returning `*Service`.
- **Single Responsibility (SRP)**: Each `Service` orchestrates one use case (`Execute(ctx, ...)`). Avoid multi-purpose "OrderManager" services with unrelated methods.
- **Allowed dependencies**: Import only `domain/model`, `domain/ports` (or consumer-defined interfaces), standard library, and cross-cutting `logger.ILogger` / `kit/constants` / `kit/utils` when needed. Never import `adapters/*`, `cmd/*`, `net/http`, or `database/sql`.

---

## 2. Constructors & `Options` Structs

- **Honor `argument-limit <= 4`**: When a use case needs more than 2–3 dependencies (e.g., repository, external client, logger, clock/ID generator), accept an `Options` struct in `New(opts Options) (*Service, error)`.
- **Fail fast**: Validate all required port dependencies inside `New(...)` and return an explicit error if any required dependency is `nil`.
- **Safe defaults for optional helpers**: Default `Now` (e.g., `time.Now().UTC`) or `NewID` (`utils.NewUUID`) when nil so production wiring stays minimal while tests inject deterministic stubs.
- **Optional logger safety**: Guard `if s.logger != nil` (or wrap in a small helper) so unit tests do not break if `Logger` is omitted.

---

## 3. Input Commands, Orchestration & Error Handling

- **Use-case inputs & outputs**: Define dedicated `Command`/`Query` and `Result` structs in `service_contract.go` (or a validated primitive like `id string` for single-key lookups) independent of HTTP/JSON DTOs and internal `domain/model` structs.
- **ISP on ports**: Inject the narrowest port needed (e.g., `ports.OrderWriter` for `create`, `ports.OrderReader` for `get`, `ports.OrderRepository` only when both read and update are required).
- **Explicit compensation on distributed steps**: When orchestrating an external call (e.g., `Inventory.Reserve`) followed by local persistence (`Repo.Save`), compensate cleanly on persistence failure (`Inventory.Release`) and log any compensation failure without swallowing the primary error.
- **Context & wrapping**: Propagate `ctx` to every port call and wrap infrastructure errors with context (`fmt.Errorf("save order %s: %w", order.ID, err)`), preserving sentinel domain errors for `errors.Is`.
