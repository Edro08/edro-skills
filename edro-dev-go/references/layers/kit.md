# Cross-Cutting Technical Kit (`kit/`)

Rules for small, reusable, service-wide technical packages under `kit/`.

---

## 1. Layout & Boundary Rules

```text
kit/
├── constants/                    # Stable cross-cutting technical constants (never domain values)
├── errs/                         # Cross-cutting technical sentinel errors (see ../errors.md)
├── client/                       # Optional: custom generic technical clients (e.g., rest/, soap/, ssh/, aws/) — zero business logic
└── utils/                        # Small generic technical helpers split by topic (stdlib + kit/errs only)
    ├── uuid.go                   # UUID v7 generation (NewUUID)
    ├── validate.go               # Constructor/dependency validation (RequiredCheck, ValidateRequired)
    └── http.go                   # HTTP technical helpers (SanitizeHeaders)
```

- **Strict dependency direction**: `kit/` must **never** import `internal/` or `cmd/`.
- **Technical-only scope**: Never place domain entities, domain errors, or business rules inside `kit/`.
- **No duplication**: Never duplicate capabilities already provided by shared libraries in `go.mod` (e.g., `github.com/edro08/go-utils`).
- **`kit/utils/` purity**: Keep `kit/utils/` strictly limited to Go stdlib + `kit/errs` (never import DB drivers, HTTP/SOAP client libraries, or loggers).

---

## 2. Package Contracts

### `kit/constants/` (`ctx.go`)
- Use an unexported typed key (`type ctxKey string`) for context values to prevent collisions across packages.
- Standard technical keys and status labels used across layers:
  ```go
  package constants

  type ctxKey string

  const CtxTraceID ctxKey = "traceID"

  const (
  	LogInstanceID string = "instanceID"
  	LogTraceID    string = "traceID"
  	LogError      string = "error"
  	LogStatus     string = "status"

  	LogStarted   string = "STARTED"
  	LogCompleted string = "COMPLETED"
  	LogSuccess   string = "SUCCESS"
  	LogFailure   string = "FAILURE"
  )
  ```

### `kit/errs/` (`errors.go`)
- Holds cross-cutting, logic-agnostic technical sentinel errors (`ErrMissingValue`, `ErrBadRequest`, `ErrPayloadTooLarge`, `ErrDatabase`, `ErrNotConnection`, `ErrExternalBadRequest`, `ErrUnexpectedStatus`). See [../errors.md](../errors.md) for ownership, wrapping, and HTTP mapping rules.

### `kit/client/<tech>/` & `kit/<pkg>/` *(optional — custom technical packages)*
- **Generic technical clients (`kit/client/<tech>/`)**: When a shared library in `go.mod` does not provide a required transport or SDK wrapper, place generic clients under `kit/client/<tech>/` (e.g., `rest/`, `soap/`, `ssh/`, `aws/`). This mirrors the `go-utils/client/*` layout, keeps `kit/` organized, preserves short package names (`ssh`, `aws`, `rest`), and makes promoting a client into a shared library straightforward.
- **Non-client technical packages (`kit/<pkg>/`)**: When a custom cross-cutting technical package is not a client (e.g., `kit/jwt/`, `kit/cipher/`, `kit/cors/`), place it directly under `kit/` (only if not already provided by `go.mod`).
- **Strict rule**: Both must contain **only** generic technical plumbing (connections, auth/transport, retries, serialization, crypto) with **zero** business logic, zero domain models, and zero service-specific DTOs or endpoint orchestration (those belong in `internal/<context>/adapters/client/<service>/`).

### `kit/utils/`
- Split helpers by topic rather than dumping unrelated functions into one file:
  - **`uuid.go`**: `NewUUID() string` (UUID v7).
  - **`validate.go`**: `RequiredCheck{Name, Value}` + `ValidateRequired(checks ...RequiredCheck) error` wrapping `errs.ErrMissingValue`, handling blank strings/string aliases (`reflect.String`) and typed-nil interfaces (`reflect.Pointer`, `reflect.Interface`, `reflect.Slice`, `reflect.Map`, `reflect.Chan`, `reflect.Func`).
  - **`http.go`**: `SanitizeHeaders(headers http.Header) map[string]string` returning a non-mutating copy with sensitive headers (`authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-api-key`) masked as `"[REDACTED]"`.
