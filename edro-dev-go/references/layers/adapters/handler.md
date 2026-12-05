# Inbound Handler Adapter Rules (`internal/<context>/adapters/handler/<protocol>/`)

Rules for inbound protocol adapters (`http/`, `grpc/`, `soap/`, `graphql/`).

---

## 1. File Naming & DTO Pairing

- Avoid filename stuttering when the folder/package path already provides context:
  - Main implementation: `handler.go` *(or `<op>.go` if split)*
  - DTOs & mapping: `handler_dto.go` *(or `<file>_dto.go` — never inline DTOs in handler logic and never use a generic `dto.go`)*
  - Tests: `handler_test.go`

---

## 2. Handler Discipline

- **Library-agnostic router & logger injection (use repo libs or ask)**: Use the router/framework and logger interfaces already configured in `go.mod` (for example, stdlib `net/http` + `logger.ILogger` when present); if no router or logger library is chosen in a new repo, **ask the user** before introducing one.
- **Route registration lives in `cmd/app/`**: Keep handlers decoupled from `*http.ServeMux` or router frameworks. Expose standard handler methods (`func (h *Handler) Create(w http.ResponseWriter, r *http.Request)`) and wire routes, URL prefixes, and per-route middleware in `cmd/app/<context>.go`.
- **Use-case contracts (DIP + ISP)**: Depend on the driving `UseCase` interfaces exported by `application/<usecase>/service_contract.go` (e.g., `create.UseCase`, `get.UseCase`, `cancel.UseCase`) rather than concrete `*Service` structs so HTTP, gRPC, workers, and CLI share the exact same contract.
- **Constructor & validation**: Accept `Options{..., Logger}` and validate required dependencies with `utils.ValidateRequired` (`errs.ErrMissingValue`).
- **Separate, exported DTOs (`<file>_dto.go`)**: Define request/response structs with JSON/proto tags strictly in `handler_dto.go` (or `<file>_dto.go`) inside the handler package and convert explicitly to/from `application` `Command`/`Query` and `Result` DTOs (never bind directly to `domain/model` entities). Export request/response DTO structs (e.g., `CreateOrderRequest`, `OrderResponse`, `ErrorResponse`) so Swagger/OpenAPI generators (`swag`) resolve clean schema names while remaining scoped inside `internal/`.
- **Input hardening**:
  - Bound request body sizes via `http.MaxBytesReader(w, r.Body, maxRequestBodyBytes)`.
  - Reject unknown fields via `dec.DisallowUnknownFields()` when strict payloads apply.
  - Reject trailing JSON data after the primary object (`dec.Decode(&struct{}{})` must return `io.EOF`; otherwise return `400 Bad Request`).
  - Map `*http.MaxBytesError` (`errors.As`) to `413 Request Entity Too Large` and malformed/unknown-field/trailing payloads to `400 Bad Request`, logging decode rejections at `WarnCtx`.
- **Traceability (`CtxTraceID` & `X-Trace-ID`)**: At the entry of every inbound handler method (or shared HTTP middleware), read `X-Trace-ID` from the incoming request headers (generating one via `utils.NewUUID()` if absent/blank), attach it to `ctx` via `context.WithValue(r.Context(), constants.CtxTraceID, traceID)`, and echo `X-Trace-ID` on the response header so clients and every downstream `*Ctx` log across `handler`, `application`, `storage`, and `client` share the same `traceID`.
- **Swagger / OpenAPI annotations**: Document every HTTP handler endpoint with `swag` godoc annotations (`@Summary`, `@Description`, `@Tags`, `@Accept`/`@Produce`, `@Param`, `@Success`, `@Failure`, `@Router`) referencing the exported `handler_dto.go` request/response structs and every mapped HTTP status code.
- **Standard Handler Logging & Error Mapping**:
  1. `InfoCtx` on entry (`constants.LogStarted` + safe identifiers).
  2. `defer` `logHTTPDebug` (`DebugCtx`) with `http_method`, `http_path`, `request_headers` (sanitized via `utils.SanitizeHeaders`), `request_body`, `response_status_code`, `response_body`, `duration_ms`, and `error` (when non-nil).
  3. Map domain and `kit/errs` sentinel errors (`errors.Is`) via an ordered `[]errorMapping` table (`{target, status, message}`) to protocol status codes (`400`, `404`, `409`, `502`/`503`), explicitly distinguishing inbound `errs.ErrBadRequest` → `400` (`WarnCtx`) from outbound `errs.ErrExternalBadRequest` → `502` (`ErrorCtx`). Return clean controlled messages to clients (never raw wrapped `err.Error()` strings), and log `WarnCtx` when `status < 500` vs `ErrorCtx` with the full wrapped error when `status >= 500` (see [errors.md](../../errors.md)).
  4. `InfoCtx` on success (`constants.LogSuccess`).

