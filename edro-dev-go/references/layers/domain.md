# Domain Layer Rules (`internal/<context>/domain/`)

Rules for `domain/model/` and `domain/ports/`.

---

## 1. Purity & Dependency Boundary

- **Zero infrastructure imports**: `domain` must only import the Go standard library (and optionally `domain/model` from `domain/ports`). Never import `application`, `adapters`, `cmd`, `database/sql`, `net/http`, JSON/YAML tags (unless explicitly required by a pure value format), or `go-utils` loggers/configs.
- **No transport or persistence concerns**: Domain entities must never contain `json:"..."` or `db:"..."` tags, HTTP status codes, or SQL queries.

---

## 2. Domain Model (`domain/model/`)

- **Enforce invariants at construction**:
  - Provide factory constructors (e.g., `NewOrder(...)`) that normalize/trim inputs, validate invariants, and return domain sentinel errors before returning a valid entity.
  - Perform defensive copies on input slices/maps (`copy(...)`) so external mutations cannot corrupt entity state.
- **Behavior lives on entities**:
  - Model state transitions as explicit methods on the aggregate/entity (e.g., `Confirm(now)`, `Cancel(now)`), rejecting illegal transitions with `ErrInvalidTransition`.
  - Accept deterministic inputs like `now time.Time` (or IDs) from the caller rather than calling `time.Now()` deep inside domain logic when testability matters.
- **Sentinel errors (`errors.go`)**:
  - Define lowercase, punctuation-free domain sentinel errors (`ErrOrderNotFound`, `ErrInvalidTransition`, `ErrInsufficientStock`) for clean inspection via `errors.Is` in `application` and `adapters/handler`.

---

## 3. Ports (`domain/ports/`)

- **Interface Segregation (ISP)**:
  - Split read and write contracts when consumers only need a subset (e.g., `OrderReader` and `OrderWriter`, optionally composed as `OrderRepository`).
  - Keep interfaces small, cohesive, and focused on domain capabilities—never mirror SQL table operations or HTTP verb structures.
- **Signatures**:
  - Always pass `ctx context.Context` as the first parameter.
  - Accept and return domain models/value objects only—never transport DTOs or driver-specific types (`*sql.Rows`, `*http.Response`).
