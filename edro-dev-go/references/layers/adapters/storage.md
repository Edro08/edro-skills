# Owned Storage Adapter Rules (`internal/<context>/adapters/storage/<engine>/`)

Rules for owned persistence and object storage adapters (`mysql/`, `postgres/`, `memory/`, `redis/`, `s3/`).

---

## 1. File Naming, Interface Assertion & Layout

- Avoid filename stuttering when the folder/package path already provides context:
  - Main implementation: `<entity>.go` *(e.g., `order.go`, `order_items.go`, or `repository.go` if single)*
  - Scan/persistence DTOs: `<entity>_dto.go` *(when scan/persistence structs exist — never use a generic `dto.go`)*
  - Tests: `<entity>_test.go`
- **Compile-time interface assertions**: Add `var _ ports.<Port> = (*<Repository>)(nil)` so contract mismatches fail at compile time.

---

## 2. Storage Design & SOLID Rules

- **Engines**: Organize by specific storage engine (`mysql/`, `postgres/`, `memory/`, `redis/`, `s3/`; use `database/` only when dialect-agnostic `database/sql`).
- **One repository per table/resource (SRP + OCP + DIP)**: Separate independent tables or child resources into their own ports (`ports.OrderRepository`, `ports.OrderItemRepository`) and files/structs (`storage/mysql/order.go`, `storage/mysql/order_items.go`) so modifying one resource never touches the other and any resource can later be swapped in `cmd/bootstrap/app` (e.g., from SQL to an external HTTP client or message queue) without changing `domain` or `application`.
- **Constructor & validation**: Accept `Options{DB, Logger}` (plus any needed config) and validate required dependencies with `utils.ValidateRequired` (`errs.ErrMissingValue`), matching the external client pattern.
- **LSP behavioral parity**: Every storage adapter implementing the same port (SQL, in-memory, etc.) must honor the exact same contract: return domain `Err...NotFound` on missing records, honor `ctx.Err()`, and avoid exposing mutable internal pointers (`memory` adapters must deep-copy entities/slices).

---

## 3. Standard Storage Logging & SQL Discipline

- **Standard Storage Logging Pattern**:
  1. `InfoCtx` on entry (`constants.LogStarted` + safe identifiers).
  2. `defer` `logDBDebug` (`DebugCtx`) with `query`, `args` (the exact `[]any` slice passed to the driver), `rows_affected`, `duration_ms`, and `error` (when non-nil).
  3. `ErrorCtx` on every failure branch (`constants.LogFailure` + `constants.LogError`).
  4. `InfoCtx` on success (`constants.LogSuccess`).
- **SQL discipline (`storage/mysql/`, `storage/postgres/`, `storage/database/`)**:
  - Always use parameterized queries (`?` / `$1`) — never string concatenation; build `args := []any{...}` once and reuse it for both execution (`args...`) and `logDBDebug`.
  - Wrap batch/multi-row writes in `db.BeginTx(ctx, nil)` with explicit `Rollback()` on error and `Commit()` at the end.
  - Map `sql.ErrNoRows` (`fmt.Errorf("%w: %w", model.ErrOrderNotFound, err)`) and `res.RowsAffected() == 0` (`model.ErrOrderNotFound`) to domain sentinel `ErrNotFound` errors, and wrap all other driver/SQL failures with `errs.ErrDatabase` as the primary sentinel (`fmt.Errorf("%w: <op>: %w", errs.ErrDatabase, err)`). Never let raw driver/stdlib errors exit the adapter without a `domain/model` or `kit/errs` sentinel.

---

## 4. Canonical Storage Skeleton

```go
var _ ports.OrderRepository = (*OrderRepository)(nil)

func (r *OrderRepository) UpdateStatus(ctx context.Context, id string, status model.OrderStatus, updatedAt time.Time) (err error) {
	r.logger.InfoCtx(ctx, logTagUpdateStatus, constants.LogStatus, constants.LogStarted, "orderID", id, "targetStatus", string(status))
	start := time.Now()
	args := []any{string(status), updatedAt, id}
	var affected int64
	defer func() {
		logDBDebug(ctx, r.logger, dbDebugTrace{tag: logTagUpdateStatus, query: queryUpdateState, args: args, rowsAffected: affected, duration: time.Since(start), err: err})
	}()

	res, err := r.db.ExecContext(ctx, queryUpdateState, args...)
	if err != nil {
		err = fmt.Errorf("%w: update order %s status: %w", errs.ErrDatabase, id, err)
		r.logger.ErrorCtx(ctx, logTagUpdateStatus, constants.LogStatus, constants.LogFailure, "orderID", id, constants.LogError, err.Error())
		return err
	}

	affected, err = res.RowsAffected()
	if err != nil {
		err = fmt.Errorf("%w: check affected rows for order %s: %w", errs.ErrDatabase, id, err)
		r.logger.ErrorCtx(ctx, logTagUpdateStatus, constants.LogStatus, constants.LogFailure, "orderID", id, constants.LogError, err.Error())
		return err
	}
	if affected == 0 {
		err = model.ErrOrderNotFound
		r.logger.ErrorCtx(ctx, logTagUpdateStatus, constants.LogStatus, constants.LogFailure, "orderID", id, constants.LogError, err.Error())
		return err
	}

	r.logger.InfoCtx(ctx, logTagUpdateStatus, constants.LogStatus, constants.LogSuccess, "orderID", id)
	return nil
}
```
