# Application Layer Rules (`internal/<context>/application/`)

Rules for use cases under `internal/<context>/application/<usecase>/`.

---

## 1. Package & Use-Case Organization

- **One package per use case**: Organize each workflow in its own focused package (e.g., `application/create`, `application/get`, `application/cancel`) with `service_contract.go`, `service.go`, and `service_test.go`.
- **Use-case contract (`service_contract.go`)**: Export the driving port `UseCase` interface and pure application input/output DTOs (`Command`/`Query`, `Result`) in `service_contract.go` with **no** transport/persistence tags (`json:`, `db:`). Never return `domain/model` entities directly from `Execute(...)` so inbound adapters (HTTP, gRPC, Kafka workers, CLI) reuse the same contract without coupling to internal domain entities. Add `var _ UseCase = (*Service)(nil)` in `service.go` while keeping `New(...)` returning `*Service`.
- **Single Responsibility (SRP)**: Each `Service` orchestrates one use case (`Execute(ctx, ...)`). Avoid multi-purpose "Manager" services with unrelated methods.
- **Allowed dependencies**: Import only `domain/model`, `domain/ports` (or consumer-defined interfaces), standard library, and cross-cutting logger interface / `kit/constants` / `kit/errs` / `kit/utils`. Never import `adapters/*`, `cmd/*`, `net/http`, or `database/sql`.

---

## 2. Constructors & `Options` Structs

- **Honor `argument-limit <= 4`**: Accept an `Options` struct in `New(opts Options) (*Service, error)` when a use case takes multiple dependencies (ports + logger).
- **Fail fast with `utils.ValidateRequired`**: Validate all required port dependencies and `Logger` inside `New(...)` using `utils.ValidateRequired` (`errs.ErrMissingValue`). Use the logger interface already provided by the repo in `go.mod` (or ask the user in a new repo).
- **No unnecessary `Now` / `NewID` boilerplate (KISS / YAGNI)**: Call `time.Now().UTC()` and `utils.NewUUID()` directly inside `Execute` by default instead of polluting `Options` and `New` with unused clock/ID function fields. Inject a `Now func() time.Time` or ID generator **only** when the use case has time-sensitive business rules (expiration, TTL, billing windows) or an external ID provider.

---

## 3. Input Commands, Orchestration, Logging & Error Handling

- **Use-case inputs & outputs**: Define dedicated `Command`/`Query` and `Result` structs in `service_contract.go` (or a validated primitive like `id string` for single-key lookups) independent of HTTP/JSON DTOs and internal `domain/model` structs.
- **ISP on ports**: Inject the narrowest port needed (e.g., `ports.OrderWriter` for `create`, `ports.OrderReader` for `get`, `ports.OrderRepository` only when both read and update are required).
- **Standard Application Logging Pattern**:
  1. `InfoCtx` on entry (`constants.LogStarted` + safe business identifiers such as `eventID`, `customerID`, `itemsCount`).
  2. `defer` `DebugCtx` recording orchestration telemetry (`input`, `output`, `duration_ms`, and `error` when non-nil).
  3. Log failures with context at the step that failed:
     - Domain validation / expected business conflicts → `WarnCtx` (`constants.LogFailure` + `error`).
     - Downstream port/storage failures → `ErrorCtx` (`constants.LogFailure`, `step`, entity ID, and `error`).
  4. **Explicit compensation on distributed steps**: When an external call succeeds (e.g., `Venues.LockSeats` / `Inventory.Reserve`) and local persistence fails (`Repo.Save`), log `WarnCtx` when triggering compensation (`compensation: "release_seats"`), execute the compensating call, and log `ErrorCtx` if compensation itself fails — never swallowing the primary error.
  5. `InfoCtx` on success (`constants.LogSuccess` + key identifiers and business totals/status).
- **Context & wrapping**: Propagate `ctx` to every port call and wrap infrastructure errors with context (`fmt.Errorf("save ticket %s: %w", ticket.ID, err)`), preserving sentinel domain/`kit/errs` errors for `errors.Is`.

---

## 4. Canonical Use-Case Skeleton

```go
const logTag = "CREATE_TICKET"

var _ UseCase = (*Service)(nil)

type Options struct {
	Repo   ports.TicketWriter
	Venues ports.VenuesClient
	Logger logger.ILogger
}

func New(opts Options) (*Service, error) {
	if err := utils.ValidateRequired(
		utils.RequiredCheck{Name: "repo", Missing: opts.Repo == nil},
		utils.RequiredCheck{Name: "venues", Missing: opts.Venues == nil},
		utils.RequiredCheck{Name: "logger", Missing: opts.Logger == nil},
	); err != nil {
		return nil, err
	}
	return &Service{repo: opts.Repo, venues: opts.Venues, logger: opts.Logger}, nil
}

func (s *Service) Execute(ctx context.Context, cmd Command) (res Result, err error) {
	s.logger.InfoCtx(ctx, logTag, constants.LogStatus, constants.LogStarted, "eventID", cmd.EventID, "seatsCount", len(cmd.Seats))
	start := time.Now()
	defer func() {
		s.logDebug(ctx, useCaseTrace{input: cmd, output: res, duration: time.Since(start), err: err})
	}()

	ticket, err := model.NewTicket(utils.NewUUID(), cmd.EventID, cmd.CustomerID, toDomainSeats(cmd.Seats), time.Now().UTC())
	if err != nil {
		s.logger.WarnCtx(ctx, logTag, constants.LogStatus, constants.LogFailure, "step", "validate", constants.LogError, err.Error())
		return Result{}, err
	}

	if err = s.venues.LockSeats(ctx, ticket.ID, ticket.EventID, ticket.Seats); err != nil {
		s.logger.ErrorCtx(ctx, logTag, constants.LogStatus, constants.LogFailure, "step", "lock_seats", "ticketID", ticket.ID, constants.LogError, err.Error())
		return Result{}, fmt.Errorf("lock seats for ticket %s: %w", ticket.ID, err)
	}

	if err = s.repo.Save(ctx, ticket); err != nil {
		s.logger.ErrorCtx(ctx, logTag, constants.LogStatus, constants.LogFailure, "step", "save_ticket", "ticketID", ticket.ID, constants.LogError, err.Error())
		s.compensateLock(ctx, ticket.ID)
		return Result{}, fmt.Errorf("save ticket %s: %w", ticket.ID, err)
	}

	res = toResult(ticket)
	s.logger.InfoCtx(ctx, logTag, constants.LogStatus, constants.LogSuccess, "ticketID", res.ID, "totalCents", res.TotalCents)
	return res, nil
}
```
