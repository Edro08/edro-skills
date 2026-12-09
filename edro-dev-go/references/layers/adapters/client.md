# External Service Client Rules (`internal/<context>/adapters/client/<service>/`)

Rules for outbound HTTP/REST, SOAP, and gRPC clients consuming external services.

---

## 1. File Naming, Interface Assertion & Packaging

- **Organize by external service, not by protocol**: Place each external dependency in its own package (e.g., `adapters/client/inventory/`, `adapters/client/payments/`), choosing REST, SOAP, or gRPC internally. This prevents package name collisions (e.g., with `rest` or `net/http`) and isolates each provider's DTOs and error mapping.
- **File naming & DTO pairing**:
  - Main implementation: `client.go` *(or `<op>.go` / `<proto>.go` if split)*
  - DTOs & mapping: `client_dto.go` *(or `<file>_dto.go` — never inline DTOs in client logic and never use a generic `dto.go`)*
  - Tests: `client_test.go`
- **Compile-time interface assertions**: Add `var _ ports.<Port> = (*Client)(nil)` so contract mismatches fail at compile time.

---

## 2. Configuration, Logging & Error Translation

- **Library-agnostic interface injection (use repo libs or ask)**: Do not couple code to a hardcoded third-party library. Use the HTTP/SOAP client, config, and logger interfaces already provided in `go.mod` (for example, `go-utils` interfaces when present, or narrow project interfaces wrapping stdlib `*http.Client` / `log/slog`); if no client/config/logger library is established in a new repo, **ask the user** before choosing one.
- **Never store raw config primitives**: Never store `baseURL string` or `timeout time.Duration` on the client struct, and do not build URLs by concatenating paths onto a `baseURL`. Inject `Options{Client, Cfg, Logger}`, store **full endpoint URLs** per operation in config (e.g., `inventory.endpoints.reserve`, `inventory.endpoints.release` with `{id}` placeholders replaced via `strings.ReplaceAll` + `url.PathEscape`), read them via `ck...` constants, and fail fast in `NewClient` using `utils.ValidateRequired` (`utils.RequiredCheck` wrapping `errs.ErrMissingValue`).
- **Trace ID propagation (`X-Trace-ID`)**: Propagate `constants.CtxTraceID` from `ctx` as the outbound `X-Trace-ID` header (either via a shared transport middleware on the HTTP/SOAP client or explicitly per request) so distributed traces stay correlated end-to-end across services.
- **Standard Client Logging Pattern**:
  1. `InfoCtx` on entry (`constants.LogStarted` + safe input identifiers).
  2. `defer` `DebugCtx` recording HTTP telemetry using symmetric keys: `request_url`, `request_headers` (sanitized), `request_body`, `response_status_code`, `response_headers` (sanitized), `response_body` (`string(resp.Body)`), `duration_ms`, and `error` (when non-nil). Guard against `resp == nil` on transport failures and mask sensitive headers (`Authorization`, `Cookie`, `X-API-Key`) via `kit/utils/` (`utils.SanitizeHeaders`). Keep `logHTTPDebug` local inside the client package so `kit/utils/` never imports transport clients or loggers.
  3. `ErrorCtx` logging the sentinel error on every failure branch (network error, mapped domain status, non-2xx status).
  4. `InfoCtx` on success (`constants.LogSuccess`).
  5. Disable or omit any built-in transport logger on the underlying HTTP/SOAP client in `cmd/bootstrap/` when the client adapter owns this logging so logs are not duplicated. If the chosen HTTP/SOAP library does not allow disabling its built-in logger, notify the user and let them decide how to handle it.
- **Translate protocol errors to domain or `kit/errs` sentinels**: Use an explicit `switch` over documented contract responses (`2xx` success, expected `4xx` mapped to domain/`kit/errs` sentinels such as `400` → `errs.ErrExternalBadRequest` or `409` → `model.ErrInsufficientStock`, and `default` → `errs.ErrUnexpectedStatus`), assigning `err` inside the `switch` and logging `ErrorCtx` + `return err` once after the `switch`. Wrap outbound connectivity/transport failures directly in `err = fmt.Errorf("%w: %w", errs.ErrNotConnection, err)` and handle idempotent deletes cleanly (`404` on `Release` when valid by contract).
- **SOAP clients**: Follow the exact same structure (full endpoint URL and `SOAPAction` read from `cfg`, `defer logHTTPDebug` with `request_*`/`response_*`/`duration_ms`, no duplicate transport logger), additionally inspecting SOAP faults to map known business faults to `domain/model` sentinels and transport/unexpected faults to `errs.ErrNotConnection` / `errs.ErrUnexpectedStatus`.

---

## 3. Canonical Client Skeleton

```go
var _ ports.InventoryClient = (*Client)(nil)

func (c *Client) Reserve(ctx context.Context, orderID string, items []model.OrderItem) (err error) {
	c.logger.InfoCtx(ctx, logTagReserve, constants.LogStatus, constants.LogStarted, "orderID", orderID)
	payload := toReserveRequest(orderID, items)
	targetURL := strings.TrimSpace(c.cfg.GetString(ckReserveURL))
	start := time.Now()
	var resp *Response
	defer func() {
		c.logHTTPDebug(ctx, httpDebugTrace{tag: logTagReserve, url: targetURL, reqBody: payload, resp: resp, duration: time.Since(start), err: err})
	}()

	resp, err = c.doPost(ctx, targetURL, payload)
	if err != nil {
		err = fmt.Errorf("%w: %w", errs.ErrNotConnection, err)
		c.logger.ErrorCtx(ctx, logTagReserve, constants.LogStatus, constants.LogFailure, "orderID", orderID, constants.LogError, err.Error())
		return err
	}

	switch {
	case resp.IsSuccess():
		c.logger.InfoCtx(ctx, logTagReserve, constants.LogStatus, constants.LogSuccess, "orderID", orderID)
	case resp.StatusCode == http.StatusBadRequest:
		err = fmt.Errorf("%w: status %d", errs.ErrExternalBadRequest, resp.StatusCode)
	case resp.StatusCode == http.StatusConflict:
		err = model.ErrInsufficientStock
	default:
		err = fmt.Errorf("%w: status %d", errs.ErrUnexpectedStatus, resp.StatusCode)
	}
	if err != nil {
		c.logger.ErrorCtx(ctx, logTagReserve, constants.LogStatus, constants.LogFailure, "orderID", orderID, constants.LogError, err.Error())
	}
	return err
}
```