---

## 3. Canonical Handler Skeleton

```go
var domainErrorMappings = []errorMapping{
	{target: errs.ErrBadRequest, status: http.StatusBadRequest, message: errs.ErrBadRequest.Error()},
	{target: errs.ErrExternalBadRequest, status: http.StatusBadGateway, message: "upstream request failed"},
	{target: model.ErrOrderNotFound, status: http.StatusNotFound, message: model.ErrOrderNotFound.Error()},
	{target: model.ErrInsufficientStock, status: http.StatusConflict, message: model.ErrInsufficientStock.Error()},
	{target: errs.ErrNotConnection, status: http.StatusBadGateway, message: "upstream service unavailable"},
}

// Create handles POST /orders.
//
//	@Summary		Create a new order
//	@Description	Creates an order, reserves inventory, and persists the order and its line items.
//	@Tags			orders
//	@Accept			json
//	@Produce		json
//	@Param			request	body		CreateOrderRequest	true	"Order creation payload"
//	@Success		201		{object}	OrderResponse
//	@Failure		400		{object}	ErrorResponse
//	@Failure		409		{object}	ErrorResponse
//	@Failure		413		{object}	ErrorResponse
//	@Failure		502		{object}	ErrorResponse
//	@Failure		500		{object}	ErrorResponse
//	@Router			/orders [post]
func (h *Handler) Create(w http.ResponseWriter, r *http.Request) {
	ctx := context.WithValue(r.Context(), constants.CtxTraceID, utils.NewUUID())
	h.logger.InfoCtx(ctx, logTagCreate, constants.LogStatus, constants.LogStarted)
	start := time.Now()
	statusCode := http.StatusCreated
	var reqBody, respBody any
	var opErr error
	defer func() {
		h.logHTTPDebug(ctx, httpHandlerTrace{tag: logTagCreate, method: r.Method, path: r.URL.Path, reqHeaders: r.Header, reqBody: reqBody, statusCode: statusCode, respBody: respBody, duration: time.Since(start), err: opErr})
	}()

	var req CreateOrderRequest
	if err := decodeJSON(w, r, &req); err != nil {
		opErr = err
		statusCode, respBody = mapDecodeError(err)
		h.logger.WarnCtx(ctx, logTagCreate, constants.LogStatus, constants.LogFailure, "statusCode", statusCode, constants.LogError, err.Error())
		writeJSON(w, statusCode, respBody)
		return
	}
	reqBody = req

	order, err := h.create.Execute(ctx, req.toCommand())
	if err != nil {
		opErr = err
		statusCode, respBody = h.writeError(ctx, logTagCreate, w, err)
		return
	}

	respBody = toCreateOrderResponse(order)
	h.logger.InfoCtx(ctx, logTagCreate, constants.LogStatus, constants.LogSuccess, "orderID", order.ID)
	writeJSON(w, statusCode, respBody)
}

func (h *Handler) writeError(ctx context.Context, tag string, w http.ResponseWriter, err error) (int, ErrorResponse) {
	status, msg := mapDomainError(err)
	resp := ErrorResponse{Error: msg}
	logFn := h.logger.ErrorCtx
	if status < http.StatusInternalServerError {
		logFn = h.logger.WarnCtx
	}
	logFn(ctx, tag, constants.LogStatus, constants.LogFailure, "statusCode", status, constants.LogError, err.Error())
	writeJSON(w, status, resp)
	return status, resp
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any) error {
	r.Body = http.MaxBytesReader(w, r.Body, maxRequestBodyBytes)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		return errTrailingData
	}
	return nil
}

func mapDecodeError(err error) (int, ErrorResponse) {
	var maxBytesErr *http.MaxBytesError
	if errors.As(err, &maxBytesErr) {
		return http.StatusRequestEntityTooLarge, ErrorResponse{Error: "request body too large"}
	}
	return http.StatusBadRequest, ErrorResponse{Error: "invalid request body"}
}
```
