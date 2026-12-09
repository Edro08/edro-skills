# Sentinel Errors & Error Handling Guide

Conventions for dividing, locating, wrapping, and mapping sentinel errors across hexagonal Go services.

---

## 1. Sentinel Error Taxonomy & Location

Never create ad-hoc inline error strings (`errors.New(...)` or raw `fmt.Errorf("...")` without `%w`) to signal known error conditions. Place each sentinel error in the layer that owns its meaning.

### Decision Rule (Litmus Test)

> *"If you copied this error unchanged into a completely different microservice (e.g., from orders to billing or auth), would its name and meaning still make total sense?"*
>
> - **Yes — generic, logic-agnostic** → `kit/errs/errors.go`
> - **No — depends on entities, invariants, or use-case rules of this service** → `internal/<context>/domain/model/errors.go`

- **No `application/errors.go`**: Application/use-case logic errors belong in `domain/model/errors.go` so `domain`, `application`, and `adapters` share a single source of truth for business errors.
- **Generic input vs. business validation**: `errs.ErrBadRequest` is strictly for generic transport/syntax failures (malformed JSON, unknown fields, unreadable body, missing generic parameter) that require **zero** business knowledge. Domain/use-case validation rules (e.g., `model.ErrOrderEmpty`, `model.ErrInvalidQuantity`) always live in `domain/model/errors.go` — even when both map to `400 Bad Request`.

| Category | Location | Responsibility & Examples | Returned By | Inspected / Mapped By |
| --- | --- | --- | --- | --- |
| **Business & Application Logic** | `internal/<context>/domain/model/errors.go` | Domain invariants, business validation, entity state, and use-case rules (`ErrOrderEmpty`, `ErrInvalidQuantity`, `ErrOrderNotFound`, `ErrInvalidTransition`, `ErrInsufficientStock`) | `domain/model`, `application`, `adapters/storage` (translating `sql.ErrNoRows` / 0 rows), `adapters/client` (known business 4xx / SOAP faults) | `application` (branching, compensation), `adapters/handler` (protocol status) |
| **Generic Technical / Cross-cutting** | `kit/errs/errors.go` | Logic-agnostic technical sentinels reusable unchanged in any Go service (`ErrMissingValue`, `ErrBadRequest`, `ErrPayloadTooLarge`, `ErrDatabase`, `ErrNotConnection`, `ErrExternalBadRequest`, `ErrUnexpectedStatus`) | `kit/utils` (`ValidateRequired`), `cmd/bootstrap/app` (startup/wiring), `adapters/handler` (decode/syntax), `adapters/client`, `adapters/storage` | `adapters/handler` (protocol status mapping) |
| **External / Stdlib** | External module (`sql.ErrNoRows`, driver errors, `jwt.ErrVerifyToken`, `soap.ErrFault`) | Driver- or library-specific errors — **never leak as the primary error past the adapter boundary** | Third-party libraries / stdlib | Always translated inside `adapters/*` by putting a `domain/model` or `kit/errs` sentinel **first** (`fmt.Errorf("%w: %w", sentinel, cause)`) |

### Cross-Layer Flow

```text
External/Stdlib error
  └─▶ adapters/{storage,client}: ALWAYS translate into a domain/model or kit/errs sentinel as the primary error
        (e.g. fmt.Errorf("%w: %w", model.ErrOrderNotFound, err) or fmt.Errorf("%w: %w", errs.ErrDatabase, err))
        └─▶ application/<usecase>: return domain/model sentinels or add operation context with %w
              └─▶ adapters/handler: inspect via errors.Is / errors.As → map to HTTP/gRPC status
```

---

## 2. Canonical Templates

### `kit/errs/errors.go` (Generic Technical / Logic-Agnostic)

Keep `kit/errs/` restricted to reusable, domain-agnostic technical sentinel errors (zero business nouns, zero workflow rules, no transport imports):

```go
package errs

import "errors"

var (
	ErrMissingValue       = errors.New("missing required value")
	ErrBadRequest         = errors.New("invalid request payload or parameters")
	ErrPayloadTooLarge    = errors.New("request payload too large")
	ErrDatabase           = errors.New("database operation failed")
	ErrNotConnection      = errors.New("external service connection failed")
	ErrExternalBadRequest = errors.New("external service rejected invalid request")
	ErrUnexpectedStatus   = errors.New("unexpected upstream status")
)
```

