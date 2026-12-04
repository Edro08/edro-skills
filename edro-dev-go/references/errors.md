# Sentinel Errors & Error Handling Guide

Conventions for dividing, locating, wrapping, and mapping sentinel errors across hexagonal Go services.

---

## 1. Sentinel Error Taxonomy & Location

Never return ad-hoc inline error strings (`errors.New(...)` or raw `fmt.Errorf("...")` without wrapping a sentinel error). Place each sentinel error in the layer that owns its meaning:

| Category | Location | Responsibility & Examples | Returned By | Inspected / Mapped By |
| --- | --- | --- | --- | --- |
| **Domain / Business** | `internal/<context>/domain/model/errors.go` | Pure business rules, invariants, and domain contracts (`ErrOrderNotFound`, `ErrInvalidTransition`, `ErrInsufficientStock`) | `domain/model`, `adapters/storage` (e.g., translating `sql.ErrNoRows`), `adapters/client` (known business 4xx / SOAP faults) | `application` (branching, compensation), `adapters/handler` (protocol status) |
| **Technical / Cross-cutting** | `kit/errs/errors.go` | Generic validation and outbound infrastructure sentinels (`ErrMissingValue`, `ErrNotConnection`, `ErrBadRequest`, `ErrExternalBadRequest`, `ErrUnexpectedStatus`) | `kit/utils` (`ValidateRequired`), `cmd/app` (startup/wiring), `adapters/client`, `adapters/storage` | `adapters/handler` (protocol status mapping) |
| **External / Stdlib** | External module (`sql.ErrNoRows`, `jwt.ErrVerifyToken`, `soap.ErrFault`) | Driver- or library-specific sentinels — **never leak past the adapter boundary** | Third-party libraries / stdlib | Translated inside `adapters/*` into a Domain or `kit/errs` sentinel |

### Cross-Layer Flow

```text
External/Stdlib error
  └─▶ adapters/{storage,client}: translate to Domain or kit/errs sentinel (wrap cause with %w)
        └─▶ application/<usecase>: add operation context with %w, preserving sentinel chain
              └─▶ adapters/handler: inspect via errors.Is / errors.As → map to HTTP/gRPC status
```

---

## 2. Canonical Templates

### `kit/errs/errors.go` (Technical / Cross-cutting)

Keep `kit/errs/` restricted to reusable technical sentinel errors (no business concepts, no transport imports):

```go
package errs

import "errors"

var (
	ErrMissingValue       = errors.New("missing required value")
	ErrNotConnection      = errors.New("external service connection failed")
	ErrBadRequest         = errors.New("invalid request payload or parameters")
	ErrExternalBadRequest = errors.New("external service rejected invalid request")
	ErrUnexpectedStatus   = errors.New("unexpected upstream status")
)
```

### `internal/<context>/domain/model/errors.go` (Domain / Business)

Keep domain sentinels lowercase, punctuation-free, and scoped to the bounded context:

```go
package model

import "errors"

var (
	ErrOrderNotFound     = errors.New("order not found")
	ErrInvalidTransition = errors.New("invalid order state transition")
	ErrInsufficientStock = errors.New("insufficient stock")
)
```

---

## 3. Wrapping & Inspection Rules

- **Wrap with `%w` at boundary crossings**: Preserve the sentinel chain so `errors.Is` and `errors.As` work upstream.
  - Wrapping a single cause: `fmt.Errorf("save order %s: %w", order.ID, err)`
  - Pairing a sentinel with an underlying technical cause: `fmt.Errorf("%w: %w", errs.ErrNotConnection, err)`
- **Naming & formatting**: Prefix with `Err` (`ErrOrderNotFound`), keep error messages lowercase with no trailing punctuation.
- **Inspect by value/type, never by string**: Always use `errors.Is(err, model.ErrOrderNotFound)` or `errors.As(err, &targetErr)` — never `strings.Contains(err.Error(), ...)`.
- **Do not leak internals**: Log the full wrapped error via `logger.ErrorCtx` inside the handler or failing adapter, and return a safe client-facing message on `5xx` responses.

---

## 4. Handler Mapping Reference (Sentinel → HTTP Status)

Map sentinels once inside `adapters/handler/<protocol>/`:

| Sentinel | Typical HTTP Status | Log Level | Client Response |
| --- | --- | --- | --- |
| `errs.ErrBadRequest`, `errs.ErrMissingValue`, domain validation errors | `400 Bad Request` | `WARN` | Safe validation message |
| `model.Err<Entity>NotFound` | `404 Not Found` | `WARN` | Resource not found |
| `model.ErrInvalidTransition`, `model.ErrInsufficientStock`, conflict sentinels | `409 Conflict` | `WARN` | Domain conflict message |
| `errs.ErrExternalBadRequest`, `errs.ErrNotConnection`, `errs.ErrUnexpectedStatus` | `502 Bad Gateway` / `503 Service Unavailable` | `ERROR` | Generic upstream unavailable / failed message |
| Any unmatched error | `500 Internal Server Error` | `ERROR` | Generic internal error message (log details via `ErrorCtx`) |

> **Inbound vs Upstream `400`**: An upstream `400` (`errs.ErrExternalBadRequest`) means an external service rejected *our* request — that is an integration fault (`502 Bad Gateway`, logged as `ERROR`), not an inbound caller fault (`400 Bad Request`, logged as `WARN`). Only return `400` or `409` if the client adapter inspects a specific upstream business error code caused by caller input and translates it into a `domain/model` sentinel (e.g., `model.ErrInsufficientStock`).
