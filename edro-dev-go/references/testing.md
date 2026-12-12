# Go Testing, SQL Mocking & Coverage Standards

Canonical testing conventions for Go microservices, CLI tools, and libraries developed with Edro.

---

## 1. General Test Conventions

- **Placement**: Keep tests in the same package by default; use an external `<pkg>_test` package when testing public API contracts or avoiding import cycles.
- **Naming**: Use `Test_<Receiver>_<MethodName>` or `Test<FunctionName>`.
- **Context**: Prefer `t.Context()` (Go 1.24+) for test contexts; attach context values only when required by the behavior under test.
- **Table-driven tests**: Use table-driven subtests (`t.Run`) when testing related input/output variations; keep separate test functions when setup differs substantially.

---

## 2. Mocks & Integration Boundaries

- **Domain / Application**: Mock port interfaces or function dependencies (using focused in-package stubs or `testify/mock` when already used in the module).
- **HTTP Handlers (`adapters/handler/http`)**: Exercise routes, path values, JSON decoding limits, DTO serialization, and domain-error-to-status-code mappings using `net/http/httptest.NewRecorder` and `http.NewServeMux`.
- **HTTP / REST Client Adapters (`adapters/client/<service>`)**: Use `net/http/httptest.NewServer` to exercise the real HTTP client request, serialization, status codes, headers, and error paths instead of mocking the HTTP client.
- **SQL Storage Adapters (`adapters/storage/{mysql,postgres,database}`, `database/sql`)**: Use `github.com/DATA-DOG/go-sqlmock` — never connect to a real database in unit tests:
  - Create the mock DB inside each test case/function and `defer func() { _ = db.Close() }()`.
  - Configure SQL expectations per table case (`setup func(sqlmock.Sqlmock)`), wrapping queries with `regexp.QuoteMeta(...)` and asserting exact arguments via `WithArgs(...)`.
  - Cover happy paths and failure paths: single/multiple rows, `sql.ErrNoRows`, scan errors, affected rows (`sqlmock.NewResult`), execution errors, and context cancellation (note: `database/sql` short-circuits a pre-cancelled `ctx` before invoking driver `BeginTx`, so do not register `ExpectBegin` when testing a pre-cancelled context).
  - For transactions, verify the full lifecycle: `ExpectBegin` -> query/exec -> `ExpectCommit` (or `ExpectRollback` on failure, plus commit/rollback errors).
  - Always assert `mock.ExpectationsWereMet()` at the end of each case, and **never** call `t.Parallel()` across subtests sharing the same `sqlmock` DB instance.

---

## 3. Validation & Coverage Hygiene

```bash
go vet ./...
go test -race -coverprofile=coverage.out ./...
```

- When `CGO_ENABLED=1` / `gcc` is unavailable on a host, fall back to `go test -coverprofile=coverage.out ./...` and report explicitly that `-race` could not run due to missing `cgo`/`gcc` (never claim `-race` passed without running it).
- Always remove any temporary `coverage.out` generated during validation before finishing (never delete pre-existing user-owned files).
- Report executed commands, pass/fail status, measured coverage percentage, and any unreachable/uncovered paths preventing 100% coverage.
