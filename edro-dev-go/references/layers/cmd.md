# Entry Point, Bootstrap & Composition Root (`cmd/`)

Rules for process lifecycle, shared infrastructure initialization, graceful shutdown, and hexagonal dependency wiring under `cmd/`.

---

## 1. Canonical Layout (`go-template`)

```text
cmd/
├── main.go                       # Thin entry point: calls bootstrap.Run()
└── bootstrap/
    ├── bootstrap.go              # Process lifecycle: signals, config, logger, shared pools, HTTP server & graceful shutdown
    └── app/                      # Composition Root (sole place assembling concrete adapters, use cases & routes)
        ├── app.go                # Options struct + Initializer(ao)
        ├── common.go             # Cross-cutting wiring (Health probes, shared middlewares)
        └── <context>.go          # Unexported flat module wiring per bounded context (e.g., order.go, ticket.go)
```

- **Existing repos**: If an existing repository already uses a flatter `cmd/main.go` + `cmd/app/` layout, respect its existing structure — do **not** move or rename folders without user approval.

---

## 2. Bootstrap & Lifecycle Rules (`cmd/bootstrap/bootstrap.go`)

- **`cmd/main.go`**: Keep minimal — delegate directly to `bootstrap.Run()`.
- **Dual shutdown context**:
  - Create `signalCtx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)` with `defer stop()`.
  - Wrap with `appCtx, cancel := context.WithCancel(signalCtx)` and `defer cancel()` so calling `sc.cancel()` on fatal HTTP server errors (`<-sc.serverErr`) cancels background workers too (since `stop()` alone does not cancel `signalCtx`).
- **Configuration & Logger (library-agnostic)**:
  - Inspect `go.mod` first to verify which configuration and logging libraries are installed and what capabilities they expose (do **not** assume `go-utils` APIs if another library is used; in a new repo without one, ask the user before adding a library).
  - Load config once (`CONFIG_PATH` env override or `./config.yaml` default) and reuse the library's built-in fallback/duration helpers when available (e.g., `cfg.GetDurationOr(...)` when using `go-utils/config`).
  - Configure the logger once with `.With(constants.LogInstanceID, sc.instanceID)` (or equivalent persistent attribute). If the logging library supports a context extractor (e.g., `ContextExtractor: extractTraceAttrs` in `go-utils/logger`), register it so `*Ctx` logs include `traceID` automatically; otherwise pass `traceID` explicitly per log call. Validate/warn on invalid level or format values when the library's parser reports them.
- **Shared infrastructure pools & LIFO cleanup (`sc.closers`)**:
  - Initialize shared pools **once** in `bootstrap.go` (DB `*sql.DB`, shared HTTP/SOAP clients such as `rest.IClient`/`soap.IClient` or `*http.Client` depending on `go.mod`, broker clients) and append their `Close` hooks to `sc.closers []func() error`.
  - Pass those shared pools into `cmd/bootstrap/app` via `app.Options` using interfaces when the library provides them.
  - Close resources in reverse order (LIFO) using `slices.Backward(sc.closers)` **after** `http.Server.Shutdown(shutdownCtx)` and `sc.wg.Wait()` finish (and also before `sc.logger.Fatal` on startup failure).
- **HTTP server hardening**:
  - Validate port range (`1..65535`) before starting `http.Server`.
  - Always set `ReadHeaderTimeout`, `ReadTimeout`, `WriteTimeout`, and `IdleTimeout` from config with safe defaults.
  - On shutdown, disable keep-alives (`SetKeepAlivesEnabled(false)`), drain `server.Shutdown(shutdownCtx)`, and wait on `sc.wg.Wait()` in parallel under a bounded shutdown timeout.

---

## 3. Composition Root Rules (`cmd/bootstrap/app/`)

- **Sole wiring boundary**: `cmd/bootstrap/app` is the only package allowed to instantiate concrete `adapters` and wire them into `application` use cases and `handler` routes.
- **No pool creation in `app/`**: Never open DB pools (`sql.Open`) or create shared HTTP/SOAP transport clients (e.g., `rest.New`, `soap.New`, or shared `&http.Client{}`) inside `cmd/bootstrap/app/`. Receive shared pools via `app.Options`.
- **Module naming & encapsulation**:
  - One file per bounded context using a singular name (`order.go`, `ticket.go`) with an **unexported** registration function (`registerOrder(ao Options) error`, `registerTicket(ao Options) error`) called only from `Initializer(ao)`.
  - Write each `register<Context>` as a **flat top-down orchestrator** (storage/client adapters → use cases → handler + explicit route registration on `ao.Server`) without nested helper-calling-helper chains. Fail fast on missing config/dependencies instead of wiring `nil`.
- **Health, Readiness Checks & `MarkStartupReady()` ordering**:
  - `Health(ao Options, deps ...checks.Check) (*health.Handler, error)` in `common.go` registers `/health/live`, `/health/ready`, and `/health/startup`, validates paths (wrapping `errs.ErrMissingValue`), and returns `*health.Handler` **without** calling `MarkStartupReady()`.
  - Whenever a service connects a database or critical infrastructure dependency, register its readiness check (e.g., `checks.NewMySQLCheck(...)` / `checks.Check`) in `Health(ao, dbCheck, ...)` so `/health/ready` verifies real dependency health instead of returning a blind `200 OK`.
  - `Initializer(ao)` registers `Health(ao, checks...)`, initializes **all business modules**, and calls `healthHandler.MarkStartupReady()` as its **final line** before `return nil`.

---

## 4. Canonical Composition Root Skeleton

*(Example below uses `go-utils` interfaces; substitute the config, logger, and HTTP/SOAP client types actually present in `go.mod`.)*

```go
// cmd/bootstrap/app/app.go
package app

import (
	"context"
	"database/sql"
	"net/http"
	"sync"

	"github.com/edro08/go-utils/client/rest"
	"github.com/edro08/go-utils/config"
	"github.com/edro08/go-utils/logger"
)

type Options struct {
	Ctx        context.Context
	Server     *http.ServeMux
	Wg         *sync.WaitGroup
	Cfg        config.IConfig
	Logger     logger.ILogger
	DB         *sql.DB
	RestClient rest.IClient
}

func Initializer(ao Options) error {
	healthHandler, err := Health(ao)
	if err != nil {
		return err
	}

	if err := registerOrder(ao); err != nil {
		return err
	}
	if err := registerTicket(ao); err != nil {
		return err
	}

	healthHandler.MarkStartupReady()
	return nil
}
```

```go
// cmd/bootstrap/app/ticket.go
package app

func registerTicket(ao Options) error {
	// 1. Storage & external client adapters (using shared ao.DB / ao.RestClient)
	// 2. Application use cases (create, get, release)
	// 3. Inbound HTTP handler + explicit route registration on ao.Server
	return nil
}
```