### `internal/<context>/domain/model/errors.go` (Business & Application Logic)

Keep business and use-case sentinels lowercase, punctuation-free, and scoped to the bounded context:

```go
package model

import "errors"

var (
	// Business / domain validation
	ErrOrderEmpty        = errors.New("order must contain at least one item")
	ErrInvalidQuantity   = errors.New("item quantity must be greater than zero")

	// Entity lookup & state / workflow conflicts
	ErrOrderNotFound     = errors.New("order not found")
	ErrInvalidTransition = errors.New("invalid order state transition")
	ErrInsufficientStock = errors.New("insufficient stock")
)
```

---

## 3. Wrapping & Inspection Rules

- **Wrap with `%w` at boundary crossings**: Preserve the sentinel chain so `errors.Is` and `errors.As` work upstream.
  - Translating an external/driver error in an adapter (sentinel **always first**, driver cause second — never return a raw driver error like `sql.ErrNoRows` or `fmt.Errorf("...: %w", driverErr)` without a sentinel):
    - Known domain case: `fmt.Errorf("%w: %w", model.ErrOrderNotFound, err)`
    - Technical storage/client failure: `fmt.Errorf("%w: update order %s: %w", errs.ErrDatabase, id, err)` or `fmt.Errorf("%w: %w", errs.ErrNotConnection, err)`
  - Adding operation context in `application` around an already-translated sentinel: `fmt.Errorf("save order %s: %w", order.ID, err)`
- **Naming & formatting**: Prefix with `Err` (`ErrOrderNotFound`), keep error messages lowercase with no trailing punctuation.
- **Inspect by value/type, never by string**: Always use `errors.Is(err, model.ErrOrderNotFound)` or `errors.As(err, &targetErr)` — never `strings.Contains(err.Error(), ...)`.
- **Do not leak internals & layer logging boundaries**: Log the full wrapped error in the layer that owns the failure — `adapters/{storage,client}` for infrastructure/upstream failures, `application` for domain validation and use-case orchestration steps (`step`), and `adapters/handler` **only** for its own inbound `decode`/input failures (`WarnCtx`). Handlers never re-log `Execute` errors (their sole job is translating and delivering the response while `defer logHTTPDebug` records the HTTP trace), and always return safe controlled client-facing messages (never raw wrapped `err.Error()`).

---

## 4. Handler Mapping Reference (Sentinel → HTTP Status)

Map sentinels once inside `adapters/handler/<protocol>/`:

| Sentinel | Typical HTTP Status | Log Level | Client Response |
| --- | --- | --- | --- |
| `errs.ErrBadRequest`, `errs.ErrMissingValue` (generic syntax/input) | `400 Bad Request` | `WARN` | Generic invalid payload / parameter message |
| `errs.ErrPayloadTooLarge` (request body exceeds limit) | `413 Request Entity Too Large` | `WARN` | Request payload too large |
| `model.ErrOrderEmpty`, `model.ErrInvalidQuantity` (business validation) | `400 Bad Request` | `WARN` | Safe domain validation message |
| `model.Err<Entity>NotFound` | `404 Not Found` | `WARN` | Resource not found |
| `model.ErrInvalidTransition`, `model.ErrInsufficientStock`, conflict sentinels | `409 Conflict` | `WARN` | Domain conflict message |
| `errs.ErrExternalBadRequest`, `errs.ErrNotConnection`, `errs.ErrUnexpectedStatus` | `502 Bad Gateway` / `503 Service Unavailable` | `ERROR` | Generic upstream unavailable / failed message |
| `errs.ErrDatabase`, any unmatched error | `500 Internal Server Error` | `ERROR` | Generic internal error message (log details via `ErrorCtx`) |

> **Inbound vs Upstream `400`**: An upstream `400` (`errs.ErrExternalBadRequest`) means an external service rejected *our* request — that is an integration fault (`502 Bad Gateway`, logged as `ERROR`), not an inbound caller fault (`400 Bad Request`, logged as `WARN`). Only return `400` or `409` if the client adapter inspects a specific upstream business error code caused by caller input and translates it into a `domain/model` sentinel (e.g., `model.ErrInsufficientStock`).
